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

# .flac and .wav hold one track: such a file is left alone, and the user is told.
for script in "flac replace" "flac new" "wav file"; do
  rm -rf "${MEDIA:?}"/*
  : >"$STUB_LOG"
  make_media two.m4a "${TRACKS[@]}" -map 0 -map 1 -c:a aac

  run_script "$script" "$MEDIA/two.m4a"

  check "$script, sound only: files" "two.m4a" "$(media_files)"
  check "$script, sound only: tracks" 2 "$(count_streams "$MEDIA/two.m4a" a)"
  check "$script, sound only: told" 1 "$(grep -c 'notify.*Skipped: two.m4a (2 audio tracks' "$STUB_LOG")"
done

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

# .ts cannot hold PCM; ffmpeg writes a data stream instead and reports success.
rm -rf "${MEDIA:?}"/*
make_media tv.ts "${PICTURE[@]}" -f lavfi -i "sine=d=1" -c:v libx264 -c:a aac
run_script "wav container" "$MEDIA/tv.ts"
check "wav container tv.ts: sound still there" 1 "$(count_streams "$MEDIA/tv.ts" a | sed 's/^2$/1/')"
check "wav container tv.ts: files" "tv.ts" "$(media_files)"

# ffprobe names the one track of a .ts twice.
rm -rf "${MEDIA:?}"/*
make_media one.ts -f lavfi -i "sine=d=1" -c:a aac
run_script "wav file" "$MEDIA/one.ts"
check "wav file, one track in .ts: files" "one.wav" "$(media_files)"

finish
