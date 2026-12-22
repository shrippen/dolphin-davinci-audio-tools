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
