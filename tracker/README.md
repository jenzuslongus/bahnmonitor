# Tracker (Niederrhein-Bahnmonitor)

Erfasst jede Fahrt einer Linie zwischen ihren beiden Endbahnhöfen in beide Richtungen:
Soll-/Ist-Abfahrt am Start, Soll-/Ist-Ankunft am Ziel, Verspätung in Minuten,
Ausfall, Teilausfall (z. B. „endet in Moers“), Ersatzverkehr mit Bus sowie die
Verspätungsgründe der DB (RIS-Kundengründe, Störungsmeldungen).

Datenquelle ist die API **OpenBoards** der DB InfraGO (DB API Marketplace, Plan „Free“).
Sie umfasst alle Eisenbahnverkehre an einem Bahnhof, also auch die RheinRuhrBahn.

## Linien

Jede Linie ist eine Datei in `linien/`, z. B. `linien/re10.json`:

```json
{
  "id": "re10", "linie": "RE10", "beiname": "Niers-Express", "betreiber": "RheinRuhrBahn",
  "a": {"key": "KLE", "name": "Kleve", "station": "eva:8000205", "fenster_min": 300},
  "b": {"key": "DUS", "name": "Düsseldorf Hbf", "station": "eva:8000085", "fenster_min": 30}
}
```

`station` ist `eva:<nr>` oder `stada:<nr>`. `fenster_min` ist das Zeitfenster je Anfrage; große Bahnhöfe
brauchen kleine Fenster (die API kürzt sonst, der Tracker teilt dann automatisch). `key` ist das Kürzel
in der Datenbank und darf sich nach dem Start nicht mehr ändern. „hin“ heißt immer A → B.

Erfasst werden Fahrten, die Endbahnhof A berühren. Verstärker, die nur einen Teil der Strecke fahren
und A nie erreichen (z. B. Duisburg–Moers), bleiben außen vor.

## Einrichtung

Siehe [README im Hauptverzeichnis](../README.md). Die systemd-Units liegen in `deploy/systemd/`.

Test ohne API-Zugang: `python3 test_simulation.py`. Verbindung prüfen:
`bahnmonitor.py --linie re10 test` (Zugangsdaten aus `~/.config/bahnmonitor.env` vorher exportieren).

## Zwischenhalte

Der Tracker lernt die Reihenfolge der Halte aus den Abfahrten an Endbahnhof A (Tabelle `route`) und fragt
danach auch die Abfahrtstafeln aller Zwischenhalte ab. Das ist meist eine Anfrage je Halt und Lauf.
Abschalten mit `BM_ZWISCHENHALTE=0` in der env-Datei. An Zwischenhalten wird die Abfahrt erfasst.

## Auswerten

```bash
bahnmonitor.py --linie rb31 export --von 2027-01-01 --bis 2027-01-31 --out rb31_jan.csv
bahnmonitor.py --linie rb31 bericht --von 2027-01-01 --bis 2027-01-31
bahnmonitor.py --linie rb31 pruefen        # Rohdaten gegen Prüfsummen verifizieren
bahnmonitor.py --linie rb31 daten --out ~/bahnmonitor-daten/rb31/export   # macht bauen.sh selbst
```

Die CSV ist semikolongetrennt und UTF-8 mit BOM, öffnet also direkt in Excel/LibreOffice.
Eine Fahrt gilt 3 Stunden nach der Soll-Ankunft als abgeschlossen. Der Bericht zählt nur
abgeschlossene Fahrten. „Pünktlich“ heißt im Bericht: weniger als 6 Minuten Verspätung (DB-Definition).

**Betriebstag:** Ein Tag geht von 3 bis 3 Uhr. Eine Fahrt mit Soll-Abfahrt um 00:08 zählt zum Vortag
(`TAGESWECHSEL` in `bahnmonitor.py`). `--von`/`--bis` meinen Betriebstage. In der Export-CSV steht in
„Betriebstag“ dieser Tag und in „Datum“ das Kalenderdatum der Soll-Abfahrt.

Endet ein Zug vorzeitig, fragt der Tracker zusätzlich die Ankunftstafel dieses Bahnhofs ab.
Die Spalten **„Endete in“, „Ankunft dort Soll/Ist“ und „Verspätung dort (Min)“** zeigen dann,
wann der Zug den tatsächlichen Endbahnhof erreicht hat. Das klappt für Fahrten, die beim Abruf
höchstens 4 Stunden zurückliegen. Genauso gibt es für Fahrten, die später beginnen, die Spalten
**„Startete in“ und „Abfahrt dort Soll/Ist“** mit der Abfahrtsverspätung dort. Nennt die DB den
tatsächlichen Startbahnhof nicht, gilt der erste Zwischenhalt mit nicht ausgefallener Abfahrt.

Die Spalte **„Ist-Quelle Ankunft“** zeigt, worauf die Ist-Zeit beruht:
- *gemeldet (Ist)*: die DB hat die Ankunft als tatsächlich erfolgt gemeldet (`timeType REAL`)
- *Prognose*: letzte Prognose, eine Ist-Meldung kam nicht
- *keine Echtzeit*: nur der Fahrplan war bekannt

## Was archiviert wird (Nachweis)

Alles liegt im Datenverzeichnis der Linie (`$BM_DATEN/<linie>`, Standard `~/bahnmonitor-daten/rb31` usw.):

- `<linie>.sqlite`: Tabelle `events` mit dem letzten Stand je Halt, `history` mit **jeder**
  Änderung samt Zeitpunkt und Verweis auf die Rohdatei, `polls` mit jeder Abfrage,
  auch den fehlgeschlagenen. Lücken in der Erfassung sind damit sichtbar.
- `raw/JJJJ-MM/JJJJ-MM-TT/*.json.gz`: die Einträge der Linie **unverändert aus der API-Antwort**,
  zusammen mit der Anfrage, dem `Date`-Header des DB-Servers und den zugehörigen
  Meldungstexten. Eine neue Datei entsteht nur, wenn sich etwas geändert hat.
  Mit `BM_RAW_FULL=1` werden zusätzlich die kompletten Antworten gespeichert.
- `raw/MANIFEST.sha256`: SHA-256 jeder Rohdatei mit Zeitstempel, wird nur fortgeschrieben.
  Für einen stärkeren Nachweis das Manifest z. B. monatlich per Mail an dich selbst schicken
  oder mit einem Zeitstempeldienst (RFC 3161, z. B. freetsa.org) signieren lassen.

Sichere das Datenverzeichnis zusätzlich auf einem anderen Gerät (z. B. per rsync aufs NAS).

## Grenzen

- Fahrten, die Endbahnhof A nicht berühren (z. B. Duisburg–Moers), werden bewusst ignoriert.
- Bei Ersatzverkehr mit Bus wird keine Verspätung gewertet. Die Fahrt zählt als „Ersatzverkehr“.
- Die API liefert Daten höchstens 30 Tage rückwirkend. Längere Ausfälle des Trackers lassen
  sich also nicht nachholen.
- Für Fahrgastrechte-Anträge bleibt der eigene Beleg (Ticket, ggf. Screenshot) maßgeblich;
  das Archiv belegt die Lage über einen längeren Zeitraum.

`
