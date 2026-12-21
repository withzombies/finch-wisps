#!/bin/sh
# Regenerate tests/Vectors.elm from the Finch implementation.
set -eu
cd "$(dirname "$0")"
out=$(mktemp)
finch run -p folio --bin vectors 2>/dev/null > "$out"
mv "$out" tests/Vectors.elm
