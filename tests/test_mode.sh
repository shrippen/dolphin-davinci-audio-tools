#!/usr/bin/env bash
# The result keeps the permissions of the original, not the 600 of the temporary file.
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

MODES=(644 640 664 444)
TONE=(-f lavfi -i "sine=d=1")
PICTURE=(-f lavfi -i "testsrc2=s=1920x1080:r=30:d=1")

# Sources made once: a video and a sound, both PCM, so that no script skips them.
make_media video.mov "${PICTURE[@]}" "${TONE[@]}" -c:v libx264 -pix_fmt yuv420p -c:a pcm_s16le
make_media sound.wav "${TONE[@]}" -c:a pcm_s16le
mv "$MEDIA/video.mov" "$MEDIA/sound.wav" "$SANDBOX/"

# expect SCRIPT TEMPLATE SOURCE RESULT: runs the script once per mode.
expect() {
  local mode
  for mode in "${MODES[@]}"; do
    rm -rf "${MEDIA:?}"/*
    cp "$SANDBOX/$2" "$MEDIA/$3"
    chmod "$mode" "$MEDIA/$3"

    run_script "$1" "$MEDIA/$3"
    check "$1 $mode: $4" "$mode" "$(stat -c%a "$MEDIA/$4" 2>/dev/null)"
  done
}

expect audio2flac_replace video.mov a.mov a.mkv
expect audio2flac_mkv video.mov a.mov a.mkv
expect audio2wav sound.wav a.wav a.wav
expect audio2wav_replace video.mov a.mov a.mov
expect audio2aac_replace video.mov a.mov a.mov
expect audio2aac_mkv video.mov a.mov a.mp4
expect to_davinci_resolve_replace video.mov a.mp4 a.mov
expect to_davinci_resolve_mov video.mov a.mp4 a.mov

finish
