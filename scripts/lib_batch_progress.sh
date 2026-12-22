#!/usr/bin/env bash
# Shared KDE batch progress dialog for multi-file conversions.
# Progress and ETA are weighted by media duration, not file count.
#
# A format script defines three functions and calls run_batch NAME TITLE ACTION FILE...:
#   accept INPUT              0 to convert; 1 to skip, with the cause in SKIP_REASON (none: no message)
#   plan INPUT                sets TARGET_NAME (the wanted file name) and FFMPEG_ARGS (the
#                             options between input and output); may set INPUT_ARGS (before
#                             the input), NOTE (added to the message) and BP_ACTION
#                             1 to skip after all, as accept, where only a long look tells
#   deliver INPUT TMP NAME    puts the result in place, prints the name it got
#
# Note: callers often set IFS=$'\n\t'. This library must not rely on
# word-splitting on spaces (kdialog dbus refs contain a space).

BP_KDIALOG="${KDIALOG:-/usr/bin/kdialog}"
NOTIFY="${NOTIFY:-/usr/bin/notify-send}"
BP_NOTIFY_TITLE=""
BP_QDBUS=""
BP_DBUS_SERVICE=""
BP_DBUS_PATH=""
BP_ACTION=""
BP_FILES=()
BP_NAMES=()
BP_DURS=()
BP_COUNT=0
BP_INDEX=0
BP_TOTAL_MEDIA_SEC=0
BP_DONE_MEDIA_SEC=0
BP_WALL_START=0
BP_LAST_PCT=-1
BP_LAST_LABEL=""
BP_LAST_UI_WALL=0
BP_CANCELLED=0
BP_CAN_CANCEL=0
BP_CANCEL_POLL_SEC=1
BP_NOT_DONE=0

# What runs now, for the clean-up when the script is ended.
BP_FFMPEG_PID=""
BP_TMP_FILE=""
BP_ERR_FILE=""

# For files a script needs during the run, e.g. a cover; removed at the end.
BP_WORK_DIR=""

# ffmpeg errors of this run; file and folder appear only when something fails.
BP_LOG_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/dolphin-davinci-audio-tools"
BP_LOG_FILE="$BP_LOG_DIR/$(date +%Y%m%d-%H%M%S)-$$.log"
BP_LOG_HINT=""

# As much of an error as a notification shows.
BP_ERROR_LENGTH=200

# say ENGLISH GERMAN: the one that fits the language of the desktop. LANGUAGE is the list KDE
# sets, e.g. "de:en"; its first entry counts.
say() {
  if [[ "${LANGUAGE:-${LC_ALL:-${LC_MESSAGES:-${LANG:-}}}}" == de* ]]; then
    echo "$2"
  else
    echo "$1"
  fi
}

# unreadable_sound new|replace READABLE UNREADABLE [HINT]: true if a file is to be skipped for
# its audio tracks FFmpeg cannot read, with the cause in SKIP_REASON. Replacing would lose
# them; a new file is made from the others. HINT is added, e.g. what to use instead.
unreadable_sound() {
  if (($3 > 0 && $2 == 0)); then
    SKIP_REASON="$(say "FFmpeg cannot read its sound" "FFmpeg kann den Ton nicht lesen")"
    return 0
  fi
  if [[ "$1" == replace ]] && (($3 > 0)); then
    SKIP_REASON="$(say "$3 audio track(s) FFmpeg cannot read would be lost" \
      "$3 Tonspur(en), die FFmpeg nicht lesen kann, gingen verloren")${4:-}"
    return 0
  fi
  return 1
}

# note_left_out TRACKS COVERS: adds to NOTE what the result lacks.
note_left_out() {
  if (($1 > 0)); then
    NOTE+="$(say " — without $1 audio track(s) FFmpeg cannot read" \
      " — ohne $1 Tonspur(en), die FFmpeg nicht lesen kann")"
  fi
  if (($2 > 0)); then
    NOTE+="$(say " — without its cover" " — ohne das Titelbild")"
  fi
}

