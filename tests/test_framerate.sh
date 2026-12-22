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

  # 30 pictures a second, then 10, in files whose r_frame_rate does not help: times that are
  # no multiple of one duration (ffprobe names 90000/1), and an interlaced picture.
  uneven=(-f lavfi -i "testsrc2=s=1920x1080:r=30:d=9" -bf 0
    -vf "select='lt(n,90)+not(mod(n,3))',settb=1/90000,setpts=PTS+301*mod(N\,7)" -fps_mode passthrough
    -enc_time_base 1/90000 -video_track_timescale 90000)
  interlaced=(-f lavfi -i "testsrc2=s=1920x1080:r=30:d=9" -bf 0
    -vf "select='lt(n,90)+not(mod(n,3))',setfield=tff" -fps_mode vfr -flags +ildct+ilme -x264-params tff=1)
  # Files that name only a slow rate: one that starts slowly (24, then 30; only the start is
  # looked at), and a variable one copied into .mkv (only the average is named).
  slow_start=(-f lavfi -i "testsrc2=s=1920x1080:r=120:d=12" -bf 0
    -vf "select='lt(n,720)*not(mod(n,5))+gte(n,720)*not(mod(n,4))'" -fps_mode vfr)
  copied=(-f lavfi -i "testsrc2=s=1920x1080:r=30:d=9" -bf 0
    -vf "select='lt(n,90)+not(mod(n,3))'" -fps_mode vfr)
  for kind in uneven interlaced slow_start copied; do
    declare -n args="$kind"
    rm -rf "${MEDIA:?}"/*
    make_media "source.mp4" "${args[@]}" -pix_fmt yuv420p -c:v libx264
    name="a.mp4"
    if [[ "$kind" == copied ]]; then
      name="a.mkv"
    fi
    ffmpeg -nostdin -v error -i "$MEDIA/source.mp4" -c copy "$MEDIA/$name"
    if [[ "$kind" == uneven ]]; then
      cp "$MEDIA/source.mp4" "$MEDIA/$name"
    fi
    run_script "$script" "$MEDIA/$name"
    if [[ "$kind" == uneven ]]; then
      check "$script uneven: r_frame_rate of the source" "90000/1" "$(video "$MEDIA/source.mp4" r_frame_rate)"
    fi
    rate="$(video "$MEDIA/a.mov" avg_frame_rate)"
    check "$script $kind: rate no higher than needed ($rate)" 1 "$((${rate%/*} <= 30 * ${rate#*/}))"
    check "$script $kind: every picture kept" "$(pictures "$MEDIA/source.mp4")" "$(pictures "$MEDIA/a.mov")"
  done
done

