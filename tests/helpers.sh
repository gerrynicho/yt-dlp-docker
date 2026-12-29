# Shared by the bash tests. Each test runs in its own temp folder, with fake commands first in PATH.
repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
passed=0 failed=0

setup() {
    tmp=$(mktemp -d)
    mkdir -p "$tmp/fake" "$tmp/my videos/repo" "$tmp/home"
    export tmp
}
teardown() { rm -rf "$tmp"; }

# fake <command>: creates a fake command from the script on stdin
fake() { { echo '#!/bin/bash'; cat; } >"$tmp/fake/$1"; chmod +x "$tmp/fake/$1"; }

report() {   # <ok: 0|1> <name> <details>
    if [[ $1 == 0 ]]; then passed=$((passed + 1)); echo "ok    $2"
    else failed=$((failed + 1)); echo "FAIL  $2"; printf '%s\n' "$3" | sed 's/^/        /'; fi
}
equals() { [[ $2 == "$3" ]]; report $? "$1" "expected: $2"$'\n'"got:      $3"; }
contains() { [[ $3 == *"$2"* ]]; report $? "$1" "expected to contain: $2"$'\n'"got: $3"; }
lacks() { [[ $3 != *"$2"* ]]; report $? "$1" "expected not to contain: $2"$'\n'"got: $3"; }

finish() { echo; echo "$passed passed, $failed failed"; ((failed == 0)); exit; }
