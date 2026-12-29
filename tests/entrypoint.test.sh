#!/bin/bash
# Tests entrypoint.sh with a fake yt-dlp and pip. Needs no Docker or network.
source "$(dirname "$0")/helpers.sh"

prepare() {   # <pip: newer|same|fail> <yt-dlp exit codes, one per attempt> [error text]
    setup
    echo 2026.01.01 >"$tmp/version"
    echo "$2" | tr ' ' '\n' >"$tmp/codes"
    export pip_mode=$1 error_text=${3-}
    fake pip <<'FAKE'
echo "$*" >>"$tmp/pip-calls"
case $pip_mode in newer) echo 2026.02.02 >"$tmp/version" ;; fail) exit 1 ;; esac
FAKE
    fake yt-dlp <<'FAKE'
if [[ $* == --version ]]; then cat "$tmp/version"; exit; fi
printf '<%s>' "$@" >>"$tmp/calls"; echo >>"$tmp/calls"
code=$(sed -n "$(wc -l <"$tmp/calls")p" "$tmp/codes")
[[ $code == 0 ]] || echo "$error_text" >&2
exit "$code"
FAKE
}
run() { out=$(PATH="$tmp/fake:$PATH" DL_RETRY_DELAY=0 bash "$repo/entrypoint.sh" "$@" 2>&1); code=$?; }
attempts() { wc -l <"$tmp/calls" | tr -d ' '; }

prepare newer 0; run url
contains "update: uses and reports a newer version" "Using newer yt-dlp 2026.02.02 (image has 2026.01.01)" "$out"
contains "update: installs yt-dlp with its default extras" "yt-dlp[default]" "$(cat "$tmp/pip-calls")"
contains "update: installs into a user folder, so root is not needed" "--user" "$(cat "$tmp/pip-calls")"
teardown

prepare same 0; run url
equals "update: silent when already up to date" "" "$out"
teardown

prepare fail 0; run url
contains "update: says so when the check fails" "Could not check for a newer yt-dlp, using 2026.01.01" "$out"
equals "update: still downloads when the check fails" "0 1" "$code $(attempts)"
teardown

prepare newer 0; DL_UPDATE_CHECK=0 run url
[[ ! -e $tmp/pip-calls ]]; report $? "update: DL_UPDATE_CHECK=0 skips it" "pip was called"
teardown

prepare same 0; run "my url" -o "%(title)s [x].%(ext)s"
equals "arguments reach yt-dlp unchanged" "<my url><-o><%(title)s [x].%(ext)s>" "$(cat "$tmp/calls")"
teardown

prepare same "1 0" "ERROR: HTTP Error 403: Forbidden"; run url
equals "403: retries, then succeeds" "0 2" "$code $(attempts)"
contains "403: announces the retry" "[dl] Refused with 403. Retrying" "$out"
teardown

prepare same "1 1 1 1" "ERROR: HTTP Error 403: Forbidden"; run url
equals "403: gives up after 3 attempts" "1 3" "$code $(attempts)"
teardown

prepare same "1 0" "ERROR: This video is unavailable"; run url
equals "other errors are not retried" "1 1" "$code $(attempts)"
teardown

prepare same "130 0" "HTTP Error 403"; run url
equals "Ctrl+C is not retried" "130 1" "$code $(attempts)"
teardown

finish
