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

for script in flac wav aac dnx; do
  "$SCRIPTS/$script" nonsense "$MEDIA/b.mov" 2>/dev/null
  check "$script without a known choice: status" 2 "$?"
done

finish
