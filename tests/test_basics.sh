#!/usr/bin/env bash
# The plain case of every conversion: right codec, right name, nothing left behind.
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

TONE=(-f lavfi -i "sine=d=1")
PICTURE=(-f lavfi -i "testsrc2=s=1920x1080:r=30:d=1")

# reset NAME: an empty media folder with one source, a video (.mp4) or a sound (.m4a), AAC both.
reset() {
  rm -rf "${MEDIA:?}"/*
  if [[ "$1" == *.m4a ]]; then
    make_media "$1" "${TONE[@]}" -c:a aac
    return
  fi
  make_media "$1" "${PICTURE[@]}" "${TONE[@]}" -c:v libx264 -pix_fmt yuv420p -c:a aac
}

# expect SCRIPT SOURCE FILES AUDIO_CODEC: runs the script; FILES is what lies there after it,
# the result first.
expect() {
  reset "$2"
  run_script "$1" "$MEDIA/$2"
  check "$1 $2: files" "$3" "$(media_files)"
  check "$1 $2: sound" "$4" "$(probe "$MEDIA/${3%%|*}" stream=codec_name a)"
}

expect audio2flac_replace "a b.m4a" "a b.flac" flac
expect audio2flac_replace "a b.mp4" "a b.mkv" flac
expect audio2flac_mkv "a b.m4a" "a b.flac|a b.m4a" flac
expect audio2flac_mkv "a b.mp4" "a b.mkv|a b.mp4" flac
expect audio2wav "a b.m4a" "a b.wav" pcm_s16le
expect audio2wav_replace "a b.mp4" "a b.mp4" pcm_s16le
expect audio2aac_replace "a b.mp4" "a b.mp4" aac
expect to_davinci_resolve_replace "a b.mp4" "a b.mov" pcm_s24le
expect to_davinci_resolve_mov "a b.mp4" "a b.mov|a b.mp4" pcm_s24le

finish
