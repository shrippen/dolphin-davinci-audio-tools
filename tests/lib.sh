#!/usr/bin/env bash
# What every test needs: a sandbox with stand-ins for the KDE programs, small media made
# with ffmpeg, and checks. Each tests/test_*.sh sources this file.

TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(dirname "$TESTS_DIR")"
SCRIPTS="$REPO_DIR/scripts"

# Sandbox: own home and media folder, removed at the end. No window, no real notification.
# Stop without it: MEDIA would be /media, which the tests empty.
SANDBOX="$(mktemp -d)" || exit 1
trap 'rm -rf "$SANDBOX"' EXIT
MEDIA="$SANDBOX/media"
export STUB_LOG="$SANDBOX/calls.log"
export HOME="$SANDBOX/home"
# The tests read the English messages, whatever the desktop speaks.
export LANGUAGE=en
export NOTIFY="$TESTS_DIR/stubs/notify-send"
export KDIALOG="$TESTS_DIR/stubs/kdialog"
export PATH="$TESTS_DIR/stubs:$PATH"
unset XDG_STATE_HOME XDG_DATA_HOME
mkdir -p "$MEDIA" "$HOME"
: >"$STUB_LOG"

FAILED=0

pass() { echo "  ok    $1"; }

fail() {
  echo "  FAIL  $1"
  FAILED=1
}

# check NAME EXPECTED ACTUAL
check() {
  if [[ "$2" == "$3" ]]; then
    pass "$1"
    return
  fi
  fail "$1: expected '$2', got '$3'"
}

# Ends a test file with the right status.
finish() { exit "$FAILED"; }

# make_media FILE FFMPEG_ARGS...  e.g. make_media a.mkv -f lavfi -i sine=d=1
make_media() {
  local file="$MEDIA/$1"
  shift
  ffmpeg -nostdin -v error -y "$@" "$file" || fail "make_media $file"
}

# run_script "SCRIPT CHOICE" FILES...  e.g. run_script "flac new" a.mp4. The scripts must end
# with 0 whatever happens to single files.
run_script() {
  local script="${1% *}" choice="${1#* }"
  shift
  "$SCRIPTS/$script" "$choice" "$@" >"$SANDBOX/out.log" 2>&1 || fail "$script $choice ended with $?"
}

# probe FILE SECTION=FIELD [STREAMS]  e.g. probe a.mkv stream=codec_name a -> "aac aac"
probe() {
  ffprobe -v error ${3:+-select_streams "$3"} -show_entries "$2" -of csv=p=0 "$1" \
    2>/dev/null | paste -sd' '
}

count_streams() {
  ffprobe -v error -select_streams "$2" -show_entries stream=index -of csv=p=0 "$1" \
    2>/dev/null | grep -c .
}

# Files left in the media folder, hidden ones included, sorted: finds forgotten temp files.
media_files() { (cd "$MEDIA" && find . -mindepth 1 | sed 's|^\./||' | sort | paste -sd'|'); }
