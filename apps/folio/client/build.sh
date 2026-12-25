#!/bin/sh
# Compile the Elm client and its custom elements into public/elm.js. The next
# build of folio puts it into the program. The server serves one script for each, so the
# files in editor/ and device/ are joined here instead of being imported.
set -eu
cd "$(dirname "$0")"
elm make src/Main.elm --optimize --output=public/elm.js
{
  printf '(() => {\n"use strict";\n'
  cat editor/content.js editor/notes.js editor/grid.js editor/draw.js editor/images.js editor/paste.js editor/unzip.js editor/markdown.js editor/word-extras.js editor/word.js editor/import.js editor/clipboard.js editor/editor.js editor/overlay.js
  printf '})();\n(() => {\n"use strict";\n'
  cat device/rows.js device/device.js
  printf '})();\n'
} >> public/elm.js
