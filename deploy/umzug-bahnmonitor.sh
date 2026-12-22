#!/usr/bin/env bash
# Einmaliger Umzug "RB31-Monitor" -> "Niederrhein-Bahnmonitor" auf dem Server.
#
#   ~/rb31-monitor               -> ~/bahnmonitor
#   ~/rb31-data                  -> ~/bahnmonitor-daten/rb31   (Datenbank, Archiv, Export)
#   ~/.config/rb31-tracker.env   -> ~/.config/bahnmonitor.env  (alte Datei bleibt als Sicherung)
#   rb31-*.timer                 -> bahnmonitor-tracker@rb31/@re10, bahnmonitor-website, bahnmonitor-update
#   /var/www/rb31                -> /var/www/bahnmonitor       (Caddy danach von Hand umstellen)
#
# Aufruf aus dem bereits aktualisierten Repo, also NACH
#   cd ~/rb31-monitor && git remote set-url origin https://github.com/jenzuslongus/bahnmonitor.git
#   git fetch origin && git checkout --detach origin/main
# mit:  bash deploy/umzug-bahnmonitor.sh
# Das Skript bricht beim ersten Fehler ab. Es kann danach einfach noch einmal aufgerufen
# werden (dann aus ~/bahnmonitor, falls das Repo schon umgezogen ist): erledigte Schritte
# werden übersprungen.
set -euo pipefail

ALT_REPO="$HOME/rb31-monitor";   NEU_REPO="$HOME/bahnmonitor"
ALT_DATEN="$HOME/rb31-data";     NEU_BASIS="$HOME/bahnmonitor-daten"; NEU_DATEN="$NEU_BASIS/rb31"
ALT_ENV="$HOME/.config/rb31-tracker.env"; NEU_ENV="$HOME/.config/bahnmonitor.env"
UNITS="$HOME/.config/systemd/user"
WEB="/var/www/bahnmonitor"

schritt() { echo; echo "== $*"; }
stopp() { echo "ABBRUCH: $*" >&2; exit 1; }

ICH="$(id -un)"
schritt "Vorab prüfen"
if [ -e "$ALT_REPO" ] && [ -e "$NEU_REPO" ]; then stopp "$ALT_REPO und $NEU_REPO gibt es beide."; fi
if [ -e "$ALT_DATEN" ] && [ -e "$NEU_DATEN" ]; then stopp "$ALT_DATEN und $NEU_DATEN gibt es beide."; fi
REPO="$ALT_REPO"; [ -e "$ALT_REPO" ] || REPO="$NEU_REPO"
[ -d "$REPO/.git" ] || stopp "Weder $ALT_REPO noch $NEU_REPO ist ein Git-Repo."
[ -f "$REPO/tracker/bahnmonitor.py" ] || stopp "Im Repo liegt noch die alte Version. Erst git fetch + checkout (siehe Kopf dieses Skripts)."
DATEN="$ALT_DATEN"; [ -e "$ALT_DATEN" ] || DATEN="$NEU_DATEN"
[ -f "$DATEN/rb31.sqlite" ] || stopp "Keine Datenbank in $ALT_DATEN oder $NEU_DATEN."
[ -f "$ALT_ENV" ] || [ -f "$NEU_ENV" ] || stopp "Weder $ALT_ENV noch $NEU_ENV vorhanden."
if [ "$DATEN" = "$ALT_DATEN" ]; then
  [ "$(stat -c %d "$ALT_DATEN")" = "$(stat -c %d "$HOME")" ] || stopp "Daten liegen auf einem anderen Dateisystem, bitte von Hand umziehen."
fi
echo "Repo: $REPO, Daten: $DATEN"

schritt "Alte Timer anhalten"
systemctl --user disable --now rb31-tracker.timer rb31-website.timer rb31-update.timer 2>/dev/null || true
# laufende Abfrage oder Website-Bau abwarten
for i in $(seq 1 60); do
  aktiv=$(systemctl --user is-active rb31-tracker.service rb31-website.service 2>/dev/null | grep -c '^activ' || true)
  [ "$aktiv" = "0" ] && break
  sleep 5
done
echo "angehalten"

schritt "Archiv vorher zählen"
vorher_dateien=$(find "$DATEN/raw" -type f -name '*.json.gz' | wc -l)
vorher_ereignisse=$(python3 - "$DATEN/rb31.sqlite" <<'PY'
import sqlite3, sys
print(sqlite3.connect(sys.argv[1]).execute("select count(*) from events").fetchone()[0])
PY
)
echo "$vorher_dateien Rohdateien, $vorher_ereignisse Ereignisse in der Datenbank"

