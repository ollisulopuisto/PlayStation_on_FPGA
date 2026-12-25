#!/usr/bin/env bash
# Installs the linters of tools/lint.sh for a Linux x86-64 runner: release
# archives pinned by SHA-256. To update one, change its version and its hash.
set -euo pipefail
BIN="$RUNNER_TEMP/lint-tools"
mkdir -p "$BIN"
cd "$BIN"
install_tool() { # url sha256 path-in-archive
    local archive="${1##*/}"
    curl -sSfL --retry 5 --proto '=https' -o "$archive" "$1"
    echo "$2  $archive" | sha256sum -c -
    tar -xf "$archive" --strip-components="$(tr -cd / <<< "$3" | wc -c)" "$3"
    rm "$archive"
}
GH=https://github.com
install_tool "$GH/astral-sh/ruff/releases/download/0.17.8/ruff-x86_64-unknown-linux-gnu.tar.gz" \
    eb8f0373b712c82e328f85665d1db98ca3442c7e3a7bf6ba64bc9cbaaf94d5d5 ruff-x86_64-unknown-linux-gnu/ruff
install_tool "$GH/koalaman/shellcheck/releases/download/v0.12.0/shellcheck-v0.12.0.linux.x86_64.tar.xz" \
    28827970d4166f58329182a0593f506ea54b40e34f18414ff43392baff9dc754 shellcheck-v0.12.0/shellcheck
install_tool "$GH/rhysd/actionlint/releases/download/v1.7.12/actionlint_1.7.12_linux_amd64.tar.gz" \
    8aca8db96f1b94770f1b0d72b6dddcb1ebb8123cb3712530b08cc387b349a3d8 actionlint
echo "$BIN" >> "$GITHUB_PATH"
