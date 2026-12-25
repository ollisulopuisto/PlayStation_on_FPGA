#!/usr/bin/env bash
# Lint that finds defects: Python (ruff.toml), shell scripts, workflows, JSON and
# Verilog that the simulators read but Quartus does not.
# Needs ruff, shellcheck and actionlint (Homebrew has all three; CI installs the
# versions in .github/scripts/install_lint_tools.sh). A missing tool is an error.
set -u
cd "$(dirname "$0")/.." || exit 2
status=0
check() {
    echo "== $1"
    "$@" || { status=1; echo "FAILED: $1"; }
}
# shellcheck disable=SC2329  # called through check
json_files() {
    local file bad=0
    while IFS= read -r file; do
        python3 -m json.tool "$file" /dev/null || { echo "  in $file"; bad=1; }
    done < <(git ls-files '*.json')
    return "$bad"
}
# Quartus stops at a minus sign directly in front of a size cast: write -(45'(x)).
# shellcheck disable=SC2329  # called through check
quartus_syntax() {
    ! git grep -nE "(^|[?:(=,])[[:space:]]*-[[:space:]]*[A-Za-z0-9_]+'\(" -- 'Pocket/*.sv' 'Pocket/*.v'
}
scripts=()
while IFS= read -r file; do scripts+=("$file"); done < <(git ls-files '*.sh')

check ruff check .
check shellcheck "${scripts[@]}"
check actionlint
check json_files
check quartus_syntax
exit "$status"
