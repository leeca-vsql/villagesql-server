#!/bin/bash
# Copyright (c) 2026 VillageSQL Contributors
#
# Print a release lock file: the core entries of extension_catalog.json.
#
# Run by hand near the end of a release cycle and check in the result:
#   villagesql/dev_server/json_release.sh > villagesql/dev_server/release_lock.json
#
# The output is a pretty-printed JSON array in catalog order. Each entry keeps
# its catalog properties, with the ext-id keys (repo, ref, sha, path) first.
#
# These checks need no network and stop the script:
#   - every entry names a repo and a full 40-hex sha
#   - no repository appears at two different commits
#   - no two entries share an extension name (last segment of path, or of the
#     repo when path is ".", with "-" changed to "_")
# checkout_bundled_extensions.sh checks the rest when it fetches: that every
# ref is a tag and still names its recorded sha.
#
# Inputs (environment variables, all optional):
#   EXTENSION_CATALOG — path to extension_catalog.json
#                       (default: the copy in this script's own source tree)

set -euo pipefail

DEV_SERVER_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SOURCE_DIR="$(cd "$DEV_SERVER_DIR/../.." && pwd)"
source "$SOURCE_DIR/villagesql/scripts/vsql_script_utils.sh"

EXTENSION_CATALOG="${EXTENSION_CATALOG:-$DEV_SERVER_DIR/extension_catalog.json}"

if [[ ! -f "$EXTENSION_CATALOG" ]]; then
    die "Extension catalog not found: $EXTENSION_CATALOG"
fi

jq '
    def ext_name:
        (.path | ltrimstr("./") | rtrimstr("/")) as $p
        | (if $p == "." or $p == "" then .repo | rtrimstr("/") else $p end)
        | split("/") | last | gsub("-"; "_");
    if type != "array" then error("catalog is not a JSON array") else . end
    | map(select(.channel == "core"))
    | map(
        if (.repo // "") == "" then error("core entry names no repo: \(tojson)")
        elif ((.sha // "") | test("^[0-9a-f]{40}$") | not) then
          error("core entry has no full commit sha: \(tojson)")
        else . end
        | {repo, ref, sha, path: (.path // ".")} + .
        | if .ref == null then del(.ref) else . end)
    | (group_by(.repo | rtrimstr("/"))[]
       | select(map(.sha) | unique | length > 1)
       | error("catalog core names \(.[0].repo) at more than one commit"))
      , (group_by(ext_name)[]
         | select(length > 1)
         | error("catalog core names extension \(.[0] | ext_name) more than once"))
      , .
    ' "$EXTENSION_CATALOG"
