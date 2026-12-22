#!/usr/bin/env bash
# Baut die öffentliche Website des Niederrhein-Bahnmonitors aus den aktuellen Daten neu:
# je Linie ein eigener Bereich (…/rb31/, …/re10/) und darüber die Startseite.
# Aufruf per Timer (alle 10 Minuten), siehe deploy/systemd/bahnmonitor-website.*
#
#   BM_LINIEN    welche Linien (Standard: alle in tracker/linien/)
#   BM_DATEN     Basis der Datenverzeichnisse (Standard ~/bahnmonitor-daten)
#   BM_ZIEL_WEB  Zielverzeichnis für den Webserver, z. B. /var/www/bahnmonitor (optional)
#   BM_OHNE_EXPORT=1  vorhandenen Export nehmen, Tracker nicht aufrufen (Tests, CI)
set -euo pipefail
HIER="$(cd "$(dirname "$0")" && pwd)"
TRACKER="$HIER/../tracker/bahnmonitor.py"
: "${BM_DATEN:=$HOME/bahnmonitor-daten}"
: "${BM_LINIEN:=$(ls "$HIER/../tracker/linien/" | sed -n 's/\.json$//p' | tr '\n' ' ')}"
: "${QUARTO:=quarto}"
export BM_DATEN LC_ALL="${LC_ALL:-C.UTF-8}"
BAU="$HIER/_bau"                  # fertige Seiten aller Linien (bleibt zwischen Läufen erhalten)
mkdir -p "$BAU"

# Versionshinweis für den Fuß der Website: Commit mit Link zu GitHub
BM_COMMIT=$(git -C "$HIER" rev-parse --short HEAD 2>/dev/null || echo unbekannt)
BM_STAND=$(git -C "$HIER" log -1 --format=%cd --date=format:%d.%m.%Y 2>/dev/null || echo "?")
url=$(git -C "$HIER" remote get-url origin 2>/dev/null | sed -E 's#^git@github.com:#https://github.com/#; s#\.git$##' || true)
[ -n "$url" ] && BM_REPO=$url
BM_GEBAUT=$(date +"%d.%m.%Y %H:%M")
export BM_COMMIT BM_STAND BM_REPO BM_GEBAUT

fehler=0
for linie in $BM_LINIEN; do
  export BM_EXPORT="$BM_DATEN/$linie/export"
  export BM_LINIE_NAME
  BM_LINIE_NAME=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["linie"])' \
    "$HIER/../tracker/linien/$linie.json")
  echo "== $BM_LINIE_NAME"
  if [ -z "${BM_OHNE_EXPORT:-}" ] && ! python3 "$TRACKER" --linie "$linie" daten --out "$BM_EXPORT"; then
    echo "Export für $linie fehlgeschlagen, alte Seiten bleiben stehen." >&2; fehler=1; continue
  fi
  # Eine Linie ohne abgeschlossene Fahrten (z. B. gerade neu) bricht nicht den ganzen Lauf ab
  if (cd "$HIER/website" && "$QUARTO" render --quiet); then
    rsync -a --delete "$HIER/website/_site/" "$BAU/$linie/"
  else
    echo "Website für $linie nicht gebaut (noch keine Daten?), alte Seiten bleiben stehen." >&2
  fi
done

# Startseite mit allen Linien
Rscript "$HIER/start/startseite.R" "$BAU/index.html" $BM_LINIEN

# Optional: fertige Seiten in das Verzeichnis des Webservers kopieren
if [ -n "${BM_ZIEL_WEB:-}" ]; then
  rsync -a --delete "$BAU/" "$BM_ZIEL_WEB/"
fi
echo "Website gebaut: $BAU"
exit $fehler
