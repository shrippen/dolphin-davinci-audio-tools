#!/usr/bin/env bash
# Nothing gets lost with the original: every video track, titles, 24 bit, the cover.
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

PICTURE=(-f lavfi -i "testsrc2=s=640x360:r=25:d=1")
H264=(-c:v libx264 -pix_fmt yuv420p)

fresh() {
  rm -rf "${MEDIA:?}"/*
  : >"$STUB_LOG"
}

# real_videos FILE: how many video tracks, covers not counted.
real_videos() { count_streams "$1" V; }
covers() { echo $(($(count_streams "$1" v) - $(count_streams "$1" V))); }

# told TEXT: how many messages hold it.
told() { grep -c "^notify.*$1" "$STUB_LOG"; }

# sound FILE [CHANNEL]: a checksum of the sound at 24 bit, of one channel or of all.
sound() {
  ffmpeg -nostdin -v error -i "$1" -map 0:a:0 ${2:+-af "channelmap=$2:1C"} -c:a pcm_s24le -f md5 - 2>&1 | tail -1
}

# --- A second video track, e.g. camera and screen.
for script in "flac replace" "flac new" "wav container"; do
  fresh
  make_media two.mkv "${PICTURE[@]}" -f lavfi -i "smptebars=s=320x240:d=1" -f lavfi -i sine=d=1 \
    -map 0 -map 1 -map 2 "${H264[@]}" -c:a aac
  run_script "$script" "$MEDIA/two.mkv"
  result="$MEDIA/two.mkv"
  [[ "$script" == "flac new" ]] && result="$MEDIA/two (1).mkv"
  check "$script: both video tracks" 2 "$(real_videos "$result")"
done

# --- Titles of tracks. .mp4, .mov and .m4a keep them as handler_name.
TITLED=(-metadata:s:a:0 title=Mic "-metadata:s:a:1" "title=Game, left")
for script in "aac new" "aac replace" "dnx new" "mp4"; do
  fresh
  make_media rec.mkv "${PICTURE[@]}" -f lavfi -i sine=d=1 -f lavfi -i sine=900:d=1 \
    -map 0 -map 1 -map 2 "${H264[@]}" -c:a flac "${TITLED[@]}" -metadata:s:v:0 title=Screen
  if [[ "$script" == mp4 ]]; then
    "$SCRIPTS/mp4" "$MEDIA/rec.mkv" >"$SANDBOX/out.log" 2>&1 || fail "mp4 ended with $?"
  else
    run_script "$script" "$MEDIA/rec.mkv"
  fi
  case "$script" in
    "aac replace") tag=title result=rec.mkv ;;
    "dnx new") tag=handler_name result=rec.mov ;;
    *) tag=handler_name result=rec.mp4 ;;
  esac
  check "$script: titles" 'Mic "Game, left"' "$(probe "$MEDIA/$result" stream_tags=$tag a)"
  check "$script: title of the picture" "Screen" "$(probe "$MEDIA/$result" stream_tags=$tag V)"
done

fresh
make_media rec.mka -f lavfi -i sine=d=1 -f lavfi -i sine=900:d=1 -map 0 -map 1 -c:a flac "${TITLED[@]}"
cp "$MEDIA/rec.mka" "$SANDBOX/rec.mka"
run_script "aac replace" "$MEDIA/rec.mka"
check "aac, sound only: titles" 'Mic "Game, left"' "$(probe "$MEDIA/rec.m4a" stream_tags=handler_name a)"

# .wav and .flac know no titles of tracks: they go into the comment.
fresh
make_media rec.mka -f lavfi -i sine=d=1 -f lavfi -i "aevalsrc=0.1|0.2:d=1" -map 0 -map 1 -c:a flac \
  "${TITLED[@]}" -metadata comment=Take2
run_script "wav file" "$MEDIA/rec.mka"
check "wav file: titles by channel" '"Take2; Mic (channel 1), Game, left (channels 2-3)"' \
  "$(probe "$MEDIA/rec.wav" format_tags=comment)"

for script in "wav file" "flac replace"; do
  fresh
  make_media one.mka -f lavfi -i sine=d=1 -c:a aac -metadata:s:a:0 title=Mic
  run_script "$script" "$MEDIA/one.mka"
  check "$script: title of the only track" "Mic" "$(probe "$MEDIA"/one.* format_tags=comment)"
done

# --- More than 16 bit: the sound stays the same to the last bit.
LOUD=(-f lavfi -i "aevalsrc=0.7*sin(2764*t):s=48000:d=1")
for source in pcm_s24le:s32 pcm_s32le:s32 pcm_f32le:flt alac:s32p; do
  for script in "wav file" "flac replace"; do
    fresh
    codec="${source%:*}"
    make_media deep.mka "${LOUD[@]}" -c:a "$codec" -sample_fmt "${source#*:}"
    want="$(sound "$MEDIA/deep.mka")"
    run_script "$script" "$MEDIA/deep.mka"
    result="$(media_files)"
    if [[ "$source $script" == "pcm_s32le"* ]]; then
      # 24 bit is the most Resolve needs; what matters is that 16 is exceeded.
      check "$script of $source: bits" 24 "$(probe "$MEDIA/$result" stream=bits_per_raw_sample a)"
    else
      check "$script of $source: same sound" "$want" "$(sound "$MEDIA/$result")"
    fi
  done
done

# Louder than full scale, which only float holds.
fresh
make_media hot.mka -f lavfi -i "aevalsrc=2*sin(2764*t):s=48000:d=1" -c:a pcm_f32le
run_script "wav file" "$MEDIA/hot.mka"
check "wav file of float: stays float" "pcm_f32le" "$(probe "$MEDIA/hot.wav" stream=codec_name a)"

fresh
make_media hot.wv -f lavfi -i "aevalsrc=2*sin(2764*t):s=48000:d=1" -c:a wavpack -sample_fmt fltp
run_script "wav file" "$MEDIA/hot.wv"
check "wav file of WavPack in float: stays float" "pcm_f32le" "$(probe "$MEDIA/hot.wav" stream=codec_name a)"

# In .mp4, also where the rate is changed: ffmpeg then names 32 bit for sound of 24.
for ext in mp4 mov mkv; do
  fresh
  make_media "deep.$ext" "${PICTURE[@]}" -f lavfi -i "aevalsrc=0.7*sin(2764*t):s=44100:d=1" \
    "${H264[@]}" -c:a pcm_s24le -bits_per_raw_sample:a 24
  want="$(ffmpeg -nostdin -v error -i "$MEDIA/deep.$ext" -map 0:a -ar 48000 -c:a pcm_s24le -f md5 -)"
  run_script "wav container" "$MEDIA/deep.$ext"
  check "wav container, 24 bit .$ext: same sound" "$want" "$(sound "$MEDIA/deep.$ext")"
done

# A 16 bit track beside one of 24 does not drag it down.
fresh
make_media mix.mka "${LOUD[@]}" "${LOUD[@]}" -map 0 -map 1 -c:a:0 pcm_s16le -c:a:1 pcm_s24le
want="$(ffmpeg -nostdin -v error -i "$MEDIA/mix.mka" -map 0:a:1 -c:a pcm_s24le -f md5 -)"
run_script "wav file" "$MEDIA/mix.mka"
check "wav file, 16 and 24 bit: second track" "$want" "$(sound "$MEDIA/mix.wav" 1)"

# Lossy sound has no depth: 16 bit as before.
fresh
make_media lossy.m4a -f lavfi -i sine=d=1 -c:a aac
run_script "wav file" "$MEDIA/lossy.m4a"
check "wav file of AAC: 16 bit" "pcm_s16le" "$(probe "$MEDIA/lossy.wav" stream=codec_name a)"

finish
