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

count_audio_channels() {
    ffprobe -v error -select_streams a -show_entries stream=index,channels -of csv=p=0 "$1" 2>/dev/null \
        | sed 's/,*$//' | sort -u | awk -F, 'NF { sum += $2 } END { print sum + 0 }'
}

# has_all_channels ORIGINAL RESULT: also as long as the longest track of set_polywav_args.
has_all_channels() {
    local samples
    samples=$(ffprobe -v error -select_streams a:0 -show_entries stream=duration_ts -of csv=p=0 "$2" 2>/dev/null)

    [[ $(count_audio_channels "$1") -eq $(count_audio_channels "$2") && "$samples" -ge "$POLYWAV_SAMPLES" ]]
}

# discrete_channels COUNT: a filter that keeps the first COUNT channels and takes their names
# off, so that none is reordered or read as surround, e.g. 2 -> channelmap=0|1:2C
discrete_channels() {
    local map=0 channel
    for ((channel = 1; channel < $1; channel++)); do
        map+="|$channel"
    done
    echo "channelmap=$map:${1}C"
}

# At 48 kHz, gaps filled, so that every track starts and runs as in the original.
POLYWAV_SOUND="aresample=48000:async=1:first_pts=0"

# ffmpeg merges at most this many.
MAX_POLYWAV_CHANNELS=64

# longest_track FILE: samples of the longest track. Decodes the sound to count them: the
# duration ffprobe names can be missing or too short.
longest_track() {
    "$FFMPEG" -nostdin -hide_banner -nostats -i "$1" -map 0:a \
        -af "$POLYWAV_SOUND,astats=measure_perchannel=none:measure_overall=Number_of_samples" -f null - 2>&1 \
        | awk '/Number of samples:/ && $NF > longest { longest = $NF } END { print longest + 0 }'
}

# set_polywav_args FILE: fills POLYWAV_ARGS to write all tracks into one track, channel
# after channel, which is how a recorder and Resolve keep several tracks in a .wav. The
# merge stops with the shortest track, so all get silence up to the longest:
#   track 1 (mono)    ████░░ ─┐
#                             ├─ channels 1 | 2 | 3
#   track 2 (stereo)  ██████ ─┘
# POLYWAV_SAMPLES is the length the result must have.
set_polywav_args() {
    local filter="" labels="" count=0 total=0 channels
    POLYWAV_SAMPLES=$(longest_track "$1")

    while read -r channels; do
        filter+="[0:a:$count]$POLYWAV_SOUND,$(discrete_channels "$channels"),apad=whole_len=$POLYWAV_SAMPLES[t$count];"
        labels+="[t$count]"
        count=$((count + 1))
        total=$((total + channels))
    done < <(ffprobe -v error -select_streams a -show_entries stream=index,channels -of csv=p=0 "$1" 2>/dev/null \
        | sed 's/,*$//' | sort -t, -k1,1n -u | cut -d, -f2)

    filter+="${labels}amerge=inputs=$count,$(discrete_channels "$total")[poly]"

    # RF64 only above 4 GB, which many channels reach within hours.
    POLYWAV_ARGS=(-filter_complex "$filter" -map "[poly]" -rf64 auto)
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

# set_subtitle_args INPUT TARGET_EXT: fills SUBTITLE_ARGS with one codec per subtitle
# track of INPUT, as containers differ in what they hold. E.g. mp4 to mkv: -c:s:0 srt
# Picture subtitles (PGS) are copied; mp4 and mov refuse them and ffmpeg fails.
# Attachments cannot go into mp4 and mov either and are left out; see has_mkv_extras.
set_subtitle_args() {
    local input_file="$1"
    local target_ext="${2,,}"
    local codec target
    local index=0
    SUBTITLE_ARGS=()

    case "$target_ext" in
    mp4 | m4v | mov) SUBTITLE_ARGS+=(-map "-0:t?") ;;
    esac

    while read -r codec; do
        # ffprobe may leave empty fields, e.g. "subrip,"
        codec="${codec%%,*}"
        [[ -n "$codec" ]] || continue

        target="copy"
        case "$target_ext:$codec" in
        mkv:mov_text) target="srt" ;;
        mp4:subrip | mp4:srt | mp4:ass | mp4:ssa | mp4:webvtt | mp4:text) target="mov_text" ;;
        m4v:subrip | m4v:srt | m4v:ass | m4v:ssa | m4v:webvtt | m4v:text) target="mov_text" ;;
        mov:subrip | mov:srt | mov:ass | mov:ssa | mov:webvtt | mov:text) target="mov_text" ;;
        esac

        SUBTITLE_ARGS+=("-c:s:$index" "$target")
        index=$((index + 1))
    done < <(ffprobe -v error -select_streams s -show_entries stream=codec_name -of csv=p=0 "$input_file" 2>/dev/null)
}

