#!/usr/bin/env bash
# The DNx scripts keep the source's frame rate, constant.
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

# video FILE FIELD: a field of the first video stream, frames counted.
video() {
  ffprobe -v error -count_frames -select_streams v:0 -show_entries "stream=$2" \
    -of default=nw=1:nk=1 "$1" | head -1
}

# intervals FILE: how many different frame durations the video has (1 = constant rate).
intervals() {
  ffprobe -v error -select_streams v:0 -show_entries packet=duration_time \
    -of default=nw=1:nk=1 "$1" | sort -u | grep -c .
}

# pictures FILE: how many different pictures; a doubled DNx picture has the same bytes.
pictures() {
  ffmpeg -nostdin -v error -i "$1" -map 0:v:0 -c copy -f framemd5 - \
    | grep -v '^#' | awk '{ print $NF }' | sort -u | grep -c .
}

# convert SCRIPT SOURCE FFMPEG_ARGS...: an empty media folder, one source, converted.
convert() {
  local script="$1" source="$2"
  shift 2
  rm -rf "${MEDIA:?}"/*
  make_media "$source" "$@" -pix_fmt yuv420p -c:v libx264
  run_script "$script" "$MEDIA/$source"
}

for script in to_davinci_resolve_replace to_davinci_resolve_mov; do
  for rate in 24 25 30000/1001 60; do
    for ext in mp4 mkv; do
      picture=(-f lavfi -i "testsrc2=s=1920x1080:r=$rate:d=1")
      convert "$script" "a.$ext" "${picture[@]}"
      # The replace script removes the source, so a second copy is counted.
      make_media "source.$ext" "${picture[@]}" -pix_fmt yuv420p -c:v libx264
      frames="$(video "$MEDIA/source.$ext" nb_read_frames)"
      want="$rate"
      [[ "$want" == */* ]] || want="$want/1"
      check "$script $rate $ext: rate" "$want" "$(video "$MEDIA/a.mov" r_frame_rate)"
      check "$script $rate $ext: frames" "$frames" "$(video "$MEDIA/a.mov" nb_read_frames)"
    done
  done

  # Variable rate, like a phone: 30 fps for one second, then 10 fps for two. Without
  # B-frames (-bf 0), else mp4 states a shorter duration than the pictures last.
  vfr=(-f lavfi -i "testsrc2=s=1920x1080:r=30:d=3"
    -vf "select='lt(n,30)+not(mod(n,3))'" -fps_mode vfr -bf 0)
  convert "$script" "a.mp4" "${vfr[@]}"
  make_media "source.mp4" "${vfr[@]}" -pix_fmt yuv420p -c:v libx264
  want="$(probe "$MEDIA/source.mp4" format=duration)"
  got="$(probe "$MEDIA/a.mov" format=duration)"
  check "$script vfr: duration ($want -> $got)" 1 \
    "$(awk -v a="$want" -v b="$got" 'BEGIN { print (a - b <= 0.1 && b - a <= 0.1) }')"
  check "$script vfr: the fast rate" "30/1" "$(video "$MEDIA/a.mov" avg_frame_rate)"
  check "$script vfr: every picture kept" "$(pictures "$MEDIA/source.mp4")" "$(pictures "$MEDIA/a.mov")"
  check "$script vfr: constant rate" 1 "$(intervals "$MEDIA/a.mov")"

  # Interlaced: ffprobe may name the rate of the half pictures, 50, for 25 pictures.
  convert "$script" "a.mkv" -f lavfi -i "testsrc2=s=1920x1080:r=25:d=1" -x264-params tff=1 -flags +ildct+ilme
  check "$script interlaced: rate" "25/1" "$(video "$MEDIA/a.mov" r_frame_rate)"
done

finish
