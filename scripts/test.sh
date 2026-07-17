#!/usr/bin/env bash
set -euo pipefail

developer_dir="$(xcode-select -p)"
frameworks_dir="$developer_dir/Library/Developer/Frameworks"

if [[ ! -d "$frameworks_dir/Testing.framework" ]]; then
    echo "Testing.framework not found at $frameworks_dir/Testing.framework" >&2
    exit 1
fi

swift test \
    -Xswiftc -F \
    -Xswiftc "$frameworks_dir" \
    -Xswiftc -Xfrontend \
    -Xswiftc -disable-cross-import-overlays \
    -Xlinker -F \
    -Xlinker "$frameworks_dir" \
    -Xlinker -rpath \
    -Xlinker "$frameworks_dir" \
    "$@"
