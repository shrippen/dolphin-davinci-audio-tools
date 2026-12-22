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

# count_tracks FILE KIND: KIND as in ffmpeg, e.g. a for sound, V for video without covers. By
# index, because ffprobe names the streams of a .ts twice (program and file).
count_tracks() {
    ffprobe -v error -select_streams "$2" -show_entries stream=index -of csv=p=0 "$1" 2>/dev/null \
        | grep -o '[0-9]*' | sort -u | wc -l
}

count_audio_tracks() {
    count_tracks "$1" a
}

# set_audio_maps FILE: fills AUDIO_MAPS with a -map for every track ffmpeg can decode and
# counts the others in UNREADABLE_TRACKS, e.g. the spatial sound of an iPhone (apac).
# AUDIO_INDEXES holds the numbers of those that are mapped, e.g. 0 2.
set_audio_maps() {
    local count index
    count=$(count_audio_tracks "$1")
    AUDIO_MAPS=()
    AUDIO_INDEXES=()
    UNREADABLE_TRACKS=0

    for ((index = 0; index < count; index++)); do
        if "$FFMPEG" -nostdin -v quiet -i "$1" -map "0:a:$index" -t 0.1 -f null - >/dev/null 2>&1; then
            AUDIO_MAPS+=(-map "0:a:$index")
            AUDIO_INDEXES+=("$index")
        else
            UNREADABLE_TRACKS=$((UNREADABLE_TRACKS + 1))
        fi
    done
}

# set_cover_args FILE TARGET_EXT [FOLDER]: a cover counts as a video track in ffmpeg. Fills
# COVER_ARGS, to be used after the other -map, with what keeps each cover, and counts in
# LOST_COVERS those the target cannot hold (.wav, .mov). FOLDER is for .mkv: a cover is an
# attached file there, so it is written to FOLDER first; as a track it would be a second video.
set_cover_args() {
    local index codec is_cover attached
    COVER_ARGS=()
    LOST_COVERS=0
    attached=$(count_tracks "$1" t)

    while IFS=, read -r index codec is_cover _; do
        [[ "$is_cover" == 1 ]] || continue

        case "${2,,}:$codec" in
        flac:mjpeg | flac:png | m4a:mjpeg | m4a:png | mp4:mjpeg | mp4:png | m4v:mjpeg | m4v:png)
            COVER_ARGS+=(-map "0:$index")
            ;;
        mkv:mjpeg) _attach_cover "$1" "$index" "$3/$index.jpg" image/jpeg ;;
        mkv:png) _attach_cover "$1" "$index" "$3/$index.png" image/png ;;
        *) LOST_COVERS=$((LOST_COVERS + 1)) ;;
        esac
    done < <(ffprobe -v error -select_streams v -show_entries stream=index,codec_name:stream_disposition=attached_pic \
        -of csv=p=0 "$1" 2>/dev/null)
}

# _attach_cover FILE INDEX PICTURE MIMETYPE: for set_cover_args; "attached" is the number of
# attachments so far.
_attach_cover() {
    local name
    if ! "$FFMPEG" -nostdin -v error -y -i "$1" -map "0:$2" -c copy -frames:v 1 -update 1 -f image2 "$3" 2>/dev/null; then
        LOST_COVERS=$((LOST_COVERS + 1))
        return 0
    fi

    name=$(ffprobe -v error -select_streams "$2" -show_entries stream_tags=filename -of default=nw=1:nk=1 "$1" 2>/dev/null | head -1)
    COVER_ARGS+=(-attach "$3" "-metadata:s:t:$attached" "mimetype=$4"
        "-metadata:s:t:$attached" "filename=${name:-cover.${3##*.}}")
    attached=$((attached + 1))
}

# has_all_tracks ORIGINAL RESULT: ffmpeg can report success and still lose the sound, e.g.
# PCM in .ts.
has_all_tracks() {
    [[ $(count_audio_tracks "$1") -eq $(count_audio_tracks "$2") ]]
}

