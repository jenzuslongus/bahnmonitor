# RB31-Tracker (Xanten ↔ Duisburg Hbf)

Erfasst jede RB31-Fahrt zwischen Xanten und Duisburg Hbf in beide Richtungen:
Soll-/Ist-Abfahrt am Start, Soll-/Ist-Ankunft am Ziel, Verspätung in Minuten,
Ausfall, Teilausfall (z. B. „endet in Moers“), Ersatzverkehr mit Bus sowie die
Verspätungsgründe der DB (RIS-Kundengründe, Störungsmeldungen).

Datenquelle ist die API **OpenBoards** der DB InfraGO (DB API Marketplace, Plan „Free“).
Sie umfasst alle Eisenbahnverkehre an einem Bahnhof, also auch die RheinRuhrBahn.

## Einrichtung

Siehe [README im Hauptverzeichnis](../README.md). Die systemd-Units liegen in `deploy/systemd/`.

Test ohne API-Zugang: `python3 test_simulation.py`.

## Zwischenhalte

Der Tracker lernt die Reihenfolge der Halte aus den Abfahrten in Xanten (Tabelle `route`) und fragt
danach auch die Abfahrtstafeln aller Zwischenhalte ab (Alpen, Rheinberg, Moers, Rheinhausen, …).
Das sind rund 20 zusätzliche Anfragen pro Lauf, weiterhin weit unter dem Limit. Abschalten mit
`RB31_ZWISCHENHALTE=0` in der env-Datei. An Zwischenhalten wird die Abfahrt erfasst.

## Auswerten

```bash
rb31_tracker.py export --von 2027-01-01 --bis 2027-01-31 --out rb31_jan.csv
rb31_tracker.py bericht --von 2027-01-01 --bis 2027-01-31
rb31_tracker.py pruefen        # Rohdaten gegen Prüfsummen verifizieren
rb31_tracker.py daten --out ~/rb31-data/export   # Export für die R-Auswertung (macht bauen.sh selbst)
```

Die CSV ist semikolongetrennt und UTF-8 mit BOM, öffnet also direkt in Excel/LibreOffice.
Eine Fahrt gilt 3 Stunden nach der Soll-Ankunft als abgeschlossen. Der Bericht zählt nur
abgeschlossene Fahrten. „Pünktlich“ heißt: weniger als 6 Minuten Verspätung (DB-Definition).

Endet ein Zug vorzeitig (z. B. in Moers statt Duisburg), fragt der Tracker zusätzlich die
Ankunftstafel dieses Bahnhofs ab. Die Spalten **„Endete in“, „Ankunft dort Soll/Ist“ und
„Verspätung dort (Min)“** zeigen dann, wann der Zug den tatsächlichen Endbahnhof erreicht hat.
Das klappt für Fahrten, die beim Abruf höchstens 4 Stunden zurückliegen. Genauso gibt es
für Fahrten, die später beginnen (z. B. erst ab Moers), die Spalten **„Startete in“ und
„Abfahrt dort Soll/Ist“** mit der Abfahrtsverspätung dort.

Die Spalte **„Ist-Quelle Ankunft“** zeigt, worauf die Ist-Zeit beruht:
- *gemeldet (Ist)*: die DB hat die Ankunft als tatsächlich erfolgt gemeldet (`timeType REAL`)
- *Prognose*: letzte Prognose, eine Ist-Meldung kam nicht
- *keine Echtzeit*: nur der Fahrplan war bekannt

## Was archiviert wird (Nachweis)

Alles liegt im Datenverzeichnis (`RB31_DATA`, Standard `~/rb31-data`):

- `rb31.sqlite`: Tabelle `events` mit dem letzten Stand je Halt, `history` mit **jeder**
  Änderung samt Zeitpunkt und Verweis auf die Rohdatei, `polls` mit jeder Abfrage,
  auch den fehlgeschlagenen. Lücken in der Erfassung sind damit sichtbar.
- `raw/JJJJ-MM/JJJJ-MM-TT/*.json.gz`: die RB31-Einträge **unverändert aus der API-Antwort**,
  zusammen mit der Anfrage, dem `Date`-Header des DB-Servers und den zugehörigen
  Meldungstexten. Eine neue Datei entsteht nur, wenn sich etwas geändert hat.
  Mit `RB31_RAW_FULL=1` werden zusätzlich die kompletten Antworten gespeichert.
- `raw/MANIFEST.sha256`: SHA-256 jeder Rohdatei mit Zeitstempel, wird nur fortgeschrieben.
  Für einen stärkeren Nachweis das Manifest z. B. monatlich per Mail an dich selbst schicken
  oder mit einem Zeitstempeldienst (RFC 3161, z. B. freetsa.org) signieren lassen.

Sichere das Datenverzeichnis zusätzlich auf einem anderen Gerät (z. B. per rsync aufs NAS).

## Grenzen

- Fahrten Duisburg–Moers (ohne Xanten) werden bewusst ignoriert.
- Bei Ersatzverkehr mit Bus wird keine Verspätung gewertet. Die Fahrt zählt als „Ersatzverkehr“.
- Die API liefert Daten höchstens 30 Tage rückwirkend. Längere Ausfälle des Trackers lassen
  sich also nicht nachholen.
- Für Fahrgastrechte-Anträge bleibt der eigene Beleg (Ticket, ggf. Screenshot) maßgeblich;
  das Archiv belegt die Lage über einen längeren Zeitraum.

`
