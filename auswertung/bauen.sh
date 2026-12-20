#!/usr/bin/env bash
# Baut die öffentliche Website aus den aktuellen Daten neu.
# Aufruf per Timer (z. B. stündlich), siehe systemd/rb31-website.*
set -euo pipefail
HIER="$(cd "$(dirname "$0")" && pwd)"
: "${RB31_DATA:=$HOME/rb31-data}"
: "${RB31_EXPORT:=$RB31_DATA/export}"
: "${RB31_TRACKER:=$HIER/../tracker/rb31_tracker.py}"
: "${QUARTO:=quarto}"
export RB31_DATA RB31_EXPORT LC_ALL="${LC_ALL:-C.UTF-8}"

python3 "$RB31_TRACKER" daten --out "$RB31_EXPORT"
cd "$HIER/website"
"$QUARTO" render --quiet

# Optional: fertige Seite auf einen Webserver kopieren, z. B. RB31_ZIEL_WEB=user@host:/var/www/rb31
if [ -n "${RB31_ZIEL_WEB:-}" ]; then
  rsync -a --delete _site/ "$RB31_ZIEL_WEB/"
fi
echo "Website gebaut: $HIER/website/_site"
