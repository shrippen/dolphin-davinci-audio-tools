#!/usr/bin/env bash
# Shared media detection helpers for conversion scripts.

is_valid_file() {
    local input_file="$1"
    local min_size=1024

    if [[ ! -f "$input_file" || ! -r "$input_file" ]]; then
        return 1
    fi

    local file_size
    file_size=$(stat -c%s "$input_file" 2>/dev/null || echo 0)
    if [[ $file_size -lt $min_size ]]; then
        return 1
    fi

    if ! ffprobe -v error -show_format "$input_file" >/dev/null 2>&1; then
        return 1
    fi

    return 0
}

detect_audio_streams() {
    local input_file="$1"
    local audio_streams
    audio_streams=$(ffprobe -v error -select_streams a -show_entries stream=codec_name -of csv=p=0 "$input_file" 2>/dev/null)
    if [[ -z "$audio_streams" ]]; then
        echo "none"
    else
        echo "$audio_streams"
    fi
}

has_audio_streams() {
    [[ $(detect_audio_streams "$1") != "none" ]]
}

# By index, because ffprobe names the streams of a .ts twice (program and file).
count_audio_tracks() {
    ffprobe -v error -select_streams a -show_entries stream=index -of csv=p=0 "$1" 2>/dev/null \
        | grep -o '[0-9]*' | sort -u | wc -l
}

# set_audio_maps FILE: fills AUDIO_MAPS with a -map for every track ffmpeg can decode and
# counts the others in UNREADABLE_TRACKS, e.g. the spatial sound of an iPhone (apac).
set_audio_maps() {
    local count index
    count=$(count_audio_tracks "$1")
    AUDIO_MAPS=()
    UNREADABLE_TRACKS=0

    for ((index = 0; index < count; index++)); do
        if "$FFMPEG" -nostdin -v quiet -i "$1" -map "0:a:$index" -t 0.1 -f null - >/dev/null 2>&1; then
            AUDIO_MAPS+=(-map "0:a:$index")
        else
            UNREADABLE_TRACKS=$((UNREADABLE_TRACKS + 1))
        fi
    done
}

# has_all_tracks ORIGINAL RESULT: ffmpeg can report success and still lose the sound, e.g.
# PCM in .ts.
has_all_tracks() {
    [[ $(count_audio_tracks "$1") -eq $(count_audio_tracks "$2") ]]
}

has_aac_audio() {
    local input_file="$1"
    local audio_streams
    audio_streams=$(detect_audio_streams "$input_file")
    if [[ "$audio_streams" == "none" ]]; then
        return 1
    fi
    if echo "$audio_streams" | grep -q "aac"; then
        return 0
    else
        return 1
    fi
}

has_video_streams() {
    local input_file="$1"
    local video_streams
    video_streams=$(ffprobe -v error -select_streams v -show_entries stream=codec_type -of csv=p=0 "$input_file" 2>/dev/null)
    [[ -n "$video_streams" ]]
}

is_audio_only() {
    has_audio_streams "$1" && ! has_video_streams "$1"
}

detect_video_codec() {
    local input_file="$1"
    local video_codec
    video_codec=$(ffprobe -v error -select_streams v:0 -show_entries stream=codec_name -of csv=p=0 "$input_file" 2>/dev/null || true)
    if [[ -z "$video_codec" ]]; then
        echo "none"
    else
        echo "$video_codec"
    fi
}

get_unique_filename() {
    local dir="$1"
    local name="$2"
    local ext="$3"
    local counter=1
    if [[ ! -e "$dir/$name.$ext" ]]; then
        echo "$name.$ext"
        return 0
    fi
    while [[ -e "$dir/$name ($counter).$ext" ]]; do
        ((counter++))
    done
    echo "$name ($counter).$ext"
}

# Puts a checked result in the place of the original and prints the name it got: NEW_BASENAME,
# or "name (1).ext" where another file has that name. No backup is needed: the original is
# overwritten by one rename, or removed only once the result lies beside it.
replace_original_with() {
    local original="$1"
    local tmp_output="$2"
    local new_basename="$3"

    local dir
    dir="$(dirname "$original")"

    # Same file, also as REC.WAV and REC.wav where the file system ignores case (exFAT).
    if [[ "$dir/$new_basename" -ef "$original" ]]; then
        mv -f "$tmp_output" "$original" || return 1
        basename "$original"
        return 0
    fi

    new_basename=$(get_unique_filename "$dir" "${new_basename%.*}" "${new_basename##*.}")
    mv "$tmp_output" "$dir/$new_basename" || return 1
    rm -f "$original"
    echo "$new_basename"
}
