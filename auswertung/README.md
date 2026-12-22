# Niederrhein-Bahnmonitor – Auswertung

Zwei Teile, beide in R:

- **`website/`**: öffentliche Seite (Quarto). `bauen.sh` baut sie für jede Linie einmal (gleiche Seiten,
  andere Daten) nach `_bau/<linie>/` und legt mit `start/startseite.R` die Startseite `_bau/index.html` darüber.
  Alles wird alle 10 Minuten aus den Daten neu gebaut und ist danach eine
  rein statische Seite: ohne Server-Logik, ohne Cookies, ohne Google-Schriften. Seiten: Übersicht,
  Muster, Tagesansicht (letzte 7 Tage mit Bildfahrplan), Was passiert ist, Daten & Methodik, Impressum, Datenschutz.
- **`shiny/`**: interner Nachweis-Explorer mit Filtern, Fahrtenliste, Halten, Verlauf der Meldungen,
  Rohdatei-Download mit Prüfsumme und CSV-Export.

Alle Grafiken stecken in `R/grafiken.R`, das Laden und Zählen in `R/laden.R`.
Die Zählregeln (Status je Fahrt) kommen aus dem Tracker (`bahnmonitor.py daten`), damit es nur eine Quelle gibt.
Name, Strecke und Richtungen der Linie stehen in `meta.json` des Exports; `bm_laden()` setzt damit `LINIE` und `RICHTUNG`.

Die Startseite lädt schon alle Linien nebeneinander. Eine spätere Vergleichsseite kann dort ansetzen.

## Voraussetzungen

- R mit den Paketen
  `install.packages(c("dplyr","readr","tidyr","lubridate","ggplot2","scales","ragg","systemfonts","knitr","rmarkdown","jsonlite","htmltools","shiny","bslib","DT","DBI","RSQLite"))`
- Quarto CLI. RStudio Server bringt eine mit: `/usr/lib/rstudio-server/bin/quarto/bin/quarto`
  (dann in der env-Datei `QUARTO=/usr/lib/rstudio-server/bin/quarto/bin/quarto` setzen)
- Optional die Schrift Inter (`sudo apt install fonts-inter`), sonst wird eine Standardschrift genommen

## Einrichtung

Siehe [README im Hauptverzeichnis](../README.md).

Testlauf mit den mitgelieferten Testdaten (erfundene Zahlen), eine Linie:

```bash
cd website && BM_EXPORT=../testdaten/re10 BM_LINIE_NAME=RE10 quarto render
```

Alle Linien samt Startseite (wie auf dem Server, nur ohne Tracker):

```bash
mkdir -p /tmp/bm/rb31 /tmp/bm/re10
cp -r testdaten/rb31 /tmp/bm/rb31/export; cp -r testdaten/re10 /tmp/bm/re10/export
BM_DATEN=/tmp/bm BM_OHNE_EXPORT=1 ./bauen.sh     # Ergebnis in _bau/
```

Weitere optionale Einstellungen in `~/.config/bahnmonitor.env`:

```
BM_ZIELWERT=0.9                     # Zielwert aus dem Verkehrsvertrag als gestrichelte Linie
BM_URL=bahnmonitor.de               # erscheint auf der Wochenbilanz-Grafik
BM_ZIEL_WEB=/var/www/bahnmonitor    # fertige Seiten dorthin kopieren
BM_STRECKE_KM=/pfad/strecke_km.csv  # echte Kilometer statt Fahrzeit (Spalten eva,km)
QUARTO=/usr/bin/quarto
```

## Shiny-App starten

```r
shiny::runApp("~/bahnmonitor/auswertung/shiny")
```
Oder in RStudio `shiny/app.R` öffnen und „Run App“ drücken. Links oben wählst du die Linie.
Die App liest `~/bahnmonitor-daten/<linie>/<linie>.sqlite` (Verlauf, Rohdateien) und `…/<linie>/export/`
(wird von `bauen.sh` aktualisiert; „Daten neu laden“ in der App).

## Vor dem Veröffentlichen

- `impressum.qmd` und `datenschutz.qmd` ausfüllen (Platzhalter in eckigen Klammern)
- `site-url` in `website/_quarto.yml` eintragen
- Solange zu wenige echte Daten da sind, zeigt die Seite die Hinweisbox nicht: sie erscheint nur bei Testdaten.
  Sinnvoll ist ein Start nach etwa 2–4 Wochen Datensammlung.

## Testdaten

`testdaten/erzeuge_testdaten.py <ordner> --linie rb31|re10` erzeugt erfundene Daten im Exportformat (Okt.–Dez. 2026) zum Entwickeln.
Seiten mit Testdaten tragen oben einen roten Hinweis.
