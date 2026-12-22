#!/usr/bin/env bash
# What else a file holds does not stop a conversion: a cover, spatial sound, chapters, data.
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

PICTURE=(-f lavfi -i "testsrc2=s=640x360:r=25:d=1")
TONE=(-f lavfi -i "sine=d=1")
H264=(-c:v:0 libx264 -pix_fmt:v:0 yuv420p)

ffmpeg -nostdin -v error -f lavfi -i "color=red:s=64x64" -frames:v 1 "$SANDBOX/cover.jpg"
ffmpeg -nostdin -v error -f lavfi -i "color=blue:s=64x64" -frames:v 1 "$SANDBOX/cover.png"

fresh() {
  rm -rf "${MEDIA:?}"/*
  : >"$STUB_LOG"
}

run() {
  if [[ "$1" == mp4 ]]; then
    "$SCRIPTS/mp4" "$2" >"$SANDBOX/out.log" 2>&1 || fail "mp4 ended with $?"
    return
  fi
  run_script "$1" "$2"
}

covers() { echo $(($(count_streams "$1" v) - $(count_streams "$1" V))); }
told() { grep -c "^notify.*$1" "$STUB_LOG"; }

# --- A song with a cover is a sound file. .flac and .m4a keep the cover, .wav cannot.
for cover in jpg png; do
  for script in "flac replace:flac:1" "flac new:flac:1" "aac replace:m4a:1" "aac new:m4a:1" "wav file:wav:0"; do
    IFS=: read -r choice ext kept <<<"$script"
    fresh
    make_media song.mp3 "${TONE[@]}" -i "$SANDBOX/cover.$cover" -map 0 -map 1 -c:v copy -disposition:v attached_pic
    run "$choice" "$MEDIA/song.mp3"
    check "$choice, song with .$cover: sound" 1 "$(count_streams "$MEDIA/song.$ext" a)"
    check "$choice, song with .$cover: cover" "$kept" "$(covers "$MEDIA/song.$ext")"
    check "$choice, song with .$cover: loss told" "$((1 - kept))" "$(told 'without its cover')"
  done
done

fresh
make_media song.mp3 "${TONE[@]}" -i "$SANDBOX/cover.jpg" -map 0 -map 1 -c:v copy -disposition:v attached_pic
for script in "wav container" "dnx replace" mp4; do
  run "$script" "$MEDIA/song.mp3"
done
check "scripts for video leave a song alone" "song.mp3" "$(media_files)"
check "scripts for video say why" 3 "$(told Skipped)"

# --- A video with a cover. .mp4 keeps it, .mkv as an attachment; .mov does not hold one.
video_with_cover() {
  fresh
  make_media film.mp4 "${PICTURE[@]}" "${TONE[@]}" -i "$SANDBOX/cover.jpg" -map 0 -map 1 -map 2 \
    "${H264[@]}" -c:v:1 copy -disposition:v:1 attached_pic -c:a "$1" \
    -metadata:s:a:0 handler_name=Mic
}

for script in "flac replace:film.mkv:1" "flac new:film.mkv:1" "wav container:film.mp4:1" \
  "aac replace:film.mp4:1" "aac new:film (1).mp4:1" "dnx replace:film.mov:0" "dnx new:film.mov:0" "mp4:film (1).mp4:1"; do
  IFS=: read -r choice name kept <<<"$script"
  video_with_cover alac
  run "$choice" "$MEDIA/film.mp4"
  result="$MEDIA/$name"
  check "$choice, video with cover: video tracks" 1 "$(count_streams "$result" V)"
  check "$choice, video with cover: sound" 1 "$(count_streams "$result" a)"
  check "$choice, video with cover: cover" "$kept" "$(covers "$result")"
  check "$choice, video with cover: loss told" "$((1 - kept))" "$(told 'without its cover')"
done

# A film library: .mkv with fonts and both kinds of cover.
printf 'no font' >"$SANDBOX/a.ttf"
for script in "aac replace" "flac replace" "wav container"; do
  fresh
  make_media film.mkv "${PICTURE[@]}" "${TONE[@]}" -attach "$SANDBOX/a.ttf" -metadata:s:t:0 mimetype=font/ttf \
    -attach "$SANDBOX/cover.jpg" -metadata:s:t:1 mimetype=image/jpeg \
    -attach "$SANDBOX/cover.png" -metadata:s:t:2 mimetype=image/png "${H264[@]}" -c:a alac
  run "$script" "$MEDIA/film.mkv"
  result="$MEDIA/film.mkv"
  check "$script, .mkv with covers: files" "film.mkv" "$(media_files)"
  check "$script, .mkv with covers: covers" 2 "$(covers "$result")"
  check "$script, .mkv with covers: video tracks" 1 "$(count_streams "$result" V)"
  check "$script, .mkv with covers: font" "a.ttf" "$(probe "$result" stream_tags=filename t)"
  check "$script, .mkv with covers: same picture" "$(cksum <"$SANDBOX/cover.jpg")" \
    "$(ffmpeg -nostdin -v error -i "$result" -map 0:v:1 -c copy -f image2pipe - | cksum)"
  check "$script, .mkv with covers: no loss told" 0 "$(told 'without its cover')"
done

# Of two video tracks with titles an .mp4 for upload takes the first.
fresh
make_media two.mkv "${PICTURE[@]}" -f lavfi -i "smptebars=s=320x240:d=1" "${TONE[@]}" -map 0 -map 1 -map 2 \
  -c:v libx264 -c:a aac -metadata:s:v:0 title=Camera -metadata:s:v:1 title=Screen
run mp4 "$MEDIA/two.mkv"
check "mp4, two video tracks: the first" "Camera" "$(probe "$MEDIA/two.mp4" stream_tags=handler_name V)"

# --- An iPhone: a track of spatial sound (apac) ffmpeg cannot read.
phone() {
  fresh
  make_media phone.mp4 "${PICTURE[@]}" "${TONE[@]}" "${TONE[@]}" -map 0 -map 1 -map 2 "${H264[@]}" \
    -c:a:0 aac -c:a:1 alac -metadata:s:a:1 title=Mic -metadata:s:a:1 handler_name=Mic
  perl -0777 -pi -e 's/mp4a(.*?)esds/apac$1none/s' "$MEDIA/phone.mp4"
  mv "$MEDIA/phone.mp4" "$MEDIA/phone.mov"
}

for script in "aac new:phone.mp4:aac" "dnx new:phone (1).mov:pcm_s24le" "mp4:phone.mp4:aac"; do
  IFS=: read -r choice name codec <<<"$script"
  phone
  run "$choice" "$MEDIA/phone.mov"
  check "$choice, spatial sound: the readable track" "$codec" "$(probe "$MEDIA/$name" stream=codec_name a)"
  check "$choice, spatial sound: told" 1 "$(told 'Created: phone.*1 audio track')"
done

for script in "aac replace" "dnx replace"; do
  phone
  before="$(cksum <"$MEDIA/phone.mov")"
  run "$script" "$MEDIA/phone.mov"
  check "$script, spatial sound: original stays" "phone.mov $before" "$(media_files) $(cksum <"$MEDIA/phone.mov")"
  check "$script, spatial sound: told" 1 "$(told 'Skipped: phone.mov (1 audio track')"
done

# --- Chapters and a time code, which .mp4 and .mov store as tracks of their own.
printf ';FFMETADATA1\n[CHAPTER]\nTIMEBASE=1/1000\nSTART=0\nEND=500\ntitle=One\n[CHAPTER]\nTIMEBASE=1/1000\nSTART=500\nEND=1000\ntitle=Two\n' \
  >"$SANDBOX/chapters.txt"
for ext in mp4 mov; do
  for script in "dnx replace:mov" "aac replace:$ext"; do
    IFS=: read -r choice target <<<"$script"
    fresh
    make_media "film.$ext" "${PICTURE[@]}" "${TONE[@]}" -i "$SANDBOX/chapters.txt" -map_chapters 2 -map 0 -map 1 \
      "${H264[@]}" -c:a alac -timecode 10:00:00:00
    run "$choice" "$MEDIA/film.$ext"
    check "$choice, .$ext with chapters: files" "film.$target" "$(media_files)"
    check "$choice, .$ext with chapters: chapters" 2 \
      "$(ffprobe -v error -show_entries chapter=id -of csv=p=0 "$MEDIA/film.$target" | grep -c .)"
    check "$choice, .$ext with chapters: time code" "10:00:00:00" "$(probe "$MEDIA/film.$target" stream_tags=timecode V)"
  done
done

finish
