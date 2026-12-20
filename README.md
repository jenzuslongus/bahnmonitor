# RB31-Monitor

Unabhängige Erfassung von Verspätungen und Ausfällen der Regionalbahn RB31
Xanten ↔ Duisburg Hbf, mit nachprüfbarem Archiv und öffentlicher Auswertung.

- **`tracker/`** fragt alle 5 Minuten die Echtzeitdaten der DB InfraGO (API *OpenBoards*) an allen
  Halten der Strecke ab, speichert jede Fahrt in SQLite und archiviert jede API-Antwort mit SHA-256-Prüfsumme.
- **`auswertung/`** baut daraus in R eine statische Website (Quarto) und bietet einen internen
  Nachweis-Explorer (Shiny).
- **`deploy/`** enthält die systemd-Units und das automatische Update für den Server.

## Ablauf

```
GitHub (main) ──► Server holt alle 10 Min. neue Versionen (rb31-update.timer)
                   ├─ Test mit simulierten Daten, erst dann Umschalten
                   ├─ Tracker alle 5 Min. (rb31-tracker.timer)  ──► ~/rb31-data
                   └─ Website stündlich (rb31-website.timer)    ──► /var/www/rb31 ──► Caddy (HTTPS)
```

Der Server holt sich neue Versionen selbst. Er braucht dafür keine Zugangsdaten zu GitHub
(das Repo ist öffentlich), und GitHub bekommt keinen Zugang zum Server.

## Einrichtung auf dem Server (Debian)

```bash
sudo apt install git python3 rsync caddy r-base-core r-cran-dplyr r-cran-readr r-cran-tidyr \
  r-cran-lubridate r-cran-ggplot2 r-cran-scales r-cran-ragg r-cran-systemfonts r-cran-knitr \
  r-cran-rmarkdown r-cran-jsonlite r-cran-htmltools fonts-inter
# Quarto: .deb von https://github.com/quarto-dev/quarto-cli/releases

git clone https://github.com/[GITHUB-NAME]/rb31-monitor.git ~/rb31-monitor
cp ~/rb31-monitor/tracker/rb31-tracker.env.example ~/.config/rb31-tracker.env
chmod 600 ~/.config/rb31-tracker.env   # Client-ID, API-Key, RB31_ZIEL_WEB=/var/www/rb31 eintragen

mkdir -p ~/.config/systemd/user
cp ~/rb31-monitor/deploy/systemd/* ~/.config/systemd/user/
systemctl --user daemon-reload
systemctl --user enable --now rb31-tracker.timer rb31-website.timer rb31-update.timer
sudo loginctl enable-linger $USER
```

Caddy: siehe `deploy/Caddyfile.beispiel`.

### Umzug von der bisherigen Installation (~/rb31-tracker, ~/rb31-auswertung)

```bash
systemctl --user disable --now rb31-tracker.timer rb31-website.timer
git clone https://github.com/[GITHUB-NAME]/rb31-monitor.git ~/rb31-monitor
# RB31_TRACKER aus ~/.config/rb31-tracker.env entfernen (Pfad ergibt sich jetzt aus dem Repo)
cp ~/rb31-monitor/deploy/systemd/* ~/.config/systemd/user/
systemctl --user daemon-reload
systemctl --user enable --now rb31-tracker.timer rb31-website.timer rb31-update.timer
# Läuft alles (journalctl --user -u rb31-tracker -u rb31-website), alte Ordner löschen:
# rm -r ~/rb31-tracker ~/rb31-auswertung
```

Die Daten in `~/rb31-data` bleiben, wo sie sind.

## Nützliche Befehle

```bash
journalctl --user -u rb31-update -n 20          # letzte Updates
journalctl --user -u rb31-tracker -n 20         # letzte Abfragen
systemctl --user start rb31-update              # sofort nach neuer Version schauen
systemctl --user list-timers                     # wann was als Nächstes läuft
```

## Lizenz

- **Code:** MIT-Lizenz (siehe `LICENSE`). Jeder darf den Code frei nutzen, verändern und weitergeben,
  auch kommerziell, solange der Copyright-Hinweis erhalten bleibt.
- **Erhobene Daten** (CSV-Downloads der Website): CC BY 4.0, Quelle der Rohdaten DB InfraGO AG.

© 2026 Jens Grüntjes
