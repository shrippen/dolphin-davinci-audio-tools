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

# Rates to choose from for a video with variable rate.
USUAL_FRAME_RATES="24000/1001 24 25 30000/1001 30 48 50 60000/1001 60 100 120000/1001 120 240"

# picture_times FILE: the time of each picture in seconds, in order. Reads the whole file, but
# decodes nothing. Where recordings were joined the time starts again; it goes on here.
picture_times() {
    ffprobe -v error -select_streams v:0 -show_entries packet=pts_time -of default=nw=1:nk=1 "$1" 2>/dev/null \
        | awk '
        !/^[-0-9]/ { next }
        $1 + offset < last - 2 { offset = last - $1 + 0.1 }
        { time = $1 + offset; printf "%.6f\n", time }
        time > last { last = time }' \
        | sort -n
}

# The rate to convert a video at, as a fraction, e.g. 30000/1001. A constant rate stays. A
# variable one (phones) becomes the lowest usual rate that has a place for every picture. The
# times of the pictures decide: what the file names can be the rate of its start, an average
# or no rate at all (90000/1).
video_frame_rate() {
    local input_file="$1"
    local probe real average
    probe=$(ffprobe -v error -select_streams v:0 \
        -show_entries stream=r_frame_rate,avg_frame_rate -of default=nw=1 "$input_file" 2>/dev/null)
    real=$(sed -n '/^r_frame_rate=/{s///p;q}' <<<"$probe")
    average=$(sed -n '/^avg_frame_rate=/{s///p;q}' <<<"$probe")

    picture_times "$input_file" | awk -v real="$real" -v average="$average" -v usual="$USUAL_FRAME_RATES" '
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
    { time[NR] = $1 }
    END {
        r = value(real)
        a = value(average)
        if (a == 0 && NR > 1) { a = (NR - 1) / (time[NR] - time[1]) }

        # Constant. One picture in a thousand may be a hiccup of the recorder.
        if (a == 0 || (is_near(r, a) && dropped(r) <= NR / 1000)) { print real; exit }

        count = split(usual, rates, " ")
        for (i = 1; i <= count && !best; i++) {
            if (value(rates[i]) >= 0.99 * a && dropped(value(rates[i])) == 0) { best = rates[i] }
        }
        if (!best) { best = (a > value(rates[count]) ? average : rates[count]) }

        # 29.97 and 30 both fit a short video: the one the file names.
        for (i = 1; i <= count; i++) {
            if (is_near(value(rates[i]), value(best)) && r == value(rates[i])) { best = rates[i] }
        }
        print best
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
