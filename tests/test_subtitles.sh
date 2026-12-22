#!/usr/bin/env bash
# Subtitles survive a change of container: text, time and language stay.
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

TONE=(-f lavfi -i "sine=d=1")
PICTURE=(-f lavfi -i "testsrc2=s=1920x1080:r=30:d=1")
VIDEO=(-c:v libx264 -pix_fmt yuv420p -c:a pcm_s16le)

printf '1\n00:00:00,100 --> 00:00:00,500\nErste Zeile\n' >"$SANDBOX/de.srt"
printf '1\n00:00:00,200 --> 00:00:00,700\nSecond line\n' >"$SANDBOX/en.srt"

# Sources made once: no subtitles, one track (mov_text, srt), two kinds (srt + ass).
make_media plain.mkv "${PICTURE[@]}" "${TONE[@]}" "${VIDEO[@]}"
make_media movtext.mp4 "${PICTURE[@]}" "${TONE[@]}" -i "$SANDBOX/de.srt" "${VIDEO[@]}" \
  -c:s mov_text -metadata:s:s:0 language=ger
make_media srt.mkv "${PICTURE[@]}" "${TONE[@]}" -i "$SANDBOX/de.srt" "${VIDEO[@]}" \
  -c:s srt -metadata:s:s:0 language=ger
make_media two.mkv "${PICTURE[@]}" "${TONE[@]}" -i "$SANDBOX/de.srt" -i "$SANDBOX/en.srt" \
  -map 0 -map 1 -map 2 -map 3 "${VIDEO[@]}" -c:s:0 srt -c:s:1 ass \
  -metadata:s:s:0 language=ger -metadata:s:s:1 language=eng
head -c 2000 /dev/urandom >"$SANDBOX/font.ttf"
make_media font.mkv -i "$MEDIA/two.mkv" -map 0 -c copy \
  -attach "$SANDBOX/font.ttf" -metadata:s:t mimetype=font/ttf
mv "$MEDIA"/* "$SANDBOX/"

# cues FILE TRACK: time and text of a subtitle track as srt, without style tags. Tenths of a
# second: in .mkv ffmpeg moves all streams by the 21 ms AAC starts early.
cues() {
  ffmpeg -nostdin -v error -i "$1" -map "0:s:$2" -f srt - 2>/dev/null |
    tr -d '\r' | sed 's/<[^>]*>//g; s/\(,[0-9]\)[0-9][0-9]/\1/g' | grep -vE '^[0-9]*$' | paste -sd' '
}

# expect SCRIPT TEMPLATE SOURCE RESULT [CODECS]: CODECS of the subtitle tracks in RESULT.
expect() {
  local name="$1 $2 -> $3" result="$MEDIA/$4" track tracks

  rm -rf "${MEDIA:?}"/*
  cp "$SANDBOX/$2" "$MEDIA/$3"
  tracks=$(count_streams "$MEDIA/$3" s)
  run_script "$1" "$MEDIA/$3"

  check "$name: video" 1 "$(count_streams "$result" v)"
  check "$name: subtitle tracks" "$tracks" "$(count_streams "$result" s)"
  check "$name: languages" "$(probe "$SANDBOX/$2" stream_tags=language s)" \
    "$(probe "$result" stream_tags=language s)"
  if [[ -n "${5:-}" ]]; then
    check "$name: codecs" "$5" "$(probe "$result" stream=codec_name s)"
  fi

  for ((track = 0; track < tracks; track++)); do
    check "$name: cues $track" "$(cues "$SANDBOX/$2" "$track")" "$(cues "$result" "$track")"
  done

  # A failed run leaves the original, whose subtitles would pass the checks above.
  check "$name: converted" 0 "$(grep -c 'Conversion failed' "$STUB_LOG")"
  : >"$STUB_LOG"
}

# mov_text into mkv
expect "flac replace" movtext.mp4 a.mp4 a.mkv subrip
expect "flac new" movtext.mp4 a.mp4 a.mkv subrip

# mkv subtitles into mov
expect "dnx replace" srt.mkv a.mkv a.mov mov_text
expect "dnx new" two.mkv a.mkv a.mov "mov_text mov_text"

# mkv subtitles into mp4; no codec check, the container is chosen by the script
expect "aac replace" srt.mkv a.mkv a.mkv
expect "aac new" two.mkv a.mkv a.mp4

# an attached font, as styled ass subtitles bring it: mov and mp4 cannot hold it, mkv can
expect "dnx new" font.mkv a.mkv a.mov "mov_text mov_text"
expect "aac new" font.mkv a.mkv a.mp4 "mov_text mov_text"

# Replacing would lose the font and the style of ass for good: skipped, the original stays.
for source in two.mkv font.mkv; do
  rm -rf "${MEDIA:?}"/*
  : >"$STUB_LOG"
  cp "$SANDBOX/$source" "$MEDIA/a.mkv"
  run_script "dnx replace" "$MEDIA/a.mkv"
  check "dnx replace $source: files" "a.mkv" "$(media_files)"
  check "dnx replace $source: told" 1 "$(grep -c 'Skipped: a.mkv' "$STUB_LOG")"
  : >"$STUB_LOG"
done
expect "aac replace" font.mkv a.mkv a.mkv "subrip ass"

# The font stays where .mkv stays .mkv, however the sound is converted.
for script in "flac replace" "wav container" "aac replace"; do
  rm -rf "${MEDIA:?}"/*
  cp "$SANDBOX/font.mkv" "$MEDIA/a.mkv"
  run_script "$script" "$MEDIA/a.mkv"
  check "$script font.mkv: attachments" 1 "$(count_streams "$MEDIA/a.mkv" t)"
done

# An .mkv under another name: MP4 cannot take the font.
rm -rf "${MEDIA:?}"/*
cp "$SANDBOX/font.mkv" "$MEDIA/a.mp4"
before=$(cksum <"$MEDIA/a.mp4")
run_script "aac replace" "$MEDIA/a.mp4"
check "aac replace, .mkv named a.mp4: original" "$before" "$(cksum <"$MEDIA/a.mp4")"
: >"$STUB_LOG"

# same container: kept as they are
expect "wav container" movtext.mp4 a.mp4 a.mp4 mov_text
expect "wav container" srt.mkv a.mkv a.mkv subrip
expect "flac replace" two.mkv a.mkv a.mkv "subrip ass"

# no subtitles
expect "flac replace" plain.mkv a.mkv a.mkv
expect "dnx new" plain.mkv a.mkv a.mov

# upper case extension; no script converts between containers into one, so ask the helper
source "$SCRIPTS/lib_media_helpers.sh"
set_subtitle_args "$SANDBOX/movtext.mp4" MKV
check "set_subtitle_args MKV" "-c:s:0 srt" "${SUBTITLE_ARGS[*]}"

finish
