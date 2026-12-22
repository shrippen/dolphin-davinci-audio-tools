#!/usr/bin/env bash
# No conversion may lose an audio track: the original is gone afterwards.
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

# Two tones as two tracks, titled like an OBS recording.
TRACKS=(-f lavfi -i "sine=440:d=1" -f lavfi -i "sine=880:d=1")
TITLES=(-metadata:s:a:0 title=Mic -metadata:s:a:1 title=Game)
PICTURE=(-f lavfi -i "testsrc2=s=320x240:d=1")

for script in "flac replace" "flac new" "wav container"; do
  rm -rf "${MEDIA:?}"/*
  make_media obs.mkv "${TRACKS[@]}" "${PICTURE[@]}" "${TITLES[@]}" -map 0 -map 1 -map 2 -c:a aac -c:v libx264

  run_script "$script" "$MEDIA/obs.mkv"
  result="$MEDIA/obs.mkv"
  if [[ "$script" == "flac new" ]]; then
    result="$MEDIA/obs (1).mkv"
  fi

  check "$script: tracks" 2 "$(count_streams "$result" a)"
  check "$script: titles" "Mic Game" "$(probe "$result" stream_tags=title a)"
done

# .flac holds one track: such a file is left alone, and the user is told.
for script in "flac replace" "flac new"; do
  rm -rf "${MEDIA:?}"/*
  : >"$STUB_LOG"
  make_media two.m4a "${TRACKS[@]}" -map 0 -map 1 -c:a aac

  run_script "$script" "$MEDIA/two.m4a"

  check "$script, sound only: files" "two.m4a" "$(media_files)"
  check "$script, sound only: tracks" 2 "$(count_streams "$MEDIA/two.m4a" a)"
  check "$script, sound only: told" 1 "$(grep -c 'notify.*Skipped: two.m4a (2 audio tracks.*Audio to WAV (.wav)' "$STUB_LOG")"
done

# zero_crossings FILE CHANNEL: about twice the frequency of the tone in the first second.
zero_crossings() {
  ffmpeg -nostdin -v error -i "$1" -t 1 \
    -af "pan=mono|c0=c$2,astats=metadata=1,ametadata=print:key=lavfi.astats.1.Zero_crossings:file=-" -f null - \
    | awk -F= '/=/ { count = $2 } END { print int(count / 200 + 0.5) * 100 }'
}

# .wav holds several tracks as channels (polywav): in order, as long as the longest.
rm -rf "${MEDIA:?}"/*
: >"$STUB_LOG"
make_media rec.mka -f lavfi -i "sine=500:d=1.2" -f lavfi -i "aevalsrc=sin(6283*t)|sin(12566*t):d=2" -map 0 -map 1 -c:a flac
run_script "wav file" "$MEDIA/rec.mka"
check "wav file, two tracks: files" "rec.wav" "$(media_files)"
check "wav file, two tracks: channels, length" "3,2.000000" "$(probe "$MEDIA/rec.wav" stream=channels,duration a)"
check "wav file, two tracks: no surround" "unknown" "$(probe "$MEDIA/rec.wav" stream=channel_layout a)"
check "wav file, two tracks: order" "500 1000 2000" \
  "$(zero_crossings "$MEDIA/rec.wav" 0) $(zero_crossings "$MEDIA/rec.wav" 1) $(zero_crossings "$MEDIA/rec.wav" 2)"
check "wav file, two tracks: told" 1 "$(grep -c 'rec.wav (2 tracks.* 3 channels)' "$STUB_LOG")"

# Whichever track is the longest.
for lengths in "3 1" "1 3" "3 2 1" "2 3 1" "1 2 3"; do
  rm -rf "${MEDIA:?}"/*
  inputs=()
  maps=()
  for length in $(tr ' ' '\n' <<<"$lengths"); do
    maps+=(-map "$((${#inputs[@]} / 4))")
    inputs+=(-f lavfi -i "sine=d=$length:r=48000")
  done
  make_media rec.mka "${inputs[@]}" "${maps[@]}" -c:a flac
  run_script "wav file" "$MEDIA/rec.mka"
  check "wav file, tracks of $lengths s: length" "3.000000" "$(probe "$MEDIA/rec.wav" stream=duration a)"
done

# An ffmpeg that stops too early and reports success (-t 1 in place of -rf64 auto).
SHORT="$SANDBOX/short-ffmpeg"
cat >"$SHORT" <<'STUB'
#!/usr/bin/env bash
if [[ " $* " == *" -progress "* ]]; then
  args=("${@/#-rf64/-t}")
  exec ffmpeg "${args[@]/#auto/1}"
fi
exec ffmpeg "$@"
STUB
chmod +x "$SHORT"
rm -rf "${MEDIA:?}"/*
make_media rec.mka "${TRACKS[@]}" -map 0 -map 1 -c:a flac -af apad=whole_dur=3
FFMPEG="$SHORT" run_script "wav file" "$MEDIA/rec.mka"
check "wav file, result too short: files" "rec.mka" "$(media_files)"

# ffprobe names a too short duration where the time starts again, as in joined recordings.
rm -rf "${MEDIA:?}"/*
make_media part.ts "${TRACKS[@]}" -map 0 -map 1 -c:a aac
cat "$MEDIA/part.ts" "$MEDIA/part.ts" "$MEDIA/part.ts" >"$MEDIA/joined.ts"
rm "$MEDIA/part.ts"
run_script "wav file" "$MEDIA/joined.ts"
check "wav file, joined recordings: seconds" 3 "$(probe "$MEDIA/joined.wav" stream=duration a | cut -d. -f1)"

# The sound changes its rate or its channels in the middle: ffmpeg would drop a part.
for second in "-ar 44100" "-ac 2"; do
  rm -rf "${MEDIA:?}"/*
  : >"$STUB_LOG"
  make_media 1.ts -f lavfi -i "sine=d=5:r=48000" -f lavfi -i "sine=d=2:r=48000" -map 0 -map 1 -c:a aac
  # shellcheck disable=SC2086 # two words
  make_media 2.ts -f lavfi -i "sine=d=2:r=48000" -f lavfi -i "sine=d=2:r=48000" -map 0 -map 1 -c:a aac $second
  cat "$MEDIA/1.ts" "$MEDIA/2.ts" >"$MEDIA/joined.ts"
  rm "$MEDIA/1.ts" "$MEDIA/2.ts"
  run_script "wav file" "$MEDIA/joined.ts"
  check "wav file, second part $second: files" "joined.ts" "$(media_files)"
  check "wav file, second part $second: told" 1 "$(grep -c 'notify.*Skipped: joined.ts (its sound changes' "$STUB_LOG")"
done

# make_mono COUNT: one mono track per channel
make_mono() {
  local maps=() index
  for ((index = 0; index < $1; index++)); do
    maps+=(-map 0)
  done
  rm -rf "${MEDIA:?}"/*
  : >"$STUB_LOG"
  make_media many.mka -f lavfi -i "sine=d=1" "${maps[@]}" -c:a flac
}

# Numbers of channels without a name of their own, and the most ffmpeg can merge.
for count in 9 64; do
  make_mono "$count"
  run_script "wav file" "$MEDIA/many.mka"
  check "wav file, $count tracks: channels" "$count" "$(probe "$MEDIA/many.wav" stream=channels a)"
done

make_mono 65
run_script "wav file" "$MEDIA/many.mka"
check "wav file, 65 tracks: files" "many.mka" "$(media_files)"
check "wav file, 65 tracks: told" 1 "$(grep -c 'Skipped: many.mka (65 channels' "$STUB_LOG")"

# A track that cannot be read would be missing: nothing is replaced.
rm -rf "${MEDIA:?}"/*
make_media phone.m4a "${TRACKS[@]}" -map 0 -map 1 -c:a aac
perl -0777 -pi -e 's/(esds.*?)mp4a(.*?)esds/$1apac$2none/s' "$MEDIA/phone.m4a"
run_script "wav file" "$MEDIA/phone.m4a"
check "wav file, unreadable track: files" "phone.m4a" "$(media_files)"

# .m4a holds several tracks.
for script in "aac replace" "aac new"; do
  rm -rf "${MEDIA:?}"/*
  make_media two.mka "${TRACKS[@]}" -map 0 -map 1 -c:a flac

  run_script "$script" "$MEDIA/two.mka"

  check "$script, sound only: tracks" 2 "$(count_streams "$MEDIA/two.m4a" a)"
done

# An iPhone recording with spatial sound: AAC, and a track ffmpeg cannot read (apac).
make_iphone() {
  rm -rf "${MEDIA:?}"/*
  : >"$STUB_LOG"
  make_media phone.mp4 "${PICTURE[@]}" "${TRACKS[@]}" -map 0 -map 1 -map 2 -c:v libx264 -c:a aac
  perl -0777 -pi -e 's/(esds.*?)mp4a(.*?)esds/$1apac$2none/s' "$MEDIA/phone.mp4"
  mv "$MEDIA/phone.mp4" "$MEDIA/phone.mov"
}

# Replacing would lose that track: the original stays, and the user is told.
for script in "flac replace" "wav container"; do
  make_iphone
  before=$(cksum <"$MEDIA/phone.mov")

  run_script "$script" "$MEDIA/phone.mov"

  check "$script, unreadable track: original" "phone.mov $before" "$(media_files) $(cksum <"$MEDIA/phone.mov")"
  check "$script, unreadable track: told" 1 "$(grep -c 'Skipped: phone.mov (1 audio track' "$STUB_LOG")"
done

# A new file takes what can be read.
make_iphone
run_script "flac new" "$MEDIA/phone.mov"
check "flac new, unreadable track: codecs" "flac" "$(probe "$MEDIA/phone.mkv" stream=codec_name a)"
check "flac new, unreadable track: told" 1 "$(grep -c 'Created: phone.mkv.*1 audio track' "$STUB_LOG")"

# No readable track at all: no silent file.
for script in "flac new" "flac replace" "wav container"; do
  rm -rf "${MEDIA:?}"/*
  : >"$STUB_LOG"
  make_media only.mp4 "${PICTURE[@]}" -f lavfi -i "sine=d=1" -c:v libx264 -c:a aac
  perl -0777 -pi -e 's/mp4a(.*?)esds/apac$1none/s' "$MEDIA/only.mp4"
  run_script "$script" "$MEDIA/only.mp4"
  check "$script, no readable track: files" "only.mp4" "$(media_files)"
  check "$script, no readable track: told" 1 "$(grep -c 'Skipped: only.mp4 (FFmpeg cannot read' "$STUB_LOG")"
done

# .mkv where the container cannot hold PCM.
while read -r source result codecs <&3; do
  rm -rf "${MEDIA:?}"/*
  # shellcheck disable=SC2086 # options
  make_media "$source" "${PICTURE[@]}" -f lavfi -i "sine=d=1" $(tr '_' '\n' <<<"$codecs" | sed 's/+/_/')
  run_script "wav container" "$MEDIA/$source"
  check "wav container $source: files" "$result" "$(media_files)"
  check "wav container $source: sound" "pcm_s16le" "$(probe "$MEDIA/$result" stream=codec_name a)"
  check "wav container $source: picture" 1 "$(count_streams "$MEDIA/$result" V)"
done 3<<'LIST'
tv.ts tv.mkv -c:v_libx264_-c:a_aac
cam.MTS cam.mkv -f_mpegts_-c:v_libx264_-c:a_ac3
web.webm web.mkv -c:v_libvpx_-c:a_libopus
dvd.mpg dvd.mkv -c:v_mpeg2video_-r_25_-c:a_mp2
old.m4v old.mkv -c:v_libx264_-c:a_aac
a.flv a.mkv -c:v_libx264_-c:a_aac
a.avi a.avi -c:v_mpeg4_-c:a_ac3
a.wmv a.wmv -c:v_wmv2_-c:a_wmav2
a.MP4 a.MP4 -c:v_libx264_-c:a_aac
a.mov a.mov -c:v_libx264_-c:a_aac
LIST

# ffprobe names the one track of a .ts twice.
rm -rf "${MEDIA:?}"/*
make_media one.ts -f lavfi -i "sine=d=1" -c:a aac
run_script "wav file" "$MEDIA/one.ts"
check "wav file, one track in .ts: files" "one.wav" "$(media_files)"

finish
