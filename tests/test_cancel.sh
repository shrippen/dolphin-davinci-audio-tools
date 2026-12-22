#!/usr/bin/env bash
# The Cancel button ends ffmpeg, removes the unfinished file and leaves the rest alone.
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

# An ffmpeg that converts in real time, so that there is time to cancel.
SLOW="$SANDBOX/slow-ffmpeg"
cat >"$SLOW" <<'STUB'
#!/usr/bin/env bash
if [[ " $* " == *" -progress "* ]]; then
  echo $$ >"$SLOW_PID"
  exec ffmpeg -re "$@"
fi
exec ffmpeg "$@"
STUB
chmod +x "$SLOW"
export SLOW_PID="$SANDBOX/pid"

LENGTH_SEC=20

export TMPDIR="$SANDBOX/tmp"
mkdir "$TMPDIR"

make_two() {
  rm -rf "${MEDIA:?}"/*
  : >"$STUB_LOG"
  make_media a.wav -f lavfi -i "sine=d=$1"
  make_media b.wav -f lavfi -i "sine=d=$1"
}

# Pressed while the first file is converted.
make_two "$LENGTH_SEC"
before=$(cksum "$MEDIA"/*)
SECONDS=0
QDBUS_CANCEL_ON="ProgressDialog value [1-9]" FFMPEG="$SLOW" run_script "flac replace" "$MEDIA/a.wav" "$MEDIA/b.wav"

check "in a file: button shown" 1 "$(grep -c 'showCancelButton true' "$STUB_LOG")"
check "in a file: ends early" 1 "$((SECONDS < LENGTH_SEC / 2))"
check "in a file: files" "a.wav|b.wav" "$(media_files)"
check "in a file: originals" "$before" "$(cksum "$MEDIA"/*)"
check "in a file: ffmpeg ended" "" "$(ps -o pid= -p "$(cat "$SLOW_PID")")"
check "in a file: told" 1 "$(grep -c 'notify.*Cancelled (0 of 2' "$STUB_LOG")"
check "in a file: not called a failure" 0 "$(grep -c 'failed' "$STUB_LOG")"
check "in a file: no log" 0 "$(find "$HOME" -name '*.log' | wc -l)"
check "in a file: dialog closed" 1 "$(grep -c 'ProgressDialog.close' "$STUB_LOG")"

# Pressed when the first file is done: it stays converted, the second is not started.
make_two 1
QDBUS_CANCEL_ON="notify.*a.flac" run_script "flac replace" "$MEDIA/a.wav" "$MEDIA/b.wav"

check "after a file: files" "a.flac|b.wav" "$(media_files)"
check "after a file: told" 1 "$(grep -c 'notify.*Cancelled (1 of 2' "$STUB_LOG")"

# Ended from outside, e.g. at logout, while a file is converted.
make_two "$LENGTH_SEC"
FFMPEG="$SLOW" "$SCRIPTS/flac" replace "$MEDIA/a.wav" 2>/dev/null &
script_pid=$!
until grep -q 'ProgressDialog value [1-9]' "$STUB_LOG"; do sleep 0.2; done
kill "$script_pid"
wait "$script_pid" 2>/dev/null
check "ended: files" "a.wav|b.wav" "$(media_files)"
check "ended: ffmpeg ended" "" "$(ps -o pid= -p "$(cat "$SLOW_PID")")"

check "ended: no error file" "" "$(ls -A "$TMPDIR")"

# A file that failed is not counted as done.
make_two 1
FAILING="$SANDBOX/failing-ffmpeg"
cat >"$FAILING" <<'STUB'
#!/usr/bin/env bash
[[ " $* " == *" -progress "* ]] && exit 1
exec ffmpeg "$@"
STUB
chmod +x "$FAILING"
QDBUS_CANCEL_ON="notify.*failed: a.wav" FFMPEG="$FAILING" run_script "flac new" "$MEDIA/a.wav" "$MEDIA/b.wav"
check "after a failure: told" 1 "$(grep -c 'notify.*Cancelled (0 of 2' "$STUB_LOG")"

# Not pressed.
make_two 1
run_script "flac replace" "$MEDIA/a.wav" "$MEDIA/b.wav"
check "not pressed: files" "a.flac|b.flac" "$(media_files)"
check "not pressed: told" 0 "$(grep -c 'notify.*Cancelled' "$STUB_LOG")"

finish
