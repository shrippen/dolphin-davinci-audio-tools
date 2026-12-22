#!/usr/bin/env bash
# The DNx scripts convert any picture size: DNxHD only for 1920x1080, DNxHR SQ else.
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

HD="codec_name=dnxhd|profile=DNXHD|width=1920|height=1080"

# picture FILE: codec, profile and size of the video.
picture() {
  ffprobe -v error -select_streams v:0 -show_entries stream=codec_name,profile,width,height \
    -of default=nw=1 "$1" 2>/dev/null | paste -sd'|'
}

# sr SIZE: what a DNxHR SQ result of that size (WxH) looks like.
sr() { echo "codec_name=dnxhd|profile=DNXHR SQ|width=${1%x*}|height=${1#*x}"; }

# source_video FILE SIZE: testsrc takes odd sizes, ffv1 keeps them.
source_video() {
  make_media "$1" -f lavfi -i "testsrc=s=$2:r=30:d=0.2" -c:v ffv1
}

# rotated FILE SIZE DEGREES: stored as SIZE, to be shown turned, as phones record.
rotated() {
  make_media stored.mp4 -f lavfi -i "testsrc2=s=$2:r=30:d=0.2" -pix_fmt yuv420p -c:v libx264
  make_media "$1" -display_rotation "$3" -i "$MEDIA/stored.mp4" -c copy
  rm "$MEDIA/stored.mp4"
}

# expect SCRIPT FILE PICTURE CODEC_NAME: converts the source lying in the media folder.
expect() {
  local size="${3#*|width=}"
  size="${size/|height=/x}"
  : >"$STUB_LOG"
  run_script "$1" "$MEDIA/$2"
  check "$1 $2: picture" "$3" "$(picture "$MEDIA/${2%.*}.mov")"
  # "… DNxHD (1920x1080)", or "… (DNxHD, 1920x1080)" where the replace script renames.
  check "$1 $2: codec named" 1 "$(grep -cE "^notify .*$4(, | \()$size\)" "$STUB_LOG")"
  rm -rf "${MEDIA:?}"/*
}

for script in to_davinci_resolve_replace to_davinci_resolve_mov; do
  source_video "1920x1080.mkv" 1920x1080
  expect "$script" "1920x1080.mkv" "$HD" DNxHD

  # size:result, odd sizes stay as they are
  for size in 1080x1920 1280x720 853x480 855x481 640x360 1440x1080 3840x2160 256x120; do
    source_video "$size.mkv" "$size"
    expect "$script" "$size.mkv" "$(sr "$size")" "DNxHR SQ"
  done

  rotated "portrait90.mp4" 1920x1080 90
  expect "$script" "portrait90.mp4" "$(sr 1080x1920)" "DNxHR SQ"
  rotated "portrait270.mp4" 1920x1080 270
  expect "$script" "portrait270.mp4" "$(sr 1080x1920)" "DNxHR SQ"
  rotated "turned.mp4" 1080x1920 90
  expect "$script" "turned.mp4" "$HD" DNxHD
  rotated "upside.mp4" 1920x1080 180
  expect "$script" "upside.mp4" "$HD" DNxHD

  # Below DNxHR's smallest picture (256x120): skipped, the original stays.
  for size in 160x120 255x120 256x119; do
    : >"$STUB_LOG"
    source_video "$size.mkv" "$size"
    run_script "$script" "$MEDIA/$size.mkv"
    check "$script $size: files" "$size.mkv" "$(media_files)"
    check "$script $size: skipped" 1 "$(grep -c "Skipped: $size.mkv (" "$STUB_LOG")"
    check "$script $size: not failed" 0 "$(grep -c "failed" "$STUB_LOG")"
    rm -rf "${MEDIA:?}"/*
  done
done

finish
