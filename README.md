# Niederrhein-Bahnmonitor

Unabhängige Erfassung von Verspätungen und Ausfällen von Regionalzuglinien am Niederrhein,
mit nachprüfbarem Archiv und öffentlicher Auswertung. Derzeit:

| Linie | Strecke | Konfiguration |
|---|---|---|
| RB31 „Der Niederrheiner“ | Xanten ↔ Duisburg Hbf | `tracker/linien/rb31.json` |
| RE10 „Niers-Express“ | Kleve ↔ Düsseldorf Hbf | `tracker/linien/re10.json` |

- **`tracker/`** fragt alle 5 Minuten die Echtzeitdaten der DB InfraGO (API *OpenBoards*) an allen
  Halten einer Linie ab, speichert jede Fahrt in SQLite und archiviert jede API-Antwort mit SHA-256-Prüfsumme.
  Jede Linie hat eigene Daten: `~/bahnmonitor-daten/<linie>/`.
- **`auswertung/`** baut daraus in R eine statische Website (Quarto): je Linie ein Bereich mit
  identischen Seiten (`/rb31/`, `/re10/`), darüber eine Startseite mit allen Linien. Dazu ein interner
  Nachweis-Explorer (Shiny) mit Linienwahl.
- **`deploy/`** enthält die systemd-Units, das automatische Update und das Umzugsskript.

## Ablauf

```
GitHub (main) ──► Server holt alle 10 Min. neue Versionen (bahnmonitor-update.timer)
                   ├─ Test mit simulierten Daten, erst dann Umschalten
                   ├─ Tracker je Linie alle 5 Min. (bahnmonitor-tracker@rb31.timer, @re10)
                   │     ──► ~/bahnmonitor-daten/<linie>/
                   └─ Website alle 10 Min (bahnmonitor-website.timer)
                         ──► /var/www/bahnmonitor/{index.html, rb31/, re10/} ──► Caddy (HTTPS)
```

Der Server holt sich neue Versionen selbst. Er braucht dafür keine Zugangsdaten zu GitHub
(das Repo ist öffentlich), und GitHub bekommt keinen Zugang zum Server.

## Einrichtung auf dem Server (Debian)

```bash
sudo apt install git python3 rsync caddy r-base-core r-cran-dplyr r-cran-readr r-cran-tidyr \
  r-cran-lubridate r-cran-ggplot2 r-cran-scales r-cran-ragg r-cran-systemfonts r-cran-knitr \
  r-cran-rmarkdown r-cran-jsonlite r-cran-htmltools fonts-inter
# Quarto: .deb von https://github.com/quarto-dev/quarto-cli/releases

git clone https://github.com/jenzuslongus/bahnmonitor.git ~/bahnmonitor
cp ~/bahnmonitor/tracker/bahnmonitor.env.example ~/.config/bahnmonitor.env
chmod 600 ~/.config/bahnmonitor.env   # Client-ID und API-Key eintragen
sudo install -d -o $USER /var/www/bahnmonitor

mkdir -p ~/.config/systemd/user
cp ~/bahnmonitor/deploy/systemd/* ~/.config/systemd/user/
systemctl --user daemon-reload
systemctl --user enable --now bahnmonitor-tracker@rb31.timer bahnmonitor-tracker@re10.timer \
  bahnmonitor-website.timer bahnmonitor-update.timer
sudo loginctl enable-linger $USER
```

Caddy: siehe `deploy/Caddyfile.beispiel`.

### Umzug vom „RB31-Monitor“ (~/rb31-monitor, ~/rb31-data)

Siehe Kopf von `deploy/umzug-bahnmonitor.sh`. Das Skript verschiebt Repo und Daten, prüft das Archiv
anhand der Prüfsummen, legt `~/.config/bahnmonitor.env` an und tauscht die Timer.

## Weitere Linie aufnehmen

1. `tracker/linien/<id>.json` nach dem Muster der vorhandenen anlegen (Liniennummer, beide Endbahnhöfe
   mit EVA-Nummer). Zwischenhalte und Reihenfolge lernt der Tracker selbst.
2. Im Linienmenü in `auswertung/website/_quarto.yml` einen Eintrag ergänzen.
3. Nach dem Update auf dem Server einmalig: `systemctl --user enable --now bahnmonitor-tracker@<id>.timer`

Die Website der neuen Linie erscheint, sobald die ersten Fahrten abgeschlossen sind (3 Stunden nach Ankunft).

## Nützliche Befehle

```bash
journalctl --user -u bahnmonitor-update -n 20           # letzte Updates
journalctl --user -u bahnmonitor-tracker@re10 -n 20     # letzte Abfragen der RE10
journalctl --user -u bahnmonitor-website -n 30          # letzter Website-Bau
systemctl --user start bahnmonitor-update               # sofort nach neuer Version schauen
systemctl --user list-timers 'bahnmonitor-*'            # wann was als Nächstes läuft
```

## Lizenz

- **Code:** MIT-Lizenz (siehe `LICENSE`). Jeder darf den Code frei nutzen, verändern und weitergeben,
  auch kommerziell, solange der Copyright-Hinweis erhalten bleibt.
- **Erhobene Daten** (CSV-Downloads der Website): CC BY 4.0, Quelle der Rohdaten DB InfraGO AG.

© 2026 Jens Grüntjes
