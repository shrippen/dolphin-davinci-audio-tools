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

expect "flac replace" video.mov a.mov a.mkv
expect "flac new" video.mov a.mov a.mkv
expect "wav file" sound.wav a.wav a.wav
expect "wav container" video.mov a.mov a.mov
expect "aac replace" video.mov a.mov a.mov
expect "aac new" video.mov a.mov a.mp4
expect "dnx replace" video.mov a.mp4 a.mov
expect "dnx new" video.mov a.mp4 a.mov

# The rights of single users (ACL), too.
for script in "flac new:a.mov:a.mkv" "dnx replace:a.mp4:a.mov"; do
  IFS=: read -r choice source result <<<"$script"
  rm -rf "${MEDIA:?}"/*
  cp "$SANDBOX/video.mov" "$MEDIA/$source"
  chmod 640 "$MEDIA/$source"
  setfacl -m u:nobody:rw "$MEDIA/$source"
  want="$(getfacl -cp "$MEDIA/$source")"
  run_script "$choice" "$MEDIA/$source"
  check "$choice: ACL" "$want" "$(getfacl -cp "$MEDIA/$result" 2>/dev/null)"
done

finish
