#!/bin/sh
# Compile the Elm client into public/, where the server reads it at startup.
set -eu
cd "$(dirname "$0")"
elm make src/Main.elm --optimize --output=public/elm.js
