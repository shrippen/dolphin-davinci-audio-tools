#!/usr/bin/env bash
# "Audio to AAC (replace)" keeps the container, so the name still says what the file is.
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

SOURCE=(-f lavfi -i "testsrc2=s=320x240:d=1" -f lavfi -i "sine=d=1")

# Codecs in stream order, once each: ffprobe names the streams of a .ts twice.
codecs() {
  ffprobe -v error -show_entries stream=index,codec_name -of csv=p=0 "$1" \
    | grep . | sort -un | cut -d, -f2 | paste -sd' '
}

# expect SOURCE RESULT FORMAT VIDEO_CODEC FFMPEG_ARGS...
expect() {
  local source="$1" result="$2" format="$3" video="$4"
  shift 4
  rm -rf "${MEDIA:?}"/*
  make_media "$source" "${SOURCE[@]}" "$@"

  run_script "aac replace" "$MEDIA/$source"

  check "$source: files" "$result" "$(media_files)"
  check "$source: container" "$format" "$(ffprobe -v error -show_entries format=format_name -of default=nk=1:nw=1 "$MEDIA/$result")"
  check "$source: streams" "$video aac" "$(codecs "$MEDIA/$result")"
}

MATROSKA="matroska,webm"
QUICKTIME="mov,mp4,m4a,3gp,3g2,mj2"

expect a.mkv a.mkv "$MATROSKA" h264 -c:v libx264 -c:a flac
expect A.MKV A.MKV "$MATROSKA" h264 -c:v libx264 -c:a flac
expect a.mp4 a.mp4 "$QUICKTIME" h264 -c:v libx264 -c:a mp3
expect a.mov a.mov "$QUICKTIME" h264 -c:v libx264 -c:a pcm_s16le
expect a.avi a.avi avi mpeg4 -c:v mpeg4 -c:a mp3
expect a.ts a.ts mpegts h264 -c:v libx264 -c:a mp2

# WebM must not hold AAC.
expect a.webm a.mkv "$MATROSKA" vp8 -c:v libvpx -c:a libvorbis

# A Resolve export: DNx in .mov, and in .mkv.
DNX=(-s 1920x1080 -c:v dnxhd -b:v 185M -r 25 -pix_fmt yuv422p -c:a pcm_s16le)
expect a.mov a.mov "$QUICKTIME" dnxhd "${DNX[@]}"
expect a.mkv a.mkv "$MATROSKA" dnxhd "${DNX[@]}"

# HEVC, which the muxer ffmpeg picks for .m4v and .3gp refuses.
expect a.m4v a.m4v "$QUICKTIME" hevc -f mp4 -c:v libx265 -x265-params log-level=none -c:a mp3
expect a.3gp a.3gp "$QUICKTIME" hevc -f mp4 -c:v libx265 -x265-params log-level=none -c:a mp3

# MPEG-2 with B-frames, as on a DVD: some packets have no timestamp.
expect a.mpg a.mkv "$MATROSKA" mpeg2video -c:v mpeg2video -bf 2 -c:a mp2

# The new name may be taken.
rm -rf "${MEDIA:?}"/*
make_media a.webm "${SOURCE[@]}" -c:v libvpx -c:a libvorbis
echo "another file" >"$MEDIA/a.mkv"
run_script "aac replace" "$MEDIA/a.webm"
check "a.webm, a.mkv there: files" "a (1).mkv|a.mkv" "$(media_files)"
check "a.webm, a.mkv there: content" "another file" "$(head -c 12 "$MEDIA/a.mkv")"

# The same for FLAC.
rm -rf "${MEDIA:?}"/*
make_media dvd.mpg "${SOURCE[@]}" -r 25 -c:v mpeg2video -bf 2 -c:a mp2
run_script "flac replace" "$MEDIA/dvd.mpg"
check "flac replace dvd.mpg: files" "dvd.mkv" "$(media_files)"

finish
