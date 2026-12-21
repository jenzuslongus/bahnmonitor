# RB31-Monitor – Auswertung

Zwei Teile, beide in R:

- **`website/`**: öffentliche Seite (Quarto). Wird alle 10 Minuten aus den Daten neu gebaut und ist danach eine
  rein statische Seite: ohne Server-Logik, ohne Cookies, ohne Google-Schriften. Seiten: Übersicht,
  Muster, Tagesansicht (letzte 7 Tage mit Bildfahrplan), Was passiert ist, Daten & Methodik, Impressum, Datenschutz.
- **`shiny/`**: interner Nachweis-Explorer mit Filtern, Fahrtenliste, Halten, Verlauf der Meldungen,
  Rohdatei-Download mit Prüfsumme und CSV-Export.

Alle Grafiken stecken in `R/grafiken.R`, das Laden und Zählen in `R/laden.R`.
Die Zählregeln (Status je Fahrt) kommen aus dem Tracker (`rb31_tracker.py daten`), damit es nur eine Quelle gibt.

## Voraussetzungen auf aragorn

- Tracker in der neuen Version (`~/rb31-tracker/rb31_tracker.py`), Timer läuft
- R mit den Paketen
  `install.packages(c("dplyr","readr","tidyr","lubridate","ggplot2","scales","ragg","systemfonts","knitr","rmarkdown","jsonlite","htmltools","shiny","bslib","DT","DBI","RSQLite"))`
- Quarto CLI. RStudio Server bringt eine mit: `/usr/lib/rstudio-server/bin/quarto/bin/quarto`
  (dann in der env-Datei `QUARTO=/usr/lib/rstudio-server/bin/quarto/bin/quarto` setzen)
- Optional die Schrift Inter (`sudo apt install fonts-inter`), sonst wird eine Standardschrift genommen

## Einrichtung

Siehe [README im Hauptverzeichnis](../README.md).

Testlauf mit den mitgelieferten Testdaten (erfundene Zahlen):

```bash
cd website && RB31_EXPORT=../testdaten/daten quarto render
```

Weitere optionale Einstellungen in `~/.config/rb31-tracker.env`:

```
RB31_ZIELWERT=0.9                     # Zielwert aus dem Verkehrsvertrag als gestrichelte Linie
RB31_URL=rb31-monitor.de              # erscheint auf der Wochenbilanz-Grafik
RB31_ZIEL_WEB=/var/www/rb31           # fertige Seite dorthin kopieren (lokal oder user@host:pfad)
RB31_STRECKE_KM=/pfad/strecke_km.csv  # echte Kilometer statt Fahrzeit (Spalten eva,km)
QUARTO=/usr/bin/quarto
```

## Shiny-App starten

```r
shiny::runApp("~/rb31-monitor/auswertung/shiny")
```
Oder in RStudio `shiny/app.R` öffnen und „Run App“ drücken. Die App liest `~/rb31-data/rb31.sqlite`
(Verlauf, Rohdateien) und `~/rb31-data/export/` (wird von `bauen.sh` aktualisiert; „Daten neu laden“ in der App).

## Vor dem Veröffentlichen

- `impressum.qmd` und `datenschutz.qmd` ausfüllen (Platzhalter in eckigen Klammern)
- `site-url` in `website/_quarto.yml` eintragen
- Solange zu wenige echte Daten da sind, zeigt die Seite die Hinweisbox nicht: sie erscheint nur bei Testdaten.
  Sinnvoll ist ein Start nach etwa 2–4 Wochen Datensammlung.

## Testdaten

`testdaten/erzeuge_testdaten.py` erzeugt erfundene Daten im Exportformat (Okt.–Dez. 2026) zum Entwickeln.
Seiten mit Testdaten tragen oben einen roten Hinweis.
