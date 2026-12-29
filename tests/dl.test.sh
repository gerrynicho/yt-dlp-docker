#!/bin/bash
# Tests dl.sh and add-path.sh with a fake docker. Needs no Docker or network. Linux only.
source "$(dirname "$0")/helpers.sh"

prepare() {
    setup
    export security='[name=seccomp]' run_code=0 ps_code=0
    : >"$tmp/ps"
    cp "$repo/dl.sh" "$repo/add-path.sh" "$repo/docker-compose.yml" "$tmp/my videos/repo/"
    dl="$tmp/my videos/repo/dl.sh"
    fake docker <<'FAKE'
case $1 in
    info) echo "$security" ;;
    ps) cat "$tmp/ps"; exit "$ps_code" ;;
    logs) cat "$tmp/log-$2" ;;
    compose) printf '<%s>' "$@" >"$tmp/part"; mv "$tmp/part" "$tmp/call"; exit "$run_code" ;;
esac
FAKE
}
run() { rm -f "$tmp/call"; out=$(PATH="$tmp/fake:$PATH" bash "$dl" "$@" 2>&1); code=$?; call=$(cat "$tmp/call" 2>/dev/null); }

prepare
run; equals "no arguments: exit code 1" 1 "$code"; contains "no arguments: shows help" "Usage:" "$out"
run --help; equals "--help: exit code 0" 0 "$code"
contains "--help: names the download folder" "saving into $tmp/my videos" "$out"

run url
contains "video: up to 1080p" "<-S><res:1080>" "$call"
contains "video: dated folder, or playlist name" "<-o><%(playlist_title|$(date +%F))s/" "$call"
contains "video: files belong to the user" "<--user><$(id -u):$(id -g)><-e><HOME=/tmp>" "$call"
contains "video: compose file found in a path with spaces" "<-f><$tmp/my videos/repo/docker-compose.yml>" "$call"
run url -a; contains "-a: mp3" "<-x><--audio-format><mp3>" "$call"; lacks "-a: no video quality" "res:1080" "$call"
run -m url; contains "-m: best audio with metadata" "<bestaudio><-x><--audio-format><best><--embed-metadata><--embed-thumbnail>" "$call"
short=$call; run --music url; equals "--music: same as -m" "$short" "$call"
run url -o "a b.%(ext)s"; contains "other options are passed on, last" "<url><-o><a b.%(ext)s>" "${call: -26}"
run --update; contains "--update: rebuilds the image" "<build><--no-cache>" "$call"

security='[name=rootless]' run url; lacks "rootless Docker: no --user" "<--user>" "$call"
run_code=7 run url; equals "failure: passes on the exit code" 7 "$code"; contains "failure: says so" "download failed (exit code 7)" "$out"

run url -b
for _ in {1..50}; do [[ -e $tmp/call ]] && break; sleep 0.1; done
contains "-b: runs without a terminal" "<-T><yt-dlp>" "$(cat "$tmp/call")"
contains "-b: names the log" "Log: $tmp/my videos/repo/logs/" "$out"
teardown

prepare
run list; equals "list: nothing running" "No ongoing downloads." "$out"
ps_code=1 run list; equals "list: exit code 1 without Docker" 1 "$code"; contains "list: explains missing Docker" "could not reach Docker" "$out"

cat >"$tmp/ps" <<'ROWS'
ccc|1 second ago|run-c
bbb|1 minute ago|run-b
aaa|2 minutes ago|run-a
ROWS
printf '%s\n' '[youtube] Extracting URL: https://x/1' '[info] 1: Downloading 1 format(s): 399+251' \
    '[download] Destination: d/First [1].f399.mp4' '[download] 100% of 5.00MiB in 00:00:01 at 5.00MiB/s' \
    '[download] Destination: d/First [1].f251.webm' >"$tmp/log-aaa"
printf '\r\033[K[download]  12.5%% of   10.00MiB at    1.00MiB/s ETA 00:09\r[download]  50.0%% of   10.00MiB at    2.00MiB/s ETA 00:03' >>"$tmp/log-aaa"
printf '%s\n' '[download] Downloading item 2 of 9' '[download] Destination: d/Second [2].webm' >"$tmp/log-bbb"
printf '%s\n' '[youtube] Extracting URL: https://x/3' >"$tmp/log-ccc"
run list
contains "list: counts downloads" "3 ongoing download(s):" "$out"
contains "list: oldest first, with title, progress, speed and part" \
    "1. First [1]"$'\n'"   50.0% of 10.00MiB | ~2.00MiB/s | ETA ~00:03 | part 2/2 | started 2 minutes ago" "$out"
contains "list: playlist item" "2. Second [2]"$'\n'"   Starting | item 2/9 |" "$out"
contains "list: shows the URL until the title is known" "3. https://x/3"$'\n'"   Starting |" "$out"

mkdir -p "$tmp/my videos/d" "$tmp/my videos/repo/logs"
head -c 2621440 /dev/zero >"$tmp/my videos/d/First [1].f251.webm.part"
run list; contains "list: percentage from the .part file" "25.0% of 10.00MiB" "$out"
echo ' Container run-a Created' >"$tmp/my videos/repo/logs/x.log.err"
printf '[download]  75.0%% of   10.00MiB at    3.00MiB/s ETA 00:01\r' >"$tmp/my videos/repo/logs/x.log"
run list; contains "list: exact progress from the background log" "75.0% of 10.00MiB | 3.00MiB/s | ETA 00:01" "$out"

echo '[dl] Refused with 403. Retrying in 15s' >>"$tmp/log-bbb"
echo '[Merger] Merging formats into "x"' >>"$tmp/log-ccc"
run list
contains "list: waiting for a retry" "Refused by the site, retrying" "$out"
contains "list: finishing up" "Finishing up (Merger)" "$out"
teardown

prepare
out=$(HOME="$tmp/home" bash "$tmp/my videos/repo/add-path.sh" 2>&1)
equals "add-path: links dl to the repo" "$dl" "$(readlink -f "$tmp/home/.local/bin/dl")"
contains "add-path: says how to extend PATH" 'export PATH="$HOME/.local/bin:$PATH"' "$out"
contains "add-path: dl finds the repo through the link" "saving into $tmp/my videos" "$("$tmp/home/.local/bin/dl" --help)"
rm "$tmp/home/.local/bin/dl"; echo mine >"$tmp/home/.local/bin/dl"
HOME="$tmp/home" bash "$tmp/my videos/repo/add-path.sh" >/dev/null 2>&1
equals "add-path: never overwrites someone else's dl" "1 mine" "$? $(cat "$tmp/home/.local/bin/dl")"
teardown

finish
