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

USUAL_FRAME_RATES="24000/1001 24 25 30000/1001 30 48 50 60000/1001 60 100 120000/1001 120 240"

# A variable video gets at least this rate.
VARIABLE_FRAME_RATE=30

# picture_times FILE: the time of each picture in seconds, in order. Reads the whole file, but
# decodes nothing. Where recordings were joined the time starts again; it goes on here. Nothing
# where many pictures have no time (.avi with B-frames, raw video).
# LC_ALL=C: on a German desktop mawk, the awk of Ubuntu, reads 0.5 as 0.
picture_times() {
    ffprobe -v error -select_streams v:0 -show_entries packet=pts_time -of default=nw=1:nk=1 "$1" 2>/dev/null \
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
    probe=$(ffprobe -v error -select_streams v:0 \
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
    if [[ ! -f "$dir/$name.$ext" ]]; then
        echo "$name.$ext"
        return 0
    fi
    while [[ -f "$dir/$name ($counter).$ext" ]]; do
        ((counter++))
    done
    echo "$name ($counter).$ext"
}

replace_original_with() {
    local original="$1"
    local tmp_output="$2"
    local new_basename="$3"

    local dir new_path
    dir="$(dirname "$original")"
    new_path="$dir/$new_basename"

    mv "$original" "${original}.bak"
    mv "$tmp_output" "$new_path"
    rm -f "${original}.bak"
}
