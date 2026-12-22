#!/usr/bin/env bash
# Holt eine neue Version aus GitHub, testet sie und schaltet erst dann um.
# Läuft per Timer (bahnmonitor-update.timer). Der Server braucht dafür keine Zugangsdaten
# zu GitHub und GitHub keine zum Server: der Server holt nur, er wird nie angestoßen.
set -euo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
ZWEIG="${BM_ZWEIG:-main}"
UNITS="$HOME/.config/systemd/user"
cd "$REPO"

git fetch --quiet origin "$ZWEIG"
alt=$(git rev-parse HEAD)
neu=$(git rev-parse "origin/$ZWEIG")
[ "$alt" = "$neu" ] && exit 0

echo "Neue Version: ${alt:0:7} -> ${neu:0:7}"
git -c advice.detachedHead=false checkout --quiet --detach "$neu"

# Erst testen, dann umschalten; bei Fehler zurück zur alten Version
if ! python3 tracker/test_simulation.py > /tmp/bahnmonitor-test.log 2>&1; then
  echo "Test fehlgeschlagen (siehe /tmp/bahnmonitor-test.log), bleibe bei ${alt:0:7}"
  git -c advice.detachedHead=false checkout --quiet --detach "$alt"
  exit 1
fi

# Geänderte systemd-Units übernehmen. Eine neue Linie (tracker/linien/<id>.json) braucht
# einmalig: systemctl --user enable --now bahnmonitor-tracker@<id>.timer
if ! git diff --quiet "$alt" "$neu" -- deploy/systemd; then
  mkdir -p "$UNITS"
  cp deploy/systemd/*.service deploy/systemd/*.timer "$UNITS/"
  systemctl --user daemon-reload
  # laufende Timer neu starten, damit geänderte Zeitpläne sofort gelten
  systemctl --user try-restart 'bahnmonitor-*.timer' || true
  echo "systemd-Units aktualisiert"
fi

# Website sofort neu bauen, wenn sich Auswertung oder Tracker geändert haben
if ! git diff --quiet "$alt" "$neu" -- auswertung tracker; then
  systemctl --user start --no-block bahnmonitor-website.service
  echo "Website wird neu gebaut"
fi
echo "Aktiv: $(git log -1 --format='%h %s')"
