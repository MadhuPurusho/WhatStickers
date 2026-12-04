#!/bin/zsh
cd -- "${0:A:h}" || exit 1
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
if [[ ! -x node_modules/.bin/electron ]]; then
  print -u2 'Run npm ci in this folder first.'
  exit 1
fi
exec npm start