media_duration_sec() {
  local input_file="$1"
  local dur hours minutes seconds

  dur=$(ffprobe -v error -show_entries format=duration \
    -of default=noprint_wrappers=1:nokey=1 "$input_file" 2>/dev/null || true)
  if [[ -n "$dur" && "$dur" != "N/A" ]]; then
    # Locale-safe: ffprobe always uses '.' as decimal separator.
    dur=${dur%%.*}
    [[ "$dur" =~ ^[0-9]+$ ]] || dur=0
    echo "$dur"
    return 0
  fi

  dur=$("${FFMPEG:-ffmpeg}" -i "$input_file" 2>&1 | grep "Duration" | awk '{print $2}' | tr -d , || true)
  if [[ -z "$dur" || "$dur" == "N/A" ]]; then
    echo 0
    return 0
  fi
  hours=${dur:0:2}
  minutes=${dur:3:2}
  seconds=${dur:6:2}
  echo $((10#$hours * 3600 + 10#$minutes * 60 + 10#$seconds))
}

format_duration_short() {
  local s=${1:-0}
  if (( s < 0 )); then s=0; fi
  local h=$((s / 3600))
  local m=$(((s % 3600) / 60))
  local sec=$((s % 60))
  if (( h > 0 )); then
    printf '%dh %dm' "$h" "$m"
  elif (( m > 0 )); then
    printf '%dm %ds' "$m" "$sec"
  else
    printf '%ds' "$sec"
  fi
}

_bp_find_qdbus() {
  if command -v qdbus6 >/dev/null 2>&1; then
    BP_QDBUS="qdbus6"
  elif command -v qdbus >/dev/null 2>&1; then
    BP_QDBUS="qdbus"
  else
    echo "Neither qdbus6 nor qdbus found (needed for kdialog progress)." >&2
    return 1
  fi
}

# Split "service path" without depending on IFS word-splitting.
_bp_parse_dbus_ref() {
  local ref="$1"
  BP_DBUS_SERVICE="${ref%% *}"
  BP_DBUS_PATH="${ref#* }"
  # Trim possible CR/newlines from kdialog output
  BP_DBUS_SERVICE="${BP_DBUS_SERVICE//$'\r'/}"
  BP_DBUS_SERVICE="${BP_DBUS_SERVICE//$'\n'/}"
  BP_DBUS_PATH="${BP_DBUS_PATH//$'\r'/}"
  BP_DBUS_PATH="${BP_DBUS_PATH//$'\n'/}"
}

_bp_qdbus() {
  [[ -n "$BP_QDBUS" && -n "$BP_DBUS_SERVICE" && -n "$BP_DBUS_PATH" ]] || return 0
  "$BP_QDBUS" "$BP_DBUS_SERVICE" "$BP_DBUS_PATH" "$@" >/dev/null 2>&1 || true
}

_bp_set_value() {
  local value="$1"
  # Prefer the portable Properties.Set API (works with qdbus and qdbus6).
  _bp_qdbus org.freedesktop.DBus.Properties.Set \
    org.kde.kdialog.ProgressDialog value "$value"
}

_bp_set_label() {
  _bp_qdbus org.kde.kdialog.ProgressDialog.setLabelText "$1"
}

_bp_set_auto_close() {
  _bp_qdbus org.freedesktop.DBus.Properties.Set \
    org.kde.kdialog.ProgressDialog autoClose "$1"
}

_bp_show_cancel_button() {
  _bp_qdbus org.kde.kdialog.ProgressDialog.showCancelButton true
}

_bp_was_cancelled() {
  "$BP_QDBUS" "$BP_DBUS_SERVICE" "$BP_DBUS_PATH" org.kde.kdialog.ProgressDialog.wasCancelled 2>/dev/null
}

# True once Cancel was pressed; remembered in BP_CANCELLED. kdialog ends with that press, so
# a dialog that answered before and no longer does was cancelled, too.
_bp_is_cancelled() {
  if ((BP_CANCELLED)); then
    return 0
  fi
  if ((!BP_CAN_CANCEL)) || [[ "$(_bp_was_cancelled)" == false ]]; then
    return 1
  fi
  BP_CANCELLED=1
}

_bp_close_dialog() {
  _bp_qdbus org.kde.kdialog.ProgressDialog.close
}

_bp_pending_list() {
  local i
  local names=()
  local max_show=6
  for ((i = BP_INDEX; i < BP_COUNT; i++)); do
    names+=("${BP_NAMES[$i]}")
  done
  if ((${#names[@]} == 0)); then
    say "(none)" "(keine)"
    return
  fi
  if ((${#names[@]} > max_show)); then
    local shown=("${names[@]:0:max_show}")
    local rest=$((${#names[@]} - max_show))
    local joined
    joined=$(printf '%s, ' "${shown[@]}")
    echo "${joined%, }… $(say "(+$rest more)" "(+$rest weitere)")"
  else
    local joined
    joined=$(printf '%s, ' "${names[@]}")
    printf '%s' "${joined%, }"
  fi
}

_bp_build_label() {
  local file_out_sec=${1:-0}
  local current="${BP_NAMES[$BP_INDEX]:-?}"
  local pending
  pending=$(_bp_pending_list)

  local overall=$((BP_DONE_MEDIA_SEC + file_out_sec))
  local wall_now wall_elapsed eta_text="…"
  wall_now=$(date +%s)
  wall_elapsed=$((wall_now - BP_WALL_START))

  if ((wall_elapsed >= 2 && overall > 0 && BP_TOTAL_MEDIA_SEC > overall)); then
    local remaining=$((BP_TOTAL_MEDIA_SEC - overall))
    local eta_sec=$((remaining * wall_elapsed / overall))
    eta_text=$(format_duration_short "$eta_sec")
  elif ((BP_TOTAL_MEDIA_SEC > 0 && overall >= BP_TOTAL_MEDIA_SEC)); then
    eta_text="0s"
  fi

  # shellcheck disable=SC2059 # both formats are ours
  printf "$(say 'File %d of %d: %s → %s\nPending: %s\nETA ~ %s' \
    'Datei %d von %d: %s → %s\nAusstehend: %s\nRestzeit ~ %s')" \
    "$((BP_INDEX + 1))" "$BP_COUNT" "$current" "$BP_ACTION" "$pending" "$eta_text"
}

_bp_update_ui() {
  local file_out_sec=${1:-0}
  local force=${2:-0}
  local cur_dur=${BP_DURS[$BP_INDEX]:-0}
  if ((file_out_sec < 0)); then file_out_sec=0; fi
  if ((cur_dur > 0 && file_out_sec > cur_dur)); then file_out_sec=$cur_dur; fi

  local overall=$((BP_DONE_MEDIA_SEC + file_out_sec))
  local pct=0
  if ((BP_TOTAL_MEDIA_SEC > 0)); then
    pct=$((overall * 100 / BP_TOTAL_MEDIA_SEC))
  elif ((BP_COUNT > 0)); then
    pct=$((BP_INDEX * 100 / BP_COUNT))
  fi
  if ((pct < 0)); then pct=0; fi
  if ((pct > 100)); then pct=100; fi

  local wall_now
  wall_now=$(date +%s)
  # Throttle dbus traffic: update at least every second, or when percent changes.
  if ((force == 0 && pct == BP_LAST_PCT && wall_now == BP_LAST_UI_WALL)); then
    return 0
  fi
  BP_LAST_UI_WALL=$wall_now

  local label
  label=$(_bp_build_label "$file_out_sec")

  if ((pct != BP_LAST_PCT)); then
    _bp_set_value "$pct"
    BP_LAST_PCT=$pct
  fi
  if [[ "$label" != "$BP_LAST_LABEL" ]]; then
    _bp_set_label "$label"
    BP_LAST_LABEL="$label"
  fi
}

# batch_progress_start TITLE ACTION file1 [file2 ...]
batch_progress_start() {
  local title="$1"
  local action="$2"
  shift 2

  BP_ACTION="$action"
  BP_FILES=("$@")
  BP_COUNT=${#BP_FILES[@]}
  BP_NAMES=()
  BP_DURS=()
  BP_TOTAL_MEDIA_SEC=0
  BP_DONE_MEDIA_SEC=0
  BP_INDEX=0
  BP_LAST_PCT=-1
  BP_LAST_LABEL=""
  BP_DBUS_SERVICE=""
  BP_DBUS_PATH=""

  if ((BP_COUNT == 0)); then
    return 0
  fi

  local f dur
  for f in "${BP_FILES[@]}"; do
    BP_NAMES+=("$(basename "$f")")
    dur=$(media_duration_sec "$f")
    [[ "$dur" =~ ^[0-9]+$ ]] || dur=0
    BP_DURS+=("$dur")
    BP_TOTAL_MEDIA_SEC=$((BP_TOTAL_MEDIA_SEC + dur))
  done

  _bp_find_qdbus || return 1

  if [[ ! -x "$BP_KDIALOG" ]]; then
    if command -v kdialog >/dev/null 2>&1; then
      BP_KDIALOG="$(command -v kdialog)"
    else
      echo "kdialog not found." >&2
      return 1
    fi
  fi

  local initial ref
  initial=$(_bp_build_label 0)
  ref=$("$BP_KDIALOG" --title "$title" --progressbar "$initial" 100)
  _bp_parse_dbus_ref "$ref"
  _bp_set_value 0
  # Keep dialog open across files; close explicitly at the end.
  _bp_set_auto_close false
  _bp_show_cancel_button
  if [[ "$(_bp_was_cancelled)" == false ]]; then
    BP_CAN_CANCEL=1
  fi
  BP_WALL_START=$(date +%s)
  BP_LAST_LABEL="$initial"
}

batch_progress_tick() {
  _bp_update_ui "${1:-0}" "${2:-0}"
}

# Mark current file finished and move to the next pending entry.
batch_progress_advance() {
  if ((BP_INDEX < BP_COUNT)); then
    BP_DONE_MEDIA_SEC=$((BP_DONE_MEDIA_SEC + ${BP_DURS[$BP_INDEX]:-0}))
    BP_INDEX=$((BP_INDEX + 1))
  fi
  if ((BP_INDEX < BP_COUNT)); then
    _bp_update_ui 0 1
  else
    _bp_set_value 100
    _bp_set_label "$(say "Done." "Fertig.")"
    BP_LAST_PCT=100
  fi
}

batch_progress_close() {
  if [[ -n "$BP_DBUS_SERVICE" ]]; then
    _bp_close_dialog
    BP_DBUS_SERVICE=""
    BP_DBUS_PATH=""
  fi
}

# Append the current file and ffmpeg's errors to the log. Fails if it cannot be written.
_bp_log_failure() {
  local err_file="$1"
  local status="$2"

  mkdir -p "$BP_LOG_DIR" 2>/dev/null || return 1
  {
    printf '%s (ffmpeg exit %s)\n' "${BP_FILES[$BP_INDEX]:-?}" "$status" && cat "$err_file"
  } 2>/dev/null >>"$BP_LOG_FILE"
}

# Suffix for a failure message: the log, or the error itself where none could be written.
# Example: " — log: ~/.local/state/dolphin-davinci-audio-tools/20260101-120000-42.log"
batch_log_hint() {
  printf '%s' "$BP_LOG_HINT"
}

# KILL: the file is thrown away, ffmpeg need not finish it.
_bp_kill_ffmpeg() {
  if [[ -n "$BP_FFMPEG_PID" ]]; then
    kill -KILL "$BP_FFMPEG_PID" 2>/dev/null || true
  fi
}

# The script is ended early, e.g. at logout: leave nothing behind.
_bp_clean_up() {
  _bp_kill_ffmpeg
  rm -f "$BP_TMP_FILE" "$BP_ERR_FILE"
  rm -rf "$BP_WORK_DIR"
  batch_progress_close
}

# Run ffmpeg (or compatible) with -progress pipe:1 and feed ticks into the dialog.
# Returns ffmpeg's exit status; logs its errors when it fails. Cancel ends ffmpeg.
ffmpeg_with_batch_progress() {
  local progress_fd line="" status ec=0
  BP_LOG_HINT=""
  BP_ERR_FILE=$(mktemp)

  # -progress before other options so it is always honored as a global flag.
  # Errors only, so the log stays short.
  exec {progress_fd}< <(exec "$@" -v error -nostats -progress pipe:1 2>"$BP_ERR_FILE")
  BP_FFMPEG_PID=$!

  while true; do
    status=0
    IFS= read -r -t "$BP_CANCEL_POLL_SEC" -u "$progress_fd" line || status=$?

    # Above 128: no line in time, ffmpeg is busy, e.g. moving the index of an .mp4.
    if ((status > 0 && status <= 128)); then
      break
    fi
    # Of the lines ffmpeg writes twice a second, only this one matters.
    if ((status == 0)) && [[ "$line" != out_time_ms=* ]]; then
      continue
    fi

    if _bp_is_cancelled; then
      _bp_kill_ffmpeg
      break
    fi
    if [[ "$line" =~ ^out_time_ms=([0-9]+)$ ]]; then
      batch_progress_tick "$((BASH_REMATCH[1] / 1000000))"
    fi
  done

  exec {progress_fd}<&-
  wait "$BP_FFMPEG_PID" 2>/dev/null || ec=$?
  BP_FFMPEG_PID=""

  if ((BP_CANCELLED)); then
    rm -f "$BP_ERR_FILE"
    return 1
  fi

  if ((ec != 0)) && _bp_log_failure "$BP_ERR_FILE" "$ec"; then
    BP_LOG_HINT="$(say " — log:" " — Protokoll:") $BP_LOG_FILE"
  elif ((ec != 0)) && [[ -s "$BP_ERR_FILE" ]]; then
    # No log, e.g. on a full disk: the first error names the cause.
    IFS= read -r line <"$BP_ERR_FILE" || true
    BP_LOG_HINT=" — ${line:0:BP_ERROR_LENGTH}"
  fi
  rm -f "$BP_ERR_FILE"

  return "$ec"
}

# A missing or failing notification must not end the batch.
_bp_notify() {
  "$NOTIFY" "$BP_NOTIFY_TITLE" "$1" || true
}

# container_of NAME: the extension by which ffmpeg picks the container; .mkv without one.
container_of() {
  local ext="${1##*.}"
  if [[ "$ext" == "$1" ]]; then
    ext="mkv"
  fi
  echo "$ext"
}

# Convert one file of the queue and tell how it went. Never fails.
_bp_convert() {
  local input="$1"
  local base="${input##*/}"
  local dir tmp name
  dir="$(dirname "$input")"

  INPUT_ARGS=()
  FFMPEG_ARGS=()
  NOTE=""
  if ! plan "$input"; then
    BP_NOT_DONE=$((BP_NOT_DONE + 1))
    _bp_notify "$(say "Skipped: $base ($SKIP_REASON)" "Übersprungen: $base ($SKIP_REASON)")"
    return 0
  fi
  batch_progress_tick 0 1

  # Not named after the input: that name can be too long already.
  if ! tmp="$(mktemp --tmpdir="$dir" --suffix=".$(container_of "$TARGET_NAME")" .converting.XXXXXX)"; then
    BP_NOT_DONE=$((BP_NOT_DONE + 1))
    _bp_notify "$(say "Conversion failed: $base (cannot write to its folder)" \
      "Umwandlung gescheitert: $base (Ordner nicht beschreibbar)")"
    return 0
  fi

  BP_TMP_FILE="$tmp"

  if ! ffmpeg_with_batch_progress "$FFMPEG" -y "${INPUT_ARGS[@]}" -i "$input" \
    "${FFMPEG_ARGS[@]}" -map_metadata 0 "$tmp"; then
    rm -f "$tmp"
    if ((BP_CANCELLED)); then
      return 0
    fi
    BP_NOT_DONE=$((BP_NOT_DONE + 1))
    _bp_notify "$(say "Conversion failed: $base (FFmpeg error, original was NOT touched)" \
      "Umwandlung gescheitert: $base (Fehler in FFmpeg, Original unverändert)")$(batch_log_hint)"
    return 0
  fi

  if ! name=$(deliver "$input" "$tmp" "$TARGET_NAME"); then
    rm -f "$tmp"
    BP_NOT_DONE=$((BP_NOT_DONE + 1))
    _bp_notify "$(say "Conversion failed: $base (result unusable or not storable, original was NOT touched)" \
      "Umwandlung gescheitert: $base (Ergebnis unbrauchbar oder nicht speicherbar, Original unverändert)")"
    return 0
  fi

  BP_TMP_FILE=""
  _bp_report "$input" "$name"
}

# _bp_report INPUT NAME: e.g. "Created: a (1).mkv (renamed to avoid overwrite)"
_bp_report() {
  local base="${1##*/}"
  local name="$2"
  local text
  text="$(say "Replaced: $base → $name" "Ersetzt: $base → $name")"

  if [[ "$name" == "$base" ]]; then
    text="$(say "Replaced: $base" "Ersetzt: $base")"
  elif [[ -e "$1" ]]; then
    text="$(say "Created: $name" "Erstellt: $name")"
  fi

  if [[ "$name" != "$TARGET_NAME" && "$name" != "$base" ]]; then
    text+="$(say " (renamed to avoid overwrite)" " (umbenannt, der Name war vergeben)")"
  fi
  _bp_notify "$text$NOTE"
}

# run_batch NAME TITLE ACTION FILE...: the run every format shares, see the top of this file.
# E.g. run_batch "Audio→FLAC" "Audio → FLAC (new file)" "FLAC" a.mp4 b.mp4
run_batch() {
  BP_NOTIFY_TITLE="$1"
  local title="$2"
  local action="$3"
  shift 3

  local queue=() input done_count
  for input in "$@"; do
    [[ -f "$input" ]] || continue

    SKIP_REASON=""
    if ! accept "$input"; then
      # No reason: the user has just declined it.
      if [[ -n "$SKIP_REASON" ]]; then
        _bp_notify "$(say "Skipped: ${input##*/} ($SKIP_REASON)" "Übersprungen: ${input##*/} ($SKIP_REASON)")"
      fi
      continue
    fi
    queue+=("$input")
  done

  if [[ ${#queue[@]} -eq 0 ]]; then
    return 0
  fi

  batch_progress_start "$title" "$action" "${queue[@]}"
  trap '_bp_clean_up' EXIT
  # Without it, e.g. on a full disk, a cover is left out and named.
  BP_WORK_DIR=$(mktemp -d) || BP_WORK_DIR=/nonexistent

  for input in "${queue[@]}"; do
    if ! _bp_is_cancelled; then
      _bp_convert "$input"
    fi
    if ((BP_CANCELLED)); then
      done_count=$((BP_INDEX - BP_NOT_DONE))
      _bp_notify "$(say "Cancelled ($done_count of $BP_COUNT files done, the others were NOT touched)" \
        "Abgebrochen ($done_count von $BP_COUNT Dateien fertig, die übrigen unverändert)")"
      break
    fi
    batch_progress_advance
  done

  rm -rf "$BP_WORK_DIR"
  batch_progress_close
  trap - EXIT
}
