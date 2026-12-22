#!/usr/bin/env bash
# Copies this project's files (tracked, and untracked ones Git does not ignore) into a checkout of
# the public repository, replacing what is there, and shows what changed. It commits and pushes
# nothing.
#   bash tools/publish.sh /path/to/gc-recomp-nx
set -euo pipefail
cd "$(dirname "$0")/.."
dest=${1:?usage: bash tools/publish.sh /path/to/gc-recomp-nx}
[[ -d "$dest/.git" ]] || { echo "$dest is not a Git checkout" >&2; exit 1; }
list=$(mktemp)
trap 'rm -f "$list"' EXIT
{ git ls-files; git ls-files --others --exclude-standard; } | sort -u > "$list"
# Nothing that names a home folder leaves the machine.
if xargs grep -Il -E '/[U]sers/|/[h]ome/[a-z]' < "$list"; then
    echo "the files above name a home folder: fix them first" >&2
    exit 1
fi
find "$dest" -mindepth 1 -maxdepth 1 ! -name .git -exec rm -rf {} +
rsync -a --files-from="$list" ./ "$dest"/
git -C "$dest" add -A
git -C "$dest" status --short
