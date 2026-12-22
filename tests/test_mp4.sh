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

# No sound track, and no video.
rm -rf "${MEDIA:?}"/*
: >"$STUB_LOG"
make_media silent.mov -f lavfi -i "testsrc2=s=320x240:d=1" -c:v dnxhd -profile:v dnxhr_sq -pix_fmt yuv422p
make_media sound.wav -f lavfi -i "sine=d=1"
run_script mp4 "$MEDIA/silent.mov" "$MEDIA/sound.wav"
check "without sound, without video: files" "silent.mov|silent.mp4|sound.wav" "$(media_files)"
check "without video: told" 1 "$(grep -c 'notify.*Skipped: sound.wav' "$STUB_LOG")"

finish