# Joined recordings: the times start again, the rate does not double.
rm -rf "${MEDIA:?}"/*
make_media part.ts -f lavfi -i "testsrc2=s=320x240:r=25:d=3" -pix_fmt yuv420p -c:v libx264
cat "$MEDIA/part.ts" "$MEDIA/part.ts" >"$MEDIA/joined.ts"
source "$SCRIPTS/lib_media_helpers.sh"
check "joined: rate" "25/1" "$(video_frame_rate "$MEDIA/joined.ts")"

# rate_of FILE FFMPEG_ARGS...: the rate chosen for a small video made with these options.
rate_of() {
  local file="$MEDIA/$1"
  shift
  make_media small.mp4 -f lavfi -i "$1" -bf 0 "${@:2}" -pix_fmt yuv420p -c:v libx264
  if [[ "$file" != *.mp4 ]]; then
    ffmpeg -nostdin -v error -y -i "$MEDIA/small.mp4" -c copy "$file"
  else
    file="$MEDIA/small.mp4"
  fi
  video_frame_rate "$file" | sed 's|/1$||'
}
SMALL="testsrc2=s=320x240"

# 24, 30 and 12 pictures a second in turn. .flv holds no duration of a picture: ffmpeg needs
# more room there than the times tell.
turns="select='lt(mod(n,104),50)*not(mod(mod(n,104),5))+gte(mod(n,104),50)*lt(mod(n,104),74)*not(mod(mod(n,104)-50,4))
  +gte(mod(n,104),74)*not(mod(mod(n,104)-74,10))'"
check "variable .flv: rate" "30" "$(rate_of a.flv "$SMALL:r=120:d=17" -vf "$turns" -fps_mode vfr)"

# Uneven times, copied from .ts into .mkv: ffprobe names 30000/1.
make_media uneven.ts -f lavfi -i "$SMALL:r=30:d=4" -bf 0 -pix_fmt yuv420p -c:v libx264 \
  -vf "settb=1/90000,setpts=PTS+301*mod(N\,7)" -fps_mode passthrough -enc_time_base 1/90000
ffmpeg -nostdin -v error -y -i "$MEDIA/uneven.ts" -c copy "$MEDIA/uneven.mkv"
check "30000/1 named: rate" "30" "$(video_frame_rate "$MEDIA/uneven.mkv" | sed 's|/1$||')"

# The recorder stalls once, three pictures follow at once: no reason for 240.
stall="setpts='(N+if(gte(N,200),15)-if(gte(N,200)*lt(N,203),(N-200)*0.95))/30/TB'"
check "stall: rate" "30" "$(rate_of a.mp4 "$SMALL:r=30:d=13" -vf "$stall" -fps_mode vfr -enc_time_base 1/90000)"

# Faster than 30 for a while, then steady.
faster="select='lt(n,360)*not(mod(n,2))+gte(n,360)'"
check "30, then 60: rate" "60" "$(rate_of a.mp4 "$SMALL:r=60:d=12" -vf "$faster" -fps_mode vfr | sed 's|60000/1001|60|')"

# A short faster stretch is no stall: 24, 2 s with 30, 24.
stretch="select='(lt(n,3600)+gte(n,3840))*not(mod(n,5))+gte(n,3600)*lt(n,3840)*not(mod(n,4))'"
check "short fast stretch: rate" "30" "$(rate_of a.mp4 "$SMALL:r=120:d=60" -vf "$stretch" -fps_mode vfr)"

# One pause, copied into .mkv: ffprobe names the average, 29.6.
pause="setpts='(N+if(gte(N,200),6))/30/TB'"
check "pause in .mkv: rate" "30" "$(rate_of a.mkv "$SMALL:r=30:d=13" -vf "$pause" -fps_mode vfr -enc_time_base 1/90000)"

# Files without a time for each picture: what they name is all there is.
for rate in 24 50; do
  make_media "$rate.avi" -f lavfi -i "$SMALL:r=$rate:d=4" -c:v mpeg4 -bf 1
  check "$rate in .avi with B-frames: rate" "$rate/1" "$(video_frame_rate "$MEDIA/$rate.avi")"
done
make_media 50.m2v -f lavfi -i "$SMALL:r=50:d=4" -pix_fmt yuv420p -c:v mpeg2video -bf 2
check "raw MPEG-2: rate" "50/1" "$(video_frame_rate "$MEDIA/50.m2v")"

# A German desktop writes 0,5: mawk, the awk of Ubuntu, then stops reading at the point.
mkdir "$SANDBOX/locale"
localedef -i de_DE -f UTF-8 "$SANDBOX/locale/de_DE.UTF-8"
export LOCPATH="$SANDBOX/locale"
export LC_ALL=de_DE.UTF-8
check "German locale is set" "," "$(locale decimal_point)"
for rate in 24 30000/1001 60; do
  make_media german.mp4 -f lavfi -i "$SMALL:r=$rate:d=4" -pix_fmt yuv420p -c:v libx264
  check "$rate on a German desktop: rate" "${rate%/1001}" \
    "$(video_frame_rate "$MEDIA/german.mp4" | sed 's|/1001$||; s|/1$||')"
done

finish
