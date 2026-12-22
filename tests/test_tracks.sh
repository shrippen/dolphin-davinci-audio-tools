#!/usr/bin/env bash
# No conversion may lose an audio track: the original is gone afterwards.
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

# Two tones as two tracks, titled like an OBS recording.
TRACKS=(-f lavfi -i "sine=440:d=1" -f lavfi -i "sine=880:d=1")
TITLES=(-metadata:s:a:0 title=Mic -metadata:s:a:1 title=Game)
PICTURE=(-f lavfi -i "testsrc2=s=320x240:d=1")

for script in audio2flac_replace audio2flac_mkv audio2wav_replace; do
  rm -rf "${MEDIA:?}"/*
  make_media obs.mkv "${TRACKS[@]}" "${PICTURE[@]}" "${TITLES[@]}" -map 0 -map 1 -map 2 -c:a aac -c:v libx264

  run_script "$script" "$MEDIA/obs.mkv"
  result="$MEDIA/obs.mkv"
  if [[ "$script" == audio2flac_mkv ]]; then
    result="$MEDIA/obs (1).mkv"
  fi

  check "$script: tracks" 2 "$(count_streams "$result" a)"
  check "$script: titles" "Mic Game" "$(probe "$result" stream_tags=title a)"
done

# .flac and .wav hold one track: such a file is left alone, and the user is told.
for script in audio2flac_replace audio2flac_mkv audio2wav; do
  rm -rf "${MEDIA:?}"/*
  : >"$STUB_LOG"
  make_media two.m4a "${TRACKS[@]}" -map 0 -map 1 -c:a aac

  run_script "$script" "$MEDIA/two.m4a"

  check "$script, sound only: files" "two.m4a" "$(media_files)"
  check "$script, sound only: tracks" 2 "$(count_streams "$MEDIA/two.m4a" a)"
  check "$script, sound only: told" 1 "$(grep -c 'notify.*Skipped: two.m4a (2 audio tracks' "$STUB_LOG")"
done

# .m4a holds several tracks.
for script in audio2aac_replace audio2aac_mkv; do
  rm -rf "${MEDIA:?}"/*
  make_media two.mka "${TRACKS[@]}" -map 0 -map 1 -c:a flac

  run_script "$script" "$MEDIA/two.mka"

  check "$script, sound only: tracks" 2 "$(count_streams "$MEDIA/two.m4a" a)"
done

# ffprobe names the one track of a .ts twice.
rm -rf "${MEDIA:?}"/*
make_media one.ts -f lavfi -i "sine=d=1" -c:a aac
run_script audio2wav "$MEDIA/one.ts"
check "audio2wav, one track in .ts: files" "one.wav" "$(media_files)"

finish