# sound_depth FILE: what its sound needs so that nothing is lost: 16, 24 or float (PCM
# and WavPack that can be louder than full scale). Lossy sound has no depth and gets 16.
sound_depth() {
    ffprobe -v error -select_streams a -show_entries stream=codec_name,sample_fmt,bits_per_sample,bits_per_raw_sample \
        -of csv=p=0 "$1" 2>/dev/null \
        | awk -F, '/^pcm_f/ || /^wavpack,flt/ { float = 1 }
            $3 + 0 > 16 || $4 + 0 > 16 { deep = 1 }
            END { print (float ? "float" : deep ? 24 : 16) }'
}

# track_title FILE TRACK: e.g. track_title a.mkv a:0 -> Mic; empty without one.
track_title() {
    ffprobe -v error -select_streams "$2" -show_entries stream_tags=title -of default=nw=1:nk=1 "$1" 2>/dev/null \
        | head -1
}

# set_title_args FILE: fills TITLE_ARGS for .mp4, .mov and .m4a, which keep the title of a track
# only as its handler_name. Needs set_audio_maps; the tracks must be mapped in this order: 0:V,
# AUDIO_MAPS, 0:s.
set_title_args() {
    local count index title
    TITLE_ARGS=()

    count=$(count_tracks "$1" V)
    for ((index = 0; index < count; index++)); do
        title=$(track_title "$1" "V:$index")
        [[ -z "$title" ]] || TITLE_ARGS+=("-metadata:s:v:$index" "handler_name=$title")
    done

    for index in "${!AUDIO_INDEXES[@]}"; do
        title=$(track_title "$1" "a:${AUDIO_INDEXES[$index]}")
        [[ -z "$title" ]] || TITLE_ARGS+=("-metadata:s:a:$index" "handler_name=$title")
    done

    count=$(count_tracks "$1" s)
    for ((index = 0; index < count; index++)); do
        title=$(track_title "$1" "s:$index")
        [[ -z "$title" ]] || TITLE_ARGS+=("-metadata:s:s:$index" "handler_name=$title")
    done
}

# set_comment_args FILE: fills COMMENT_ARGS for .wav and .flac, which know no titles of tracks:
# they are added to the comment, e.g. "Mic" or "Mic (channel 1), Room (channels 2-3)".
set_comment_args() {
    local count index=0 first=1 last channels title comment titles=""
    COMMENT_ARGS=()
    count=$(count_audio_tracks "$1")

    while read -r channels; do
        last=$((first + channels - 1))
        title=$(track_title "$1" "a:$index")
        if [[ -n "$title" && "$count" -gt 1 && "$channels" -gt 1 ]]; then
            title+=" (channels $first-$last)"
        elif [[ -n "$title" && "$count" -gt 1 ]]; then
            title+=" (channel $first)"
        fi
        titles+="${title:+${titles:+, }$title}"
        first=$((last + 1))
        index=$((index + 1))
    done < <(audio_channels "$1")
    [[ -n "$titles" ]] || return 0

    comment=$(ffprobe -v error -show_entries format_tags=comment -of default=nw=1:nk=1 "$1" 2>/dev/null)
    COMMENT_ARGS=(-metadata "comment=${comment:+$comment; }$titles")
}

