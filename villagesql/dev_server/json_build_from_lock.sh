#!/bin/bash
# Copyright (c) 2026 VillageSQL Contributors
#
# Fill in a lock file with the build properties of each extension, read from
# its checked-out clone.
#
# Usage: json_build_from_lock.sh <lock_file> <extension_clones_dir>
#
# <lock_file>: a JSON array of lock entries, at least an ext-id each (repo,
#              ref, sha, path), as json_release.sh prints them.
# <extension_clones_dir>: one clone per repository, named for the repository
#              (<dir>/vsql-ai), as checkout_bundled_extensions.sh makes them.
#
# Prints the lock file pretty-printed, each entry with these properties added
# after the ones it already has. A property the entry already has is kept, so
# hand edits to the lock file win.
#   name        — villagesql_extension.json, else manifest.json, else the last
#                 segment of path (or of repo) with "-" changed to "_"
#   version     — villagesql_extension.json, else manifest.json
#   build_model — villagesql_extension.json, else "cargo" when the extension
#                 has a Cargo.toml, else "cmake"
#   abi_status  — villagesql_extension.json, else, for cmake, "dev" when its
#                 tracked CMakeLists.txt or *.cmake files select the dev ABI
#                 and "stable" when they do not; omitted for cargo
#
# A clone whose HEAD is not the entry's sha (a fork or branch checked out in
# its place) is read as it is, with a warning. A missing clone, or an
# extension with no version, is an error.

set -euo pipefail

DEV_SERVER_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SOURCE_DIR="$(cd "$DEV_SERVER_DIR/../.." && pwd)"
source "$SOURCE_DIR/villagesql/scripts/vsql_script_utils.sh"

LOCK_FILE="${1:?Usage: $0 <lock_file> <extension_clones_dir>}"
EXTENSION_CLONES_DIR="${2:?Usage: $0 <lock_file> <extension_clones_dir>}"

[[ -f "$LOCK_FILE" ]] || die "Lock file not found: $LOCK_FILE"
[[ -d "$EXTENSION_CLONES_DIR" ]] || die "Extension directory not found: $EXTENSION_CLONES_DIR"

# Print "dev" when the extension's tracked cmake files select the dev ABI,
# "stable" otherwise. Only unindented set() lines count: an indented one sits
# inside an option (vsql-cube's R-tree). Comment lines never count.
cmake_abi() {
    local clone="$1" path="$2" files
    files="$(git -C "$clone" ls-files -- "$path" \
        | grep -E '(^|/)(CMakeLists\.txt|[^/]*\.cmake)$' \
        | grep -vE '(^|/)(FindVillageSQL\.cmake$|third_party/|core/)' || true)"
    if [[ -n "$files" ]] && (cd "$clone" && xargs cat <<< "$files") \
            | grep -vE '^\s*#' \
            | grep -qE '^set\(\s*(VSQL_USE_DEV_ABI|VillageSQL_USE_DEV_HEADERS)\s+ON\s*\)|include-dev'; then
        echo dev
    else
        echo stable
    fi
}

# Print the properties read from one extension's clone as a JSON object.
describe() {
    local entry="$1" repo path sha clone dir head build abi=""
    repo="$(jq -r '.repo | rtrimstr("/")' <<< "$entry")"
    path="$(jq -r '.path // "." | ltrimstr("./") | rtrimstr("/") | if . == "" then "." else . end' <<< "$entry")"
    sha="$(jq -r '.sha // ""' <<< "$entry")"
    clone="$EXTENSION_CLONES_DIR/${repo##*/}"
    dir="$clone"
    [[ "$path" == "." ]] || dir="$clone/$path"

    [[ -d "$dir" ]] || die "$repo: no clone at $dir"
    head="$(git -C "$clone" rev-parse HEAD)"
    if [[ -n "$sha" && "$head" != "$sha" ]]; then
        log_warn "$repo: clone is at $head, not the lock's $sha" >&2
    fi

    if [[ -f "$dir/Cargo.toml" ]]; then build=cargo; else build=cmake; fi
    if [[ "$build" == cmake ]]; then abi="$(cmake_abi "$clone" "$path")"; fi

    jq -n --arg repo "$repo" --arg path "$path" --arg build "$build" --arg abi "$abi" \
        --slurpfile manifest <(cat "$dir/manifest.json" 2>/dev/null || echo '{}') \
        --slurpfile descriptor <(cat "$dir/villagesql_extension.json" 2>/dev/null || echo '{}') '
        ($manifest[0] + $descriptor[0]) as $m
        | ((if $path == "." then $repo else $path end)
           | split("/") | last | gsub("-"; "_")) as $derived
        | {name: ($m.name // $derived),
           version: ($m.version // error("\($repo) \($path): no version in villagesql_extension.json or manifest.json")),
           build_model: ($descriptor[0].build_model // $build)}
        | if $descriptor[0].abi_status then .abi_status = $descriptor[0].abi_status
          elif .build_model == "cmake" and $abi != "" then .abi_status = $abi
          else . end'
}

ENTRIES="$(jq -c 'if type != "array" then error("lock file is not a JSON array")
                  else .[] end' "$LOCK_FILE")"

RESULT="[]"
while IFS= read -r ENTRY; do
    [[ -n "$ENTRY" ]] || continue
    PROPS="$(describe "$ENTRY")"
    RESULT="$(jq -c --argjson e "$ENTRY" --argjson p "$PROPS" \
        '. + [$e + ($p | with_entries(select(.key as $k | $e | has($k) | not)))]' \
        <<< "$RESULT")"
done <<< "$ENTRIES"

jq . <<< "$RESULT"
