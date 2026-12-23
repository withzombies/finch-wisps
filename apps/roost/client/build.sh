#!/bin/sh
# Compile the Elm client and the call into public/, where the server reads them.
set -eu
cd "$(dirname "$0")"
elm make src/Main.elm --optimize --output=public/elm.js