# audio_channels FILE: how many channels each track has, one line per track.
audio_channels() {
    ffprobe -v error -select_streams a -show_entries stream=index,channels -of csv=p=0 "$1" 2>/dev/null \
        | sed 's/,*$//' | sort -t, -k1,1n -u | cut -d, -f2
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

# measure_tracks FILE: "COUNT SAMPLES", the number of tracks and the length of the longest.
# Decodes the sound to count them: the duration ffprobe names can be missing or too short. A
# track that changes its rate or channels in the middle is counted once for each part.
measure_tracks() {
    "$FFMPEG" -nostdin -hide_banner -nostats -i "$1" -map 0:a \
        -af "$POLYWAV_SOUND,astats=measure_perchannel=none:measure_overall=Number_of_samples" -f null - 2>&1 \
        | awk '/Number of samples:/ { count++; if ($NF > longest) { longest = $NF } }
            END { print count + 0, longest + 0 }'
}

# set_polywav_args FILE SAMPLE_FORMAT: fills POLYWAV_ARGS to write all tracks into one track, channel
# after channel, which is how a recorder and Resolve keep several tracks in a .wav. The
# merge stops with the shortest track, so all get silence up to the longest:
#   track 1 (mono)    ████░░ ─┐
#                             ├─ channels 1 | 2 | 3
#   track 2 (stereo)  ██████ ─┘
# SAMPLE_FORMAT, e.g. s16, is what all are merged in; else a track of 16 bit can pull one of 24
# down. POLYWAV_SAMPLES is the length the result must have. Fails where a track changes in the
# middle: ffmpeg then starts the merge anew and drops what it holds back.
set_polywav_args() {
    local filter="" labels="" count=0 total=0 channels parts
    IFS=' ' read -r parts POLYWAV_SAMPLES < <(measure_tracks "$1")
    if [[ "$parts" -gt $(count_audio_tracks "$1") ]]; then
        return 1
    fi

    while read -r channels; do
        filter+="[0:a:$count]$POLYWAV_SOUND,$(discrete_channels "$channels"),apad=whole_len=$POLYWAV_SAMPLES,aformat=sample_fmts=$2[t$count];"
        labels+="[t$count]"
        count=$((count + 1))
        total=$((total + channels))
    done < <(audio_channels "$1")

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

# A cover is no video, here and below: V instead of v.
has_video_streams() {
    local input_file="$1"
    local video_streams
    video_streams=$(ffprobe -v error -select_streams V -show_entries stream=codec_type -of csv=p=0 "$input_file" 2>/dev/null)
    [[ -n "$video_streams" ]]
}

is_audio_only() {
    has_audio_streams "$1" && ! has_video_streams "$1"
}

USUAL_FRAME_RATES="24000/1001 24 25 30000/1001 30 48 50 60000/1001 60 100 120000/1001 120 240"

# A variable video gets at least this rate.
VARIABLE_FRAME_RATE=30

# picture_times FILE: the time of each picture in seconds, in order. Reads the whole file, but
# decodes nothing. Where recordings were joined the time starts again; it goes on here. Nothing
# where many pictures have no time (.avi with B-frames, raw video).
# LC_ALL=C: on a German desktop mawk, the awk of Ubuntu, reads 0.5 as 0.
picture_times() {
    ffprobe -v error -select_streams V:0 -show_entries packet=pts_time -of default=nw=1:nk=1 "$1" 2>/dev/null \
        | LC_ALL=C awk '
        !/^[-0-9]/ { missing++; next }
        $1 + offset < last - 2 { offset = last - $1 + 0.04 }
        { times[++count] = $1 + offset }
        times[count] > last { last = times[count] }
        END {
            if (missing > 0.05 * NR) { exit }
            for (i = 1; i <= count; i++) { printf "%.6f\n", times[i] }
        }' \
        | LC_ALL=C sort -n
}

# For awk, on the times of the pictures in time[1..NR].
RATE_FUNCTIONS='
    function value(rate,   part) {
        split(rate "/1", part, "/")
        return part[2] == 0 ? 0 : part[1] / part[2]
    }
    function is_near(rate, other) {
        return rate >= 0.99 * other && rate <= 1.01 * other
    }
    # ffmpeg shows each picture at least once, so a fast stretch falls behind; it drops one
    # that comes more than about one and a half places late.
    function dropped(rate,   n, place, next_place, count) {
        for (n = 1; n <= NR; n++) {
            place = (time[n] - time[1]) * rate
            if (place < next_place - 1.5) { count++; continue }
            next_place = (place > next_place ? int(place + 0.5) : next_place) + 1
        }
        return count + 0
    }
    # The pictures follow each other at this rate, but for a pause or a stall of a few. A
    # longer stretch at another rate is none. Sets "pace", the exact rate between them. Files
    # that count in milliseconds are off by up to one.
    function is_constant(rate,   n, step, sum, on, off, run) {
        for (n = 2; n <= NR; n++) {
            step = time[n] - time[n - 1]
            if (step * rate > 0.9 - 0.0011 * rate && step * rate < 1.1 + 0.0011 * rate) {
                on++
                sum += step
                run = 0
                continue
            }
            off++
            if (++run > 5) { return 0 }
        }
        if (off > 0.05 * NR || dropped(rate) > 2 * off) { return 0 }
        pace = on / sum
        return 1
    }
    # Every picture is less than one place away from where a constant rate has it.
    function is_steady(rate,   n, off) {
        for (n = 1; n <= NR; n++) {
            off = (time[n] - time[1]) * rate - (n - 1)
            if (off <= -1 || off >= 1) { return 0 }
        }
        return 1
    }
'

# The rate to convert a video at, as a fraction, e.g. 30000/1001. The times of the pictures
# decide; what the file names can be the rate of its start, an average or nonsense (90000/1).
#   constant   its own rate
#   variable   (phones) 30, or the lowest usual rate above that drops about 1 % of the
#              pictures at most. Where a few come at once, no rate has room for them.
video_frame_rate() {
    local input_file="$1"
    local probe real average
    probe=$(ffprobe -v error -select_streams V:0 \
        -show_entries stream=r_frame_rate,avg_frame_rate -of default=nw=1 "$input_file" 2>/dev/null)
    real=$(sed -n '/^r_frame_rate=/{s///p;q}' <<<"$probe")
    average=$(sed -n '/^avg_frame_rate=/{s///p;q}' <<<"$probe")

    picture_times "$input_file" | LC_ALL=C awk -v real="$real" -v average="$average" \
        -v usual="$USUAL_FRAME_RATES" -v least="$VARIABLE_FRAME_RATE" "$RATE_FUNCTIONS"'
    { time[NR] = $1 }
    END {
        r = value(real)
        a = (NR > 1 && time[NR] > time[1] ? (NR - 1) / (time[NR] - time[1]) : value(average))
        # Without times. The average of raw video is always 25; r_frame_rate loses no picture,
        # though it is twice the rate in raw H.264.
        if (NR < 2) { print (r > 0 ? real : average); exit }

        # .mkv can name a rate next to the usual one, e.g. 19001/317 for 59.94.
        count = split(usual, rates, " ")
        if (r > 0 && is_constant(r)) {
            for (i = 1; i <= count; i++) {
                if (r == value(rates[i])) { print real; exit }
                gap = pace - value(rates[i])
                gap = (gap < 0 ? -gap : gap) / pace
                if (gap < 0.002 && (!best || gap < best_gap)) { best = rates[i]; best_gap = gap }
            }
            print (best ? best : real)
            exit
        }

        for (i = 1; i <= count; i++) {
            if (is_near(value(rates[i]), a) && is_steady(value(rates[i]))) { steady = rates[i] }
        }
        if (steady) { print steady; exit }

        unavoidable = dropped(value(rates[count]))
        for (i = 1; i <= count; i++) {
            if (value(rates[i]) >= least && dropped(value(rates[i])) <= unavoidable + NR / 100) {
                print rates[i]
                exit
            }
        }
    }'
}

is_rgb() {
    local pixels
    pixels=$(ffprobe -v error -select_streams V:0 -show_entries stream=pix_fmt -of csv=p=0 "$1" 2>/dev/null)
    [[ "$pixels" =~ rgb|bgr|gbr|pal8 ]]
}

detect_video_codec() {
    local input_file="$1"
    local video_codec
    video_codec=$(ffprobe -v error -select_streams V:0 -show_entries stream=codec_name -of csv=p=0 "$input_file" 2>/dev/null || true)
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
    ffprobe -v error -select_streams V:0 -show_entries "$2" -of default=nw=1:nk=1 "$1" 2>/dev/null | head -1
}

# copy_file_mode SOURCE TARGET: the result keeps the permissions of the original, those of
# single users (ACL) included, not the 600 of mktemp. Ignores failure, e.g. on exFAT or NTFS.
copy_file_mode() {
    cp --attributes-only --preserve=mode "$1" "$2" 2>/dev/null || true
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
