#!/bin/bash
# Linux version of dl.ps1. Keep the two in step when changing options.
# Downloads into the folder that contains this repo. Run "dl --help" for usage.

version='1.6.0'
# readlink: "dl" is normally a symlink to this file (see add-path.sh).
repo=$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")
root=$(dirname "$repo")
compose=(docker compose -f "$repo/docker-compose.yml")

show_help() {
    cat <<HELP
dl $version - yt-dlp in Docker, saving into $root

Usage:
  dl <url> [options] [extra yt-dlp args]
  dl list         Show ongoing downloads (foreground and background)

Options:
  -a              Audio only (mp3)
  -m, --music     Best audio + embedded metadata & thumbnail
  -b, --background  Run in the background; log goes to $repo/logs/<date>_<time>.log
  --update        Rebuild the Docker image with the latest yt-dlp
  -h, --help      Show this help
  --version       Show dl and yt-dlp versions

Output:
  Single video   <yyyy-MM-dd>/Title [id].ext
  Playlist       <Playlist title>/N - Title [id].ext

Video quality: best available up to 1080p.

Any other arguments are passed straight to yt-dlp (later -o overrides the default).
HELP
}

# Sets run_opts so downloads belong to you, not root. Rootless Docker already maps the
# container's root to you, and there --user would only take away write access.
set_run_opts() {
    run_opts=(--rm)
    if [[ $(docker info --format '{{.SecurityOptions}}' 2>/dev/null) != *rootless* ]]; then
        run_opts+=(--user "$(id -u):$(id -g)" -e HOME=/tmp)
    fi
}

# Percentage of a download that is on disk: <bytes> <total> <unit>
percent_done() {
    LC_ALL=C awk -v b="$1" -v s="$2" -v u="$3" 'BEGIN {
        m["B"] = 1; m["KiB"] = 1024; m["MiB"] = 1024^2; m["GiB"] = 1024^3; m["TiB"] = 1024^4
        if (!(u in m) || s <= 0) exit 1
        p = 100 * b / (s * m[u]); printf "%.1f", (p > 100 ? 100 : p)
    }'
}

