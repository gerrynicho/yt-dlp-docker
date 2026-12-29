#!/bin/bash
# Updates yt-dlp if there is a newer version, then runs it.
# The update lives only in this container; rebuild the image to keep it. It goes into a user
# folder because the container may not run as root. If it fails, the image's version is used.
if [[ ${DL_UPDATE_CHECK:-1} != 0 ]]; then
    export PYTHONUSERBASE=/tmp/yt-dlp-update
    old=$(yt-dlp --version)
    trap 'exit 130' INT
    if timeout --foreground 60 pip install --user -U -q --no-cache-dir --retries 0 --timeout 5 \
        --disable-pip-version-check --no-warn-script-location --root-user-action=ignore \
        "yt-dlp[default]" >/dev/null 2>&1; then
        new=$(yt-dlp --version)
        if [[ $new != "$old" ]]; then
            echo "[dl] Using newer yt-dlp $new (image has $old). Update the image to skip this step." >&2
        fi
    else
        echo "[dl] Could not check for a newer yt-dlp, using $old." >&2
    fi
    trap - INT
fi

# Runs yt-dlp, retrying when YouTube refuses the download with "HTTP Error 403".
# Other failures and Ctrl+C are not retried. Partial files are resumed.
max=${DL_ATTEMPTS:-3}
delay=${DL_RETRY_DELAY:-15}
err=$(mktemp)

for ((i = 1; ; i++)); do
    yt-dlp "$@" 2> >(tee "$err" >&2)
    code=$?
    wait $!   # let tee finish writing before reading the log
    if ((code == 0 || code >= 128 || i >= max)) || ! grep -q 'HTTP Error 403' "$err"; then
        exit "$code"
    fi
    echo "[dl] Refused with 403. Retrying in ${delay}s (attempt $((i + 1)) of $max)..." >&2
    sleep "$delay" || exit 130
done
