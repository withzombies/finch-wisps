#!/bin/sh
# speaking.mjs in a network of its own, which needs no rights and touches no other.
exec unshare -Urnm --kill-child --fork node "$(dirname "$0")/speaking.mjs" "$@"