# Lists running download containers. Titles and stages come from "docker logs". Docker holds
# back progress updates (they have no newline) until it has 16 KB of them, so fresh numbers
# come from the background log file or the .part file's size.
show_downloads() {
    local rows
    if ! rows=$(docker ps --filter label=com.docker.compose.project=yt-dl \
        --filter label=com.docker.compose.service=yt-dlp --format '{{.ID}}|{{.RunningFor}}|{{.Names}}'); then
        echo "dl: could not reach Docker. Is it running, and may your user access it?" >&2
        return 1
    fi
    if [[ -z $rows ]]; then echo "No ongoing downloads."; return 0; fi
    echo "$(wc -l <<<"$rows") ongoing download(s):"

    # Complete progress lines only; Docker can cut the newest one short.
    local progress_re='^\[download\] +([0-9.]+)% of +~? *([0-9.]+)([KMGT]?i?B)(.*(ETA +[^ ]+| in [^ ]+).*)$'
    local dest_re='^\[download\] Destination: (.+)$'
    local item_re='^\[download\] Downloading item ([0-9]+) of ([0-9]+)'
    local formats_re='^\[info\] .*Downloading [0-9]+ format\(s\): (.+)$'
    local url_re='^\[[^]]+\] Extracting URL: (.+)$'
    local finish_re='^\[(Merger|ExtractAudio|Metadata|EmbedThumbnail|Fixup[A-Za-z0-9]*|VideoConvertor|VideoRemuxer)\]'
    local n=0 id started container line

    while IFS='|' read -r id started container; do
        local title='' dest='' url='' item='' progress='' part='' status='Starting' name i
        local formats=()

        # "|| -n": the newest progress update has no newline after it yet.
        while IFS= read -r line || [[ -n $line ]]; do
            line=${line%"${line##*[![:space:]]}"}
            if [[ $line =~ $progress_re ]]; then
                progress=$line; status=''
            elif [[ $line =~ $dest_re ]]; then
                dest=${BASH_REMATCH[1]}; name=${dest##*/}; part=''; title=${name%.*}
                if [[ $name =~ \.f([A-Za-z0-9_-]+)\.[A-Za-z0-9_]+$ ]]; then
                    title=${title%.f*}
                    for i in "${!formats[@]}"; do
                        if [[ ${formats[i]} == "${BASH_REMATCH[1]}" ]] && ((${#formats[@]} > 1)); then
                            part="part $((i + 1))/${#formats[@]}"
                        fi
                    done
                fi
                progress=''; status='Starting'
            elif [[ $line =~ $item_re ]]; then
                item="item ${BASH_REMATCH[1]}/${BASH_REMATCH[2]}"
                title=''; part=''; progress=''; status='Starting'
            elif [[ $line =~ $formats_re ]]; then
                IFS='+, ' read -ra formats <<<"${BASH_REMATCH[1]}"
            elif [[ $line =~ $url_re ]]; then
                [[ -n $url ]] || url=${BASH_REMATCH[1]}
            elif [[ $line == '[dl] Refused with 403'* ]]; then
                status='Refused by the site, retrying'
            elif [[ $line =~ $finish_re ]]; then
                status="Finishing up (${BASH_REMATCH[1]})"
            fi
        done < <(docker logs "$id" 2>&1 | tr '\r' '\n' | sed 's/\x1b\[[0-9;]*[A-Za-z]//g')

        # The background log's name for this container is in its .err file.
        local approx='~' err_log last part_size=''
        err_log=$(grep -lF -- "$container" "$repo"/logs/*.log.err 2>/dev/null | head -n 1)
        if [[ -n $err_log ]]; then
            last=$(tail -c 2000 "${err_log%.err}" | tr '\r' '\n' | grep -E "$progress_re" | tail -n 1)
            if [[ -n $last && ( -n $progress || $status == Starting ) ]]; then
                progress=$last; status=''; approx=''
            fi
        fi
        if [[ -n $approx && -n $dest && -f $root/$dest.part ]]; then
            part_size=$(wc -c <"$root/$dest.part")
        fi

        [[ -n $title ]] || title=${url:-"(container $id)"}
        local info percent size unit rest
        if [[ $status == Starting && -n $part_size ]]; then
            info=$(LC_ALL=C awk -v b="$part_size" 'BEGIN { printf "%.1fMiB downloaded so far", b / 1048576 }')
        elif [[ -n $status ]]; then
            info=$status
        else
            [[ $progress =~ $progress_re ]]
            percent=${BASH_REMATCH[1]}; size=${BASH_REMATCH[2]}; unit=${BASH_REMATCH[3]}; rest=${BASH_REMATCH[4]}
            if [[ -n $part_size ]]; then
                percent=$(percent_done "$part_size" "$size" "$unit") || percent=${BASH_REMATCH[1]}
            fi
            info="$percent% of $size$unit"
            [[ $rest =~ \ at\ +([0-9.]+[^ ]+/s) ]] && info+=" | $approx${BASH_REMATCH[1]}"
            [[ $rest =~ ETA\ +([0-9:]+) ]] && info+=" | ETA $approx${BASH_REMATCH[1]}"
        fi
        [[ -n $part ]] && info+=" | $part"
        [[ -n $item ]] && info+=" | $item"

        n=$((n + 1))
        printf '\n%s. %s\n   %s | started %s\n' "$n" "$title" "$info" "$started"
    done < <(tac <<<"$rows")   # docker lists newest first; show oldest first
    return 0
}

audio='' music='' background='' update='' rest=()
for arg in "$@"; do
    case $arg in
        -a) audio=1 ;;
        -m | --music) music=1 ;;
        -b | --background) background=1 ;;
        --update | -Update) update=1 ;;
        -h | --help) show_help; exit 0 ;;
        --version)
            set_run_opts
            echo "dl $version"
            printf 'yt-dlp '
            "${compose[@]}" run "${run_opts[@]}" yt-dlp --version
            exit ;;
        *) rest+=("$arg") ;;
    esac
done

if [[ ${#rest[@]} -eq 1 && ${rest[0]} == list ]]; then show_downloads; exit; fi
if [[ -n $update ]]; then "${compose[@]}" build --no-cache; exit; fi
if [[ ${#rest[@]} -eq 0 ]]; then show_help; exit 1; fi

# Single videos go into <yyyy-MM-dd>/, playlists and channels into <playlist title>/
# (yt-dlp falls back to the date when the URL has no playlist_title).
stamp=$(date +%F)
yt_args=(-o "%(playlist_title|$stamp)s/%(playlist_index&{} - |)s%(title)s [%(id)s].%(ext)s")
if [[ -n $music ]]; then
    yt_args+=(-f bestaudio -x --audio-format best --embed-metadata --embed-thumbnail)
elif [[ -n $audio ]]; then
    yt_args+=(-x --audio-format mp3)
else
    yt_args+=(-S res:1080)   # best quality up to 1080p; also right for vertical videos
fi
yt_args+=("${rest[@]}")
set_run_opts

if [[ -n $background ]]; then
    mkdir -p "$repo/logs" || exit 1
    log="$repo/logs/$(date +%F_%H-%M-%S).log"
    # -T: no TTY. nohup keeps the download going after the terminal closes.
    nohup "${compose[@]}" run "${run_opts[@]}" -T yt-dlp "${yt_args[@]}" >"$log" 2>"$log.err" </dev/null &
    echo "Started in background (PID $!). Log: $log"
    echo "Watch it:  tail -f '$log'"
    exit 0
fi

"${compose[@]}" run "${run_opts[@]}" yt-dlp "${yt_args[@]}"
code=$?
if ((code != 0)); then echo "dl: download failed (exit code $code)" >&2; fi
exit "$code"