schritt "Verschieben"
mkdir -p "$NEU_BASIS"
if [ "$DATEN" = "$ALT_DATEN" ]; then mv "$ALT_DATEN" "$NEU_DATEN"; echo "$ALT_DATEN -> $NEU_DATEN"; else echo "Daten liegen schon in $NEU_DATEN"; fi
if [ "$REPO" = "$ALT_REPO" ]; then mv "$ALT_REPO" "$NEU_REPO"; echo "$ALT_REPO -> $NEU_REPO"; else echo "Repo liegt schon in $NEU_REPO"; fi

schritt "Archiv nachher prüfen (Prüfsummen)"
nachher_dateien=$(find "$NEU_DATEN/raw" -type f -name '*.json.gz' | wc -l)
[ "$vorher_dateien" = "$nachher_dateien" ] || stopp "Anzahl der Rohdateien weicht ab ($vorher_dateien / $nachher_dateien)."
ergebnis=$(BM_DATEN="$NEU_BASIS" python3 "$NEU_REPO/tracker/bahnmonitor.py" --linie rb31 pruefen | tail -1)
echo "$ergebnis"
case "$ergebnis" in *", 0 abweichend."*) ;; *) stopp "Prüfsummen weichen ab, bitte ansehen.";; esac

schritt "Konfiguration ~/.config/bahnmonitor.env anlegen"
if [ -e "$NEU_ENV" ]; then
  echo "$NEU_ENV gibt es schon, bleibt unverändert."
else
  umask 077
  {
    echo "# Niederrhein-Bahnmonitor (aus $ALT_ENV übernommen am $(date +%F))"
    grep -E '^(DB_CLIENT_ID|DB_API_KEY)=' "$ALT_ENV"
    echo "BM_DATEN=$NEU_BASIS"
    echo "BM_ZIEL_WEB=$WEB"
  } > "$NEU_ENV"
  chmod 600 "$NEU_ENV"
  grep -q '^DB_API_KEY=' "$NEU_ENV" || stopp "Zugangsdaten nicht gefunden, bitte $NEU_ENV von Hand ergänzen."
  echo "angelegt (alte Datei $ALT_ENV bleibt als Sicherung liegen)"
fi

schritt "Webverzeichnis $WEB"
if [ ! -d "$WEB" ]; then
  sudo install -d -o "$ICH" -g "$(id -gn)" -m 755 "$WEB"
fi
[ -w "$WEB" ] || stopp "$WEB ist nicht beschreibbar."
echo "bereit"

schritt "systemd-Units tauschen"
rm -f "$UNITS"/rb31-tracker.* "$UNITS"/rb31-website.* "$UNITS"/rb31-update.*
cp "$NEU_REPO"/deploy/systemd/*.service "$NEU_REPO"/deploy/systemd/*.timer "$UNITS/"
systemctl --user daemon-reload
systemctl --user enable --now bahnmonitor-tracker@rb31.timer bahnmonitor-tracker@re10.timer \
  bahnmonitor-website.timer bahnmonitor-update.timer

schritt "Erste Abfragen"
systemctl --user start bahnmonitor-tracker@rb31.service
echo "RB31: $(BM_DATEN="$NEU_BASIS" python3 - "$NEU_DATEN/rb31.sqlite" <<'PY'
import sqlite3, sys
print(sqlite3.connect(sys.argv[1]).execute("select ts, ok, substr(info,1,120) from polls order by ts desc limit 1").fetchone())
PY
)"
systemctl --user start bahnmonitor-tracker@re10.service || echo "RE10-Abfrage fehlgeschlagen, siehe: journalctl --user -u bahnmonitor-tracker@re10 -n 30"
systemctl --user start --no-block bahnmonitor-website.service

schritt "Fertig"
cat <<EOF
Der Umzug ist durch. Noch von Hand:
  1. Caddy: in /etc/caddy/Caddyfile "root * /var/www/rb31" durch "root * $WEB" ersetzen
     und die Weiterleitung der alten Adressen aus deploy/Caddyfile.beispiel übernehmen, dann:
       sudo systemctl reload caddy
  2. In ein paar Minuten nachsehen:
       systemctl --user list-timers 'bahnmonitor-*'
       journalctl --user -u bahnmonitor-website -n 30
  3. Wenn alles läuft, Altlasten löschen:
       rm ~/.config/rb31-tracker.env
       sudo rm -r /var/www/rb31
EOF
