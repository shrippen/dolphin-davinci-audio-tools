#!/usr/bin/env bash
# What the shared run guarantees: a bad result never replaces an original, and one bad file or
# a failing notification does not end the batch.
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

# An ffmpeg that reports success for a conversion and leaves an empty file.
EMPTY="$SANDBOX/empty-ffmpeg"
cat >"$EMPTY" <<'STUB'
#!/usr/bin/env bash
[[ " $* " == *" -progress "* ]] || exec ffmpeg "$@"
STUB
chmod +x "$EMPTY"

VIDEO=(
  -f lavfi -i "testsrc2=s=1920x1080:r=30:d=1" -f lavfi -i "sine=d=1"
  -c:v libx264 -pix_fmt yuv420p -c:a pcm_s16le
)

for script in "flac replace" "wav container" "aac replace" "dnx replace" "flac new" "aac new" "dnx new"; do
  rm -rf "${MEDIA:?}"/*
  : >"$STUB_LOG"
  make_media a.mov "${VIDEO[@]}"
  before=$(cksum <"$MEDIA/a.mov")

  FFMPEG="$EMPTY" run_script "$script" "$MEDIA/a.mov"

  check "$script, empty result: files" "a.mov" "$(media_files)"
  check "$script, empty result: original" "$before" "$(cksum <"$MEDIA/a.mov")"
  check "$script, empty result: told" 1 "$(grep -c 'notify.*Conversion failed: a.mov' "$STUB_LOG")"
done

# The first file is skipped, the notification program fails each time; the second is converted.
rm -rf "${MEDIA:?}"/*
echo "no video" >"$MEDIA/a.mov"
make_media b.mov "${VIDEO[@]}"
NOTIFY=false run_script "flac new" "$MEDIA/a.mov" "$MEDIA/b.mov"
check "failing notification: files" "a.mov|b.mkv|b.mov" "$(media_files)"

# Names that are no easy template for a temporary file; without an extension it is an .mkv.
SUBTITLES="$SANDBOX/subtitles.srt"
printf '1\n00:00:00,000 --> 00:00:01,000\nHello\n' >"$SUBTITLES"
long="$(printf 'n%.0s' {1..245})"
for name in cam.MXF noext "$long.mov"; do
  rm -rf "${MEDIA:?}"/*
  make_media in.mov "${VIDEO[@]:0:8}" -i "$SUBTITLES" "${VIDEO[@]:8}" -c:s mov_text
  mv "$MEDIA/in.mov" "$MEDIA/$name"
  : >"$STUB_LOG"
  if [[ "$name" == cam.MXF ]]; then
    ffmpeg -nostdin -v error -y -i "$MEDIA/$name" -map 0:v -map 0:a -c:v mpeg2video -c:a pcm_s16le -ar 48000 "$SANDBOX/cam.mxf"
    mv "$SANDBOX/cam.mxf" "$MEDIA/$name"
  fi
  run_script "wav container" "$MEDIA/$name"
  check "${name:0:9}: replaced" 1 "$(grep -c 'notify.*Replaced' "$STUB_LOG")"
  check "${name:0:9}: nothing left over" "$name" "$(ls -A "$MEDIA")"
done

rm -rf "${MEDIA:?}"/*
newline="c.mov"$'\n'
make_media c.mov "${VIDEO[@]}"
mv "$MEDIA/c.mov" "$MEDIA/$newline"
run_script "wav container" "$MEDIA/$newline"
check "line break at the end: nothing hidden left over" "" "$(find "$MEDIA" -name '.*' -type f)"

# Whoever has just declined is not told again for each file.
rm -rf "${MEDIA:?}"/*
: >"$STUB_LOG"
make_media a.m4a -f lavfi -i "sine=d=1"
make_media b.m4a -f lavfi -i "sine=d=1"
KDIALOG_ANSWER=1 run_script "aac replace" "$MEDIA/a.m4a" "$MEDIA/b.m4a"
check "AAC again declined: no notification" 0 "$(grep -c '^notify' "$STUB_LOG")"

for script in flac wav aac dnx; do
  "$SCRIPTS/$script" nonsense "$MEDIA/b.mov" 2>/dev/null
  check "$script without a known choice: status" 2 "$?"
done

finish
