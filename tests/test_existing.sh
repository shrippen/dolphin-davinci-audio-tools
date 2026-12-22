#!/usr/bin/env bash
# Replacing never touches another file: not one that already has the new name, and not one
# that has the name of the backup made meanwhile.
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

# expect SCRIPT SOURCE NEIGHBOUR RESULT: NEIGHBOUR exists before and is the same after.
expect() {
  local script="$1" source="$2" neighbour="$3" result="$4"
  rm -rf "${MEDIA:?}"/*
  : >"$STUB_LOG"
  make_media "$source" -f lavfi -i "testsrc2=s=1920x1080:r=30:d=1" -f lavfi -i "sine=d=1" \
    "${MAPS[@]}"
  echo "another file" >"$MEDIA/$neighbour"

  run_script "$script" "$MEDIA/$source"

  check "$script $source, $neighbour there: same content" "another file" \
    "$(head -c 12 "$MEDIA/$neighbour" 2>/dev/null | tr -d '\0')"
  check "$script $source, $neighbour there: files" \
    "$(printf '%s\n' "$neighbour" "$result" | sort | paste -sd'|')" "$(media_files)"
  check "$script $source, $neighbour there: told the name" 1 "$(grep -c "notify.*$result" "$STUB_LOG")"
}

MAPS=(-map 1 -c:a aac)
expect "flac replace" song.m4a song.flac "song (1).flac"
expect "wav file" song.m4a song.wav "song (1).wav"
expect "flac replace" song.m4a song.m4a.bak song.flac

MAPS=(-map 1 -c:a pcm_s16le)
expect "aac replace" song.wav song.m4a "song (1).m4a"
expect "wav file" song.wav song.wav.bak song.wav

MAPS=(-map 0 -map 1 -c:v libx264 -pix_fmt yuv420p -c:a mp3)
expect "flac replace" clip.mp4 clip.mkv "clip (1).mkv"
expect "flac replace" clip.mkv clip.mkv.bak clip.mkv
expect "aac replace" clip.mp4 clip.mp4.bak clip.mp4
expect "dnx replace" clip.mp4 clip.mov "clip (1).mov"
expect "dnx replace" clip.mov clip.mov.bak clip.mov

# A link with the new name is another file too.
rm -rf "${MEDIA:?}"/*
make_media clip.mp4 -f lavfi -i "testsrc2=s=1920x1080:r=30:d=1" -c:v libx264 -pix_fmt yuv420p
ln -s clip.mp4 "$MEDIA/clip.mov"
run_script "dnx replace" "$MEDIA/clip.mp4"
check "dnx replace clip.mp4, link clip.mov there: files" "clip (1).mov|clip.mov" "$(media_files)"

finish
