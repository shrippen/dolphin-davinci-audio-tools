#!/usr/bin/env bash
# A failed ffmpeg run is logged and the message names the log; nothing else is.
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

TONE=(-f lavfi -i "sine=d=1")
PICTURE=(-f lavfi -i "testsrc2=s=1920x1080:r=30:d=1")
APP=dolphin-davinci-audio-tools
STATE="$HOME/.local/state"
LOG_DIR="$STATE/$APP"

# Temporary files of the scripts land here, so forgotten ones show up.
export TMPDIR="$SANDBOX/tmp"
mkdir "$TMPDIR"

# An ffmpeg that logs its arguments, complains and fails; only a conversion (-progress), so
# that a script can still look at the file.
BROKEN="$SANDBOX/broken-ffmpeg"
cat >"$BROKEN" <<'STUB'
#!/usr/bin/env bash
[[ " $* " == *" -progress "* ]] || exec ffmpeg "$@"
printf 'ffmpeg %s\n' "$*" >>"$STUB_LOG"
echo "stub: cannot convert" >&2
exit 1
STUB
chmod +x "$BROKEN"

reset() {
  rm -rf "${MEDIA:?}"/* "$STATE" "${XDG_STATE_HOME:-$STATE}"
  : >"$STUB_LOG"
}

video() {
  make_media "$1" "${PICTURE[@]}" "${TONE[@]}" -c:v libx264 -pix_fmt yuv420p -c:a "${2:-aac}"
}

# has NAME TEXT FILE: FILE contains TEXT.
has() {
  if grep -qF -- "$2" "$3" 2>/dev/null; then
    pass "$1"
    return
  fi
  fail "$1: no '$2' in $(cat "$3" 2>/dev/null)"
}

logs() { find "${1:-$LOG_DIR}" -type f 2>/dev/null; }

# Every script: the message names the log, the log holds file and error.
for script in "flac replace" "flac new" "wav file" "wav container" \
  "aac replace" "aac new" "dnx replace" "dnx new"; do
  reset
  case "$script" in
    "wav file") name="a b.m4a"; make_media "$name" "${TONE[@]}" -c:a aac ;;
    "aac "*) name="a b.mkv"; video "$name" flac ;;
    *) name="a b.mp4"; video "$name" ;;
  esac
  FFMPEG="$BROKEN" run_script "$script" "$MEDIA/$name"
  log="$(logs)"
  has "$script: message names the log" "— log: $log" <(grep 'Conversion failed' "$STUB_LOG")
  has "$script: log names the file" "$MEDIA/$name" "$log"
  has "$script: log holds the error" "stub: cannot convert" "$log"
  has "$script: ffmpeg only reports errors" "-v error" <(grep '^ffmpeg .*-progress' "$STUB_LOG")
  check "$script: original only" "$name" "$(media_files)"
done

check "log name: date, time, PID" 1 "$(basename "$log" | grep -cE '^[0-9]{8}-[0-9]{6}-[0-9]+\.log$')"

# One run, one log, both failures in it.
reset
video "a b.mp4"
video "c d.mp4"
FFMPEG="$BROKEN" run_script "flac new" "$MEDIA/a b.mp4" "$MEDIA/c d.mp4"
check "one log per run" 1 "$(logs | grep -c .)"
check "both failures in it" 2 "$(grep -c 'stub: cannot convert' "$(logs)")"

# A real ffmpeg error: .mp4 cannot hold Theora.
reset
make_media "a b.mkv" "${PICTURE[@]}" "${TONE[@]}" -pix_fmt yuv420p -c:v libtheora -c:a flac
run_script "aac new" "$MEDIA/a b.mkv"
has "real error: message names the log" "— log: $LOG_DIR/" "$STUB_LOG"
has "real error: log holds ffmpeg's words" "theora" "$(logs)"

# Success leaves no log and no folder, and still moves the progress bar.
reset
video "a b.mp4"
run_script "flac new" "$MEDIA/a b.mp4"
check "success: no log folder" no "$([[ -e "$LOG_DIR" ]] && echo yes || echo no)"
has "success: progress" "value 100" "$STUB_LOG"
check "no temporary files left" "" "$(ls -A "$TMPDIR")"

# ffmpeg's status comes back and its progress reaches the dialog.
cat >"$SANDBOX/half-ffmpeg" <<'STUB'
#!/usr/bin/env bash
echo "out_time_ms=1000000"
exit 3
STUB
chmod +x "$SANDBOX/half-ffmpeg"
ticks="$(
  source "$SCRIPTS/lib_batch_progress.sh"
  batch_progress_tick() { echo "tick $1"; }
  ffmpeg_with_batch_progress "$SANDBOX/half-ffmpeg"
  echo "status $?"
)"
check "status and progress" "tick 1 status 3" "$(paste -sd' ' <<<"$ticks")"

# XDG_STATE_HOME moves the log.
export XDG_STATE_HOME="$SANDBOX/state"
reset
video "a b.mp4"
FFMPEG="$BROKEN" run_script "flac new" "$MEDIA/a b.mp4"
check "XDG_STATE_HOME: log there" 1 "$(logs "$XDG_STATE_HOME/$APP" | grep -c .)"
check "XDG_STATE_HOME: none in HOME" 0 "$(logs | grep -c .)"

# No log can be written, e.g. on a full disk (here a file where the folder should be): the
# message holds ffmpeg's words, the batch goes on.
reset
video "a b.mp4"
video "c d.mp4"
mkdir -p "$XDG_STATE_HOME"
: >"$XDG_STATE_HOME/$APP"
FFMPEG="$BROKEN" run_script "flac new" "$MEDIA/a b.mp4" "$MEDIA/c d.mp4"
check "unwritable: the error itself" \
  "notify Audio→FLAC Conversion failed: c d.mp4 (FFmpeg error, original was NOT touched) — stub: cannot convert" "$(grep 'c d.mp4' "$STUB_LOG" | grep '^notify')"
check "unwritable: no noise" 0 "$(grep -c "$APP" "$SANDBOX/out.log")"

# A long error is cut between letters, not inside one.
printf '#!/usr/bin/env bash\n[[ " $* " == *" -progress "* ]] || exec ffmpeg "$@"\nprintf "a%%s" "$(printf "ü%%.0s" {1..300})" >&2\nexit 1\n' >"$SANDBOX/wordy-ffmpeg"
chmod +x "$SANDBOX/wordy-ffmpeg"
: >"$STUB_LOG"
LC_ALL=C.UTF-8 FFMPEG="$SANDBOX/wordy-ffmpeg" run_script "flac new" "$MEDIA/a b.mp4"
check "unwritable: message is valid text" 1 "$(iconv -f UTF-8 -t UTF-16 "$STUB_LOG" >/dev/null 2>&1 && grep -c '^notify.*— aü' "$STUB_LOG")"

# Uninstalling removes the logs and says so.
reset
mkdir -p "$XDG_STATE_HOME/$APP"
: >"$XDG_STATE_HOME/$APP/old.log"
printf 'y\ny\n' | bash "$REPO_DIR/uninstall.sh" >"$SANDBOX/out.log" 2>&1 || fail "uninstall.sh ended with $?"
check "uninstall: log folder gone" no "$([[ -e "$XDG_STATE_HOME/$APP" ]] && echo yes || echo no)"
has "uninstall: names it" "$XDG_STATE_HOME/$APP" "$SANDBOX/out.log"

finish
