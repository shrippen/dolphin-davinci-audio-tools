#!/usr/bin/env bash
# The way back from Resolve: DNx and PCM become an .mp4 every player and upload takes.
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

DNXHR=(-c:v dnxhd -profile:v dnxhr_sq -pix_fmt yuv422p -c:a pcm_s24le)

# make_export FILE SIZE: like an export of Resolve, with two sound tracks.
make_export() {
  make_media "$1" -f lavfi -i "testsrc2=s=$2:r=25:d=1" -f lavfi -i "sine=440:d=1" \
    -f lavfi -i "sine=880:d=1" -map 0 -map 1 -map 2 "${DNXHR[@]}"
}

make_export "my film.mov" 1280x720
before=$(cksum <"$MEDIA/my film.mov")
run_script mp4 "$MEDIA/my film.mov"
result="$MEDIA/my film.mp4"

check "files" "my film.mov|my film.mp4" "$(media_files)"
check "original" "$before" "$(cksum <"$MEDIA/my film.mov")"
check "picture" "h264,1280,720,yuv420p,25/1" "$(probe "$result" stream=codec_name,width,height,pix_fmt,r_frame_rate v)"
check "sound" "aac,48000,1 aac,48000,1" "$(probe "$result" stream=codec_name,sample_rate,channels a)"
check "index in front" 1 "$(($(grep -abo moov "$result" | head -1 | cut -d: -f1) < $(grep -abo mdat "$result" | head -1 | cut -d: -f1)))"

run_script mp4 "$result"
check "from .mp4: files" "my film (1).mp4|my film.mov|my film.mp4" "$(media_files)"

# 4:2:0 needs even sides.
rm -rf "${MEDIA:?}"/*
make_export odd.mov 321x241
run_script mp4 "$MEDIA/odd.mov"
check "odd size" "320,240" "$(probe "$MEDIA/odd.mp4" stream=width,height v)"

# Variable rate: 30 pictures a second, then 10. A slower constant rate would drop some.
rm -rf "${MEDIA:?}"/*
make_media phone.mov -f lavfi -i "testsrc2=s=320x240:r=30:d=9" -bf 0 -c:v libx264 -pix_fmt yuv420p \
  -vf "select='lt(n,90)+not(mod(n,3))',settb=1/90000,setpts=PTS+301*mod(N\,7)" -fps_mode passthrough \
  -enc_time_base 1/90000 -video_track_timescale 90000
run_script mp4 "$MEDIA/phone.mov"
rate="$(probe "$MEDIA/phone.mp4" stream=avg_frame_rate v)"
check "variable rate: the fast one ($rate)" 1 "$((${rate%/*} >= 29 * ${rate#*/}))"

# RGB becomes the colours a player expects for HD, and the file names them.
rm -rf "${MEDIA:?}"/*
make_media rgb.mov -f lavfi -i "color=0xC02020:s=1920x1080:r=25:d=0.2" -c:v qtrle -pix_fmt rgb24
run_script mp4 "$MEDIA/rgb.mov"
check "RGB: colours named" "tv,bt709" "$(probe "$MEDIA/rgb.mp4" stream=color_range,color_space v)"
# BT.709: 16 + 219 * (0.2126 * 192 + 0.7874 * 32) / 255 = 73
luma="$(ffmpeg -nostdin -v error -i "$MEDIA/rgb.mp4" -frames:v 1 -f rawvideo - 2>/dev/null | head -c 1 | od -An -tu1)"
check "RGB: brightness ($luma)" 1 "$((luma >= 71 && luma <= 75))"

# HDR in RGB keeps the names of its curve and primaries: neither is converted.
rm -rf "${MEDIA:?}"/*
make_media hdr.mkv -f lavfi -i "color=0xC02020:s=320x240:r=25:d=0.2" -c:v libx264rgb -pix_fmt rgb24 \
  -color_primaries bt2020 -color_trc smpte2084
run_script mp4 "$MEDIA/hdr.mkv"
check "HDR in RGB: names kept" "bt709,smpte2084,bt2020" \
  "$(probe "$MEDIA/hdr.mp4" stream=color_space,color_transfer,color_primaries v)"

# The only sound cannot be read: no silent .mp4.
rm -rf "${MEDIA:?}"/*
make_media only.mp4 -f lavfi -i "testsrc2=s=320x240:d=1" -f lavfi -i "sine=d=1" -c:v libx264 -c:a aac
perl -0777 -pi -e 's/mp4a(.{4,60}?)esds/apac$1none/s' "$MEDIA/only.mp4"
mv "$MEDIA/only.mp4" "$MEDIA/only.mov"
run_script mp4 "$MEDIA/only.mov"
check "unreadable sound: files" "only.mov" "$(media_files)"

# No sound track, and no video.
rm -rf "${MEDIA:?}"/*
: >"$STUB_LOG"
make_media silent.mov -f lavfi -i "testsrc2=s=320x240:d=1" -c:v dnxhd -profile:v dnxhr_sq -pix_fmt yuv422p
make_media sound.wav -f lavfi -i "sine=d=1"
run_script mp4 "$MEDIA/silent.mov" "$MEDIA/sound.wav"
check "without sound, without video: files" "silent.mov|silent.mp4|sound.wav" "$(media_files)"
check "without video: told" 1 "$(grep -c 'notify.*Skipped: sound.wav' "$STUB_LOG")"

finish