# What only .mkv holds: attached files such as fonts, and the style of ass subtitles.
has_mkv_extras() {
    ffprobe -v error -show_entries stream=codec_type,codec_name -of default=nw=1:nk=1 "$1" 2>/dev/null \
        | grep -qxE 'attachment|ass|ssa'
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

# Rates to choose from where the file does not name a usable one.
USUAL_FRAME_RATES="24000/1001 24 25 30000/1001 30 48 50 60000/1001 60 100 120000/1001 120 240"

# The rate to convert a video at, as a fraction, e.g. 30000/1001. A constant rate stays. A
# variable one (phones) becomes its fastest rate, r_frame_rate, so that no picture is lost.
# That is no usual rate in some files (90000/1), and may count the half pictures of an
# interlaced one (50 for 25): there the times of the pictures decide.
video_frame_rate() {
    local input_file="$1"
    local probe real average field_order rate
    probe=$(ffprobe -v error -select_streams v:0 \
        -show_entries stream=r_frame_rate,avg_frame_rate,field_order -of default=nw=1 "$input_file" 2>/dev/null)
    real=$(sed -n '/^r_frame_rate=/{s///p;q}' <<<"$probe")
    average=$(sed -n '/^avg_frame_rate=/{s///p;q}' <<<"$probe")
    field_order=$(sed -n '/^field_order=/{s///p;q}' <<<"$probe")

    rate=$(awk -v real="$real" -v average="$average" -v field_order="$field_order" \
        -v usual="$USUAL_FRAME_RATES" '
    function value(rate,   part) {
        split(rate "/1", part, "/")
        return part[2] == 0 ? 0 : part[1] / part[2]
    }
    BEGIN {
        r = value(real)
        a = value(average)
        if (a == 0 || (r >= 0.99 * a && r <= 1.01 * a)) { print real; exit }

        interlaced = field_order ~ /^(tt|bb|tb|bt)$/
        count = split(usual, rates, " ")
        for (i = 1; i <= count; i++) {
            if (interlaced && r == 2 * value(rates[i])) { exit }
        }
        for (i = 1; i <= count; i++) {
            if (r == value(rates[i])) { print real; exit }
        }
    }')
    echo "${rate:-$(rate_from_times "$input_file" "$average")}"
}

# rate_from_times FILE AVERAGE: the usual rate nearest to the average, else the lowest one
# above it, that has a place for every picture. Reads the whole file, but decodes nothing.
rate_from_times() {
    ffprobe -v error -select_streams v:0 -show_entries packet=pts_time -of default=nw=1:nk=1 "$1" 2>/dev/null \
        | grep '^[-0-9]' | sort -n | awk -v average="$2" -v usual="$USUAL_FRAME_RATES" '
    function value(rate,   part) {
        split(rate "/1", part, "/")
        return part[1] / part[2]
    }
    function distance(rate) {
        return rate > a ? rate - a : a - rate
    }
    # ffmpeg shows each picture at least once, so a fast stretch falls behind; it drops one
    # that comes more than about one and a half places late.
    function keeps_all(rate,   n, place, next_place) {
        for (n = 1; n <= NR; n++) {
            place = (time[n] - time[1]) * rate
            if (place < next_place - 1.5) { return 0 }
            next_place = (place > next_place ? int(place + 0.5) : next_place) + 1
        }
        return 1
    }
    { time[NR] = $1 }
    END {
        a = value(average)
        count = split(usual, rates, " ")
        nearest = 1
        for (i = 2; i <= count; i++) {
            if (distance(value(rates[i])) < distance(value(rates[nearest]))) { nearest = i }
        }
        if (distance(value(rates[nearest])) <= 0.01 * a && keeps_all(value(rates[nearest]))) {
            print rates[nearest]
            exit
        }
        for (i = 1; i <= count; i++) {
            if (value(rates[i]) >= a && keeps_all(value(rates[i]))) { print rates[i]; exit }
        }
        print (a > value(rates[count]) ? average : rates[count])
    }'
}

is_rgb() {
    local pixels
    pixels=$(ffprobe -v error -select_streams v:0 -show_entries stream=pix_fmt -of csv=p=0 "$1" 2>/dev/null)
    [[ "$pixels" =~ rgb|bgr|gbr|pal8 ]]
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

# video_size FILE: the picture as ffmpeg writes it, e.g. 1920x1080; "x" if there is none.
video_size() {
    local width height rotation
    width=$(_video_field "$1" stream=width)
    height=$(_video_field "$1" stream=height)

    # Phones store portrait video lying down plus a rotation. ffmpeg turns the picture when
    # converting, so the sides swap.
    rotation=$(_video_field "$1" stream_side_data=rotation)
    case "${rotation#-}" in
    90 | 270) echo "${height}x${width}" ;;
    *) echo "${width}x${height}" ;;
    esac
}

_video_field() {
    ffprobe -v error -select_streams v:0 -show_entries "$2" -of default=nw=1:nk=1 "$1" 2>/dev/null | head -1
}

# copy_file_mode SOURCE TARGET: the result keeps the permissions of the original,
# not the 600 of mktemp. Ignores failure, e.g. on exFAT or NTFS.
copy_file_mode() {
    chmod --reference="$1" "$2" 2>/dev/null || true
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

    local dir original_basename
    dir="$(dirname "$original")"
    original_basename="$(basename "$original")"

    # Same file, also as REC.WAV and REC.wav where the file system ignores case (exFAT).
    # A link of another name to the original is not meant.
    if [[ "${new_basename,,}" == "${original_basename,,}" && "$dir/$new_basename" -ef "$original" ]]; then
        mv -f "$tmp_output" "$original" || return 1
        echo "$original_basename"
        return 0
    fi

    new_basename=$(get_unique_filename "$dir" "${new_basename%.*}" "${new_basename##*.}")
    mv "$tmp_output" "$dir/$new_basename" || return 1
    if ! rm -f "$original"; then
        rm -f "$dir/$new_basename"
        return 1
    fi
    echo "$new_basename"
}

# deliver_result new|replace|merge ORIGINAL RESULT NAME: checks the result, puts it beside the
# original (new) or in its place and prints the name it got; merge: the tracks have become
# channels. On failure the original is untouched.
deliver_result() {
    local mode="$1" original="$2" result="$3" name="$4"
    local dir has_all_sound=has_all_tracks
    dir="$(dirname "$original")"

    if [[ "$mode" == merge ]]; then
        has_all_sound=has_all_channels
    fi

    is_valid_file "$result" || return 1
    copy_file_mode "$original" "$result"

    if [[ "$mode" != new ]]; then
        "$has_all_sound" "$original" "$result" || return 1
        replace_original_with "$original" "$result" "$name"
        return
    fi

    name=$(get_unique_filename "$dir" "${name%.*}" "${name##*.}")
    mv "$result" "$dir/$name" || return 1
    echo "$name"
}
