#!/usr/bin/env bash
# The plain case of every conversion: right codec, right name, nothing left behind.
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

TONE=(-f lavfi -i "sine=d=1")
PICTURE=(-f lavfi -i "testsrc2=s=1920x1080:r=30:d=1")
H264=(-c:v libx264 -pix_fmt yuv420p)

# reset NAME: an empty media folder with one source: .mp4 and .m4a with AAC, .mov and .wav
# with PCM.
reset() {
  rm -rf "${MEDIA:?}"/*
  case "$1" in
    *.m4a) make_media "$1" "${TONE[@]}" -c:a aac ;;
    *.wav) make_media "$1" "${TONE[@]}" -c:a pcm_s16le ;;
    *.mp4) make_media "$1" "${PICTURE[@]}" "${TONE[@]}" "${H264[@]}" -c:a aac ;;
    *.mov) make_media "$1" "${PICTURE[@]}" "${TONE[@]}" "${H264[@]}" -c:a pcm_s16le ;;
  esac
}

# expect SCRIPT SOURCE FILES AUDIO_CODEC: runs the script; FILES is what lies there after it,
# the result first.
expect() {
  local pictures
  reset "$2"
  pictures=$(count_streams "$MEDIA/$2" v)

  run_script "$1" "$MEDIA/$2"
  check "$1 $2: files" "$(tr '|' '\n' <<<"$3" | sort | paste -sd'|')" "$(media_files)"
  check "$1 $2: sound" "$4" "$(probe "$MEDIA/${3%%|*}" stream=codec_name a)"
  check "$1 $2: video streams" "$pictures" "$(count_streams "$MEDIA/${3%%|*}" v)"
}

expect audio2flac_replace "a b.m4a" "a b.flac" flac
expect audio2flac_replace "a b.mp4" "a b.mkv" flac
expect audio2flac_mkv "a b.m4a" "a b.flac|a b.m4a" flac
expect audio2flac_mkv "a b.mp4" "a b.mkv|a b.mp4" flac
expect audio2wav "a b.m4a" "a b.wav" pcm_s16le
expect audio2wav_replace "a b.mp4" "a b.mp4" pcm_s16le
expect audio2aac_replace "a b.mov" "a b.mov" aac
expect audio2aac_replace "a b.wav" "a b.m4a" aac
expect audio2aac_mkv "a b.mov" "a b.mp4|a b.mov" aac
expect audio2aac_mkv "a b.wav" "a b.m4a|a b.wav" aac
expect to_davinci_resolve_replace "a b.mp4" "a b.mov" pcm_s24le
expect to_davinci_resolve_mov "a b.mp4" "a b.mov|a b.mp4" pcm_s24le

# AAC again only if the user says so.
reset "a b.mp4"
before=$(cksum <"$MEDIA/a b.mp4")
KDIALOG_ANSWER=1 run_script audio2aac_replace "$MEDIA/a b.mp4"
check "audio2aac_replace, no to AAC again" "$before" "$(cksum <"$MEDIA/a b.mp4")"

finish
