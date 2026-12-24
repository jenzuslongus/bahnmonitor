#!/usr/bin/env python3
"""
Niederrhein-Bahnmonitor, Tracker: protokolliert Verspätungen und Ausfälle einer
Regionalzuglinie zwischen zwei Endbahnhöfen (z. B. RB31 Xanten <-> Duisburg Hbf,
RE10 Kleve <-> Düsseldorf Hbf) über die DB-API „OpenBoards“ (RIS, DB InfraGO).

Aufruf: bahnmonitor.py --linie rb31 <befehl>   (oder Umgebungsvariable BM_LINIE)
Die Linien stehen in tracker/linien/<id>.json.

Befehle:
  test                       Verbindung prüfen: zeigt die nächsten Fahrten ab Endbahnhof A
  poll                       Einmal abfragen (per systemd-Timer/cron alle 5 Min.)
  export [--von] [--bis] [--out]   Fahrten als CSV (Semikolon, Excel-tauglich)
  daten --out DIR            Maschinenlesbarer Export für die Auswertung in R
                             (fahrten.csv, halte.csv, gruende.csv, strecke.csv, meta.json)
  bericht [--von] [--bis]    Zusammenfassung (Pünktlichkeit, Ausfälle)
  pruefen                    Prüfsummen des Rohdatenarchivs verifizieren

Konfiguration über Umgebungsvariablen (z. B. in ~/.config/bahnmonitor.env):
  DB_CLIENT_ID, DB_API_KEY   Zugangsdaten der Anwendung im DB API Marketplace
  BM_DATEN                   Basis der Datenverzeichnisse (Standard: ~/bahnmonitor-daten);
                             jede Linie bekommt ein eigenes Unterverzeichnis (…/rb31, …/re10)
  BM_ZWISCHENHALTE=0         Tafeln der Zwischenhalte nicht abfragen
  BM_RAW_FULL=1              zusätzlich komplette API-Antworten archivieren (viel Platz)
Nur Python-Standardbibliothek, Python >= 3.9.
"""
import argparse
import csv
import datetime as dt
import gzip
import hashlib
import json
import os
import re
import sqlite3
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path
from zoneinfo import ZoneInfo

TZ = ZoneInfo("Europe/Berlin")
BASE = "https://apis.deutschebahn.com/db-api-marketplace/apis/open-boards/v1"
LINIEN_DIR = Path(__file__).resolve().parent / "linien"
DATEN_BASIS = Path(os.environ.get("BM_DATEN", Path.home() / "bahnmonitor-daten"))
LOOKBACK = dt.timedelta(hours=4)      # Fenster rückwärts: fängt Endstände und Lücken ab
LOOKAHEAD = dt.timedelta(hours=1)
VIA_ENABLED = os.environ.get("BM_ZWISCHENHALTE", "1") != "0"
TAGESWECHSEL = dt.timedelta(hours=3)  # Betriebstag wechselt um 3 Uhr, nicht um Mitternacht
FINAL_AFTER = dt.timedelta(hours=3)   # Fahrt gilt 3 h nach Soll-Ankunft als abgeschlossen
RAW_FULL = os.environ.get("BM_RAW_FULL") == "1"

# Werte der gewählten Linie (setze_linie)
LINIE = {}
A = B = None                          # Tafel-Schlüssel der Endbahnhöfe, z. B. "XAN" / "DU"
STATIONS = {}
LINE_NAMES = set()                    # normalisiert (ohne Leerzeichen, Großbuchstaben)
CHUNK = {}
DATA = None


def lade_linie(lid):
    p = LINIEN_DIR / f"{lid}.json"
    if not p.exists():
        bekannt = ", ".join(sorted(x.stem for x in LINIEN_DIR.glob("*.json")))
        sys.exit(f"Unbekannte Linie {lid!r}. Bekannt: {bekannt}")
    return json.loads(p.read_text(encoding="utf-8"))


def setze_linie(cfg, daten=None):
    """Stellt alle linienabhängigen Werte ein. cfg: Inhalt von linien/<id>.json."""
    global LINIE, A, B, STATIONS, LINE_NAMES, CHUNK, DATA
    LINIE = cfg
    A, B = cfg["a"]["key"], cfg["b"]["key"]
    STATIONS = {A: cfg["a"]["station"], B: cfg["b"]["station"]}
    LINE_NAMES = {norm(cfg["linie"])}
    CHUNK = {A: dt.timedelta(minutes=cfg["a"].get("fenster_min", 300)),
             B: dt.timedelta(minutes=cfg["b"].get("fenster_min", 30)),   # große Bahnhöfe: kleine Fenster
             "END": dt.timedelta(hours=1),    # tatsächlicher Endbahnhof bei vorzeitigem Ende
             "START": dt.timedelta(hours=1),  # tatsächlicher Startbahnhof bei spätem Beginn
             "VIA": dt.timedelta(hours=5)}    # Zwischenhalte (werden bei Kürzung geteilt)
    DATA = Path(daten) if daten else DATEN_BASIS / cfg["id"]


def richtung_text(hin):
    a, b = LINIE["a"]["name"], LINIE["b"]["name"]
    return f"{a} → {b}" if hin else f"{b} → {a}"


# ---------------------------------------------------------------- Hilfen
def now():
    return dt.datetime.now(TZ)


def iso(s):
    return dt.datetime.fromisoformat(s.replace("Z", "+00:00")).astimezone(TZ) if s else None


def local(s):
    """API-Zeit -> lokale ISO-Zeit (Minutengenau)."""
    return iso(s).isoformat(timespec="minutes") if s else None


def minutes(a, b):
    if not a or not b:
        return None
    return int(round((iso(b) - iso(a)).total_seconds() / 60))


def norm(s):
    return re.sub(r"\s+", "", s or "").upper()


def is_linie(entry):
    t = entry.get("transport", {})
    line = norm((t.get("line") or {}).get("name"))
    cat = norm(t.get("category"))
    if line in LINE_NAMES or (cat + line) in LINE_NAMES:
        return True
    return any(norm(t.get("journeyDescription")).startswith(n) and
               not norm(t.get("journeyDescription"))[len(n):len(n) + 1].isdigit()
               for n in LINE_NAMES)


def trip_key(entry):
    """Gleicher Schlüssel an allen Halten derselben Fahrt."""
    ji = entry["journeyInfo"]
    return f"{ji.get('headerJourneyNumber')}@{ji.get('scheduledStartTime')}"


# ---------------------------------------------------------------- Datenbank
SCHEMA = """
CREATE TABLE IF NOT EXISTS events (
  trip_key TEXT, station TEXT, kind TEXT,          -- kind: dp (Abfahrt) / ar (Ankunft)
  journey_id TEXT, category TEXT, train_no TEXT, line TEXT, description TEXT,
  planned TEXT, actual TEXT, time_type TEXT,        -- time_type: SCHEDULE / PREVIEW / REAL
  cancelled INTEGER, additional INTEGER, journey_cancelled INTEGER,
  origin TEXT, destination TEXT, destination_cancelled INTEGER, differing_destination TEXT,
  replacement TEXT, replaced_by TEXT, reasons TEXT,
  first_seen TEXT, last_seen TEXT,
  PRIMARY KEY (trip_key, station, kind)
);
CREATE TABLE IF NOT EXISTS history (                -- jede Änderung (Prüfpfad)
  ts TEXT, trip_key TEXT, station TEXT, kind TEXT,
  actual TEXT, time_type TEXT, cancelled INTEGER, destination_cancelled INTEGER,
  replacement TEXT, raw_file TEXT
);
CREATE TABLE IF NOT EXISTS stops (eva TEXT PRIMARY KEY, name TEXT);
CREATE TABLE IF NOT EXISTS raw_last (name TEXT PRIMARY KEY, sha256 TEXT);
CREATE TABLE IF NOT EXISTS polls (ts TEXT, ok INTEGER, info TEXT);
CREATE TABLE IF NOT EXISTS route (eva TEXT PRIMARY KEY, name TEXT, pos INTEGER, updated TEXT);
"""


def db():
    DATA.mkdir(parents=True, exist_ok=True)
    con = sqlite3.connect(DATA / f"{LINIE['id']}.sqlite")
    con.row_factory = sqlite3.Row
    con.executescript(SCHEMA)
    cols = {r[1] for r in con.execute("PRAGMA table_info(events)")}
    if "stop_eva" not in cols:   # Erweiterung: Haltestelle des Ereignisses (für End-/Startbahnhöfe)
        con.execute("ALTER TABLE events ADD COLUMN stop_eva TEXT")
    if "differing_origin" not in cols:
        con.execute("ALTER TABLE events ADD COLUMN differing_origin TEXT")
    return con


# ---------------------------------------------------------------- Rohdatenarchiv
def archive_raw(con, name, payload, dedupe_part=None):
    """Speichert gz-komprimiert, nur wenn sich der Inhalt geändert hat.
    Jede Datei wird mit SHA-256 im Manifest (nur Anhängen) verbucht."""
    body = payload if isinstance(payload, bytes) else \
        json.dumps(payload, ensure_ascii=False, indent=1, sort_keys=True).encode()
    key_bytes = body if dedupe_part is None else \
        json.dumps(dedupe_part, ensure_ascii=False, sort_keys=True).encode()
    key_sha = hashlib.sha256(key_bytes).hexdigest()
    row = con.execute("SELECT sha256 FROM raw_last WHERE name=?", (name,)).fetchone()
    if row and row["sha256"] == key_sha:
        return None
    t = now()
    folder = DATA / "raw" / t.strftime("%Y-%m") / t.strftime("%Y-%m-%d")
    folder.mkdir(parents=True, exist_ok=True)
    fname = folder / f"{t.strftime('%H%M%S')}_{name}.json.gz"
    with gzip.open(fname, "wb") as f:
        f.write(body)
    rel = str(fname.relative_to(DATA))
    sha = hashlib.sha256(body).hexdigest()
    with open(DATA / "raw" / "MANIFEST.sha256", "a", encoding="utf-8") as m:
        m.write(f"{sha}  {rel}  {t.isoformat(timespec='seconds')}\n")
    con.execute("INSERT OR REPLACE INTO raw_last VALUES (?,?)", (name, key_sha))
    return rel


# ---------------------------------------------------------------- API
def station_request(spec):
    kind, _, val = spec.partition(":")
    sel = {"stada": val} if kind == "stada" else {"evaNumbers": [val]}
    sel["boardConfigurations"] = ["NONE"]
    return sel


def api_post(endpoint, body):
    cid, key = os.environ.get("DB_CLIENT_ID"), os.environ.get("DB_API_KEY")
    if not cid or not key:
        sys.exit("DB_CLIENT_ID und DB_API_KEY sind nicht gesetzt.")
    req = urllib.request.Request(
        f"{BASE}/{endpoint}", data=json.dumps(body).encode(), method="POST",
        headers={"DB-Client-ID": cid, "DB-Api-Key": key,
                 "Content-Type": "application/json",
                 "Accept": "application/vnd.de.db.ris+json, application/json"})
    for attempt in range(3):
        try:
            with urllib.request.urlopen(req, timeout=30) as r:
                raw = r.read()
                return json.loads(raw), raw, r.headers.get("Date")
        except urllib.error.HTTPError as e:
            if e.code in (429, 500, 502, 503, 504) and attempt < 2:
                time.sleep(3 * (attempt + 1))
                continue
            detail = e.read().decode(errors="replace")[:500]
            raise RuntimeError(f"HTTP {e.code} bei {endpoint}: {detail}") from None
        except urllib.error.URLError:
            if attempt < 2:
                time.sleep(5)
                continue
            raise


def fetch_board(endpoint, spec, start, end, out):
    """Holt eine Tafel; teilt das Zeitfenster, falls die API kürzt.
    spec: 'stada:<nr>' oder 'eva:<nr>'."""
    body = {
        "stopPlaceOrStation": station_request(spec),
        "timeWindow": {"timeStart": start.isoformat(timespec="seconds"),
                       "timeEnd": end.isoformat(timespec="seconds")},
        "transportTypes": ["REGIONAL_TRAIN"],
        "maxEntriesPerTransportType": 50,
        "maxViaStops": 50,
        "languages": ["deu"],
        "sortBy": "TIME_SCHEDULE",
    }
    data, raw, http_date = api_post(endpoint, body)
    truncated = "REGIONAL_TRAIN" in (data.get("meta") or {}).get("truncatedTransportTypes", [])
    if truncated and end - start > dt.timedelta(minutes=10):
        mid = start + (end - start) / 2
        fetch_board(endpoint, spec, start, mid, out)
        fetch_board(endpoint, spec, mid, end, out)
        return
    out.append({"request": body, "http_date": http_date, "data": data, "raw": raw,
                "truncated": truncated})
    time.sleep(0.25)   # zwei Linien parallel bleiben unter 10 Anfragen/s


def message_texts(data):
    """Nachrichten-ID -> lesbarer Text (Gründe, Störungen, Hinweise)."""
    msgs = data.get("messages") or {}
    out = {}
    for m in msgs.get("risCauseCodes", []):
        txt = next((d["text"] for d in m.get("descriptions", []) if d.get("language") == "deu"), "")
        out[m["messageID"]] = f"[{m.get('code')}] {txt}".strip()
    for m in msgs.get("disruptions", []):
        d = next(iter(m.get("descriptions", [])), {})
        out[m["messageID"]] = f"Störung: {d.get('textShort') or d.get('text', '')}"[:300]
    for m in msgs.get("notes", []):
        d = next(iter(m.get("descriptions", [])), {})
        out[m["messageID"]] = f"Hinweis: {d.get('textShort') or d.get('text', '')}"[:300]
    return out


# ---------------------------------------------------------------- Verarbeitung
def ingest(con, station, kind, responses, only_keys=None, archive_name=None):
    t = now().isoformat(timespec="seconds")
    entries, msgs_used, stops_used = {}, {}, {}
    for r in responses:
        data = r["data"]
        texts = message_texts(data)
        for sp in data.get("stopPlaces", []):
            name = next((n["name"] for n in sp.get("localizedNames", [])), sp["evaNumber"])
            con.execute("INSERT OR REPLACE INTO stops VALUES (?,?)", (sp["evaNumber"], name))
            stops_used[sp["evaNumber"]] = name
        for e in data.get("departures" if kind == "dp" else "arrivals", []):
            if not is_linie(e) or (only_keys is not None and trip_key(e) not in only_keys):
                continue
            e = dict(e)
            e["_reasons"] = [texts[i] for i in e.get("messages", []) if i in texts]
            for i in e.get("messages", []):
                if i in texts:
                    msgs_used[i] = texts[i]
            entries[trip_key(e)] = e

    # Nachweis: nur die Einträge der Linie, unverändert aus der API, mit Abrufzeit
    snapshot = {
        "abgerufen": t,
        "http_date": [r["http_date"] for r in responses],
        "station": station, "art": "Abfahrten" if kind == "dp" else "Ankünfte",
        "anfragen": [r["request"] for r in responses],
        "eintraege": list(entries.values()),
        "nachrichten": msgs_used,
        "haltestellen": stops_used,
    }
    if station == A and kind == "dp":
        learn_route(con, entries.values(), stops_used, t)
    raw_file = archive_raw(con, archive_name or f"{kind}_{station}", snapshot,
                           dedupe_part=[snapshot["eintraege"]])
    if RAW_FULL:
        for i, r in enumerate(responses):
            archive_raw(con, f"full_{archive_name or kind + '_' + station}_{i}", r["raw"])

    for key, e in entries.items():
        tr, ji = e["transport"], e["journeyInfo"]
        rec = dict(
            journey_id=e.get("journeyId"), category=tr.get("category"),
            train_no=str(tr.get("journeyNumber")), line=(tr.get("line") or {}).get("name"),
            description=tr.get("journeyDescription"),
            planned=local(e.get("timeSchedule")), actual=local(e.get("time")),
            time_type=e.get("timeType"),
            cancelled=int(bool(e.get("cancelled"))), additional=int(bool(e.get("additional"))),
            journey_cancelled=int(bool(ji.get("journeyCancelled"))),
            origin=(ji.get("origin") or {}).get("evaNumber"),
            destination=(ji.get("destination") or {}).get("evaNumber"),
            destination_cancelled=int(bool((ji.get("destination") or {}).get("cancelled"))),
            differing_destination=(ji.get("differingDestination") or {}).get("evaNumber"),
            differing_origin=(ji.get("differingOrigin") or {}).get("evaNumber"),
            replacement=(tr.get("replacementTransport") or {}).get("realType"),
            replaced_by=", ".join(x.get("journeyDescription", "") for x in e.get("replacedBy", [])) or None,
            reasons=" | ".join(dict.fromkeys(e["_reasons"])) or None,
            stop_eva=e.get("evaNumber"),
        )
        old = con.execute("SELECT * FROM events WHERE trip_key=? AND station=? AND kind=?",
                          (key, station, kind)).fetchone()
        watch = ("actual", "time_type", "cancelled", "destination_cancelled", "replacement")
        if old is None or any(old[k] != rec[k] for k in watch):
            con.execute("INSERT INTO history VALUES (?,?,?,?,?,?,?,?,?,?)",
                        (t, key, station, kind, rec["actual"], rec["time_type"], rec["cancelled"],
                         rec["destination_cancelled"], rec["replacement"], raw_file))
        if old is not None and old["reasons"]:   # Gründe nicht verlieren, wenn sie später wegfallen
            merged = old["reasons"].split(" | ") + (rec["reasons"] or "").split(" | ")
            rec["reasons"] = " | ".join(dict.fromkeys(filter(None, merged)))
        cols = ", ".join(rec)
        con.execute(
            f"""INSERT INTO events (trip_key, station, kind, {cols}, first_seen, last_seen)
                VALUES (?,?,?,{','.join('?' * len(rec))},?,?)
                ON CONFLICT(trip_key, station, kind) DO UPDATE SET
                {', '.join(f'{k}=excluded.{k}' for k in rec)}, last_seen=excluded.last_seen""",
            (key, station, kind, *rec.values(), t, t))
    return len(entries)


def learn_route(con, entries, names, t):
    """Reihenfolge der Halte A -> B aus einer vollständigen, planmäßigen
    Abfahrt in A übernehmen (Via-Liste der API)."""
    b_kind, _, b_eva = STATIONS[B].partition(":")
    for e in entries:
        ji, tr = e["journeyInfo"], e["transport"]
        dest = (ji.get("destination") or {}).get("evaNumber")
        via = [v for v in tr.get("via", []) if not v.get("additional")]
        if (b_kind == "eva" and dest != b_eva) or ji.get("journeyCancelled") or e.get("cancelled") \
                or ji.get("differingDestination") or len(via) < 2:
            continue
        evas = [e["evaNumber"]] + [v["evaNumber"] for v in via if v["evaNumber"] != dest] + [dest]
        con.execute("DELETE FROM route")
        for pos, eva in enumerate(evas):
            con.execute("INSERT INTO route VALUES (?,?,?,?)", (eva, names.get(eva, eva), pos, t))
        return


def poll_via(con, n):
    """Abfahrten an den Zwischenhalten (bei der RB31 z. B. Alpen, Rheinberg, Moers)."""
    rows = con.execute("SELECT eva FROM route ORDER BY pos").fetchall()
    evas = [r["eva"] for r in rows][1:-1]   # ohne die Endbahnhöfe
    info = []
    for eva in evas:
        responses = []
        start = n - LOOKBACK
        while start < n + LOOKAHEAD:
            end = min(start + CHUNK["VIA"], n + LOOKAHEAD)
            fetch_board("departures", f"eva:{eva}", start, end, responses)
            start = end
        k = ingest(con, f"VIA:{eva}", "dp", responses, archive_name=f"dp_VIA_{eva}")
        info.append(f"dp VIA {eva}: {k}")
    return info


def cmd_poll(_args):
    con = db()
    info = []
    try:
        n = now().replace(second=0, microsecond=0)
        for station in STATIONS:
            for kind, endpoint in (("dp", "departures"), ("ar", "arrivals")):
                responses = []
                start = n - LOOKBACK
                while start < n + LOOKAHEAD:
                    end = min(start + CHUNK[station], n + LOOKAHEAD)
                    fetch_board(endpoint, STATIONS[station], start, end, responses)
                    start = end
                k = ingest(con, station, kind, responses)
                trunc = sum(r["truncated"] for r in responses)
                info.append(f"{kind} {station}: {k}" + (f" (GEKÜRZT x{trunc})" if trunc else ""))
        info += poll_substitute_stations(con, n, "differing_destination", "END", "ar", "arrivals")
        info += poll_substitute_stations(con, n, "differing_origin", "START", "dp", "departures")
        if VIA_ENABLED:
            info += poll_via(con, n)
        con.execute("INSERT INTO polls VALUES (?,?,?)",
                    (now().isoformat(timespec="seconds"), 1, "; ".join(info)))
        con.commit()
    except Exception as e:  # Fehler protokollieren, damit Lücken nachweisbar sind
        con.rollback()
        con.execute("INSERT INTO polls VALUES (?,?,?)",
                    (now().isoformat(timespec="seconds"), 0, repr(e)[:500]))
        con.commit()
        raise


def poll_substitute_stations(con, n, field, label, kind, endpoint):
    """Endet ein Zug vorzeitig (field=differing_destination) oder beginnt er später
    (field=differing_origin), wird die Tafel dieses Bahnhofs abgefragt und die
    Ankunft/Abfahrt dort als Ereignis 'END'/'START' gespeichert."""
    since = (n - dt.timedelta(minutes=30)).isoformat(timespec="seconds")
    rows = con.execute(
        f"""SELECT DISTINCT trip_key, {field} AS eva FROM events
            WHERE {field} IS NOT NULL AND station IN (?, ?)
              AND last_seen >= ?""", (A, B, since)).fetchall()
    by_eva = {}
    for r in rows:
        by_eva.setdefault(r["eva"], set()).add(r["trip_key"])
    info = []
    for eva, keys in by_eva.items():
        responses = []
        start = n - LOOKBACK
        while start < n + LOOKAHEAD:
            end = min(start + CHUNK[label], n + LOOKAHEAD)
            fetch_board(endpoint, f"eva:{eva}", start, end, responses)
            start = end
        k = ingest(con, label, kind, responses, only_keys=keys, archive_name=f"{kind}_{label}_{eva}")
        info.append(f"{kind} {label} {eva}: {k}")
    return info


def cmd_test(_args):
    n = now()
    out = []
    fetch_board("departures", STATIONS[A], n, n + dt.timedelta(hours=3), out)
    print(f"Linie {LINIE['linie']}, Abfahrten {LINIE['a']['name']}, nächste 3 Stunden")
    data = out[0]["data"]
    print("Angefragte Haltestellen:", (data.get("meta") or {}).get("consideredStopPlaces"))
    names = {sp["evaNumber"]: next((x["name"] for x in sp.get("localizedNames", [])), "")
             for sp in data.get("stopPlaces", [])}
    for e in data.get("departures", []):
        tr = e["transport"]
        dest = names.get((e["journeyInfo"].get("destination") or {}).get("evaNumber"), "?")
        print(f"{local(e['timeSchedule'])[11:16]}  {e['timeType']:<8} "
              f"Linie={(tr.get('line') or {}).get('name')!r:<8} {tr.get('journeyDescription')!r:<22} "
              f"-> {dest:<20} {LINIE['linie'] + ' erkannt' if is_linie(e) else ''}")


# ---------------------------------------------------------------- Auswertung
IST_QUELLE = {"REAL": "gemeldet (Ist)", "PREVIEW": "Prognose", "SCHEDULE": "keine Echtzeit"}


def zugname(e):
    """z. B. 'RB31 (75371)' – die Zugnummer gehört in den Nachweis."""
    name = e["description"] or f"{e['category']} {e['line'] or ''}".strip()
    no = e["train_no"]
    return name if not no or no in name else f"{name} ({no})"


def erster_zwischenhalt(ev):
    """Erster Zwischenhalt mit nicht ausgefallener Abfahrt (aus den Tafeln der Zwischenhalte)."""
    kand = sorted((r["planned"], st[4:], r) for (st, k), r in ev.items()
                  if st.startswith("VIA:") and k == "dp" and r["planned"]
                  and not (r["cancelled"] or r["journey_cancelled"]))
    return (kand[0][1], kand[0][2]) if kand else (None, None)


def betriebstag(key, ersatz):
    """Betriebstag einer Fahrt: Kalendertag der planmäßigen Abfahrt am Startbahnhof, wobei
    Fahrten vor 3 Uhr noch zum Vortag zählen (ein Zug um 00:08 gehört zum Abend davor).
    key: Fahrt-Schlüssel "<Zugnr>@<Soll-Startzeit>", ersatz: Soll-Zeit, falls die Startzeit fehlt."""
    try:
        start = iso(key.partition("@")[2])
    except ValueError:
        start = None
    return ((start or iso(ersatz)) - TAGESWECHSEL).date().isoformat()


def trips(con, von=None, bis=None):
    stops = {r["eva"]: r["name"] for r in con.execute("SELECT * FROM stops")}
    by = {}
    for r in con.execute("SELECT * FROM events"):
        by.setdefault(r["trip_key"], {})[(r["station"], r["kind"])] = r
    out, t_now = [], now()
    for key, ev in by.items():
        if (A, "dp") in ev:
            hin, o, d = True, ev.get((A, "dp")), ev.get((B, "ar"))
        elif (A, "ar") in ev:
            hin, o, d = False, ev.get((B, "dp")), ev.get((A, "ar"))
        else:
            continue  # Fahrt berührt Endbahnhof A nicht (z. B. Verstärker nur bis Moers)
        richtung = richtung_text(hin)
        ref = (o or d)["planned"]
        day = betriebstag(key, ref)
        if (von and day < von) or (bis and day > bis):
            continue
        any_ev = o or d
        sev = any_ev["replacement"] not in (None, "REGIONAL_TRAIN")
        o_c = bool(o and (o["cancelled"] or o["journey_cancelled"]))
        # tatsächlicher Startbahnhof bei spätem Beginn: Angabe der DB, sonst erster bediente Zwischenhalt
        start_eva, via_ab = None, None
        if o_c:
            start_eva = (o and o["differing_origin"]) or (d and d["differing_origin"])
            if not start_eva:
                start_eva, via_ab = erster_zwischenhalt(ev)
        d_c = bool(d and (d["cancelled"] or d["journey_cancelled"]))
        if sev:
            status = f"Ersatzverkehr ({any_ev['replacement'].title()})"
        elif any_ev["journey_cancelled"] or (o_c and d_c):
            status = "ausgefallen"
        elif o is None or d is None:
            # Zielhalt liegt noch außerhalb des Abfragefensters -> nicht als Lücke werten
            soll = (o or d)["planned"]
            status = "ausstehend" if t_now < iso(soll) + FINAL_AFTER else "unvollständig (Halt nicht erfasst)"
        elif not d_c and not o_c and iso(d["actual"] or d["planned"]) > t_now:
            # Ankunft (laut Prognose) liegt noch in der Zukunft. Steht ein Teilausfall
            # schon fest (Start oder Ziel fällt aus), bleibt es beim Teilausfall.
            status = "ausstehend"
        elif d_c:
            ende = stops.get(d["differing_destination"] or "", "")
            status = "Teilausfall – Ziel nicht erreicht" + (f" (endet {ende})" if ende else "")
        elif o_c:
            beginn = stops.get(start_eva or "", "")
            status = "Teilausfall – nicht ab Startbahnhof, Ziel erreicht" + (f" (beginnt {beginn})" if beginn else "")
        else:
            status = "angekommen"
        # noch nicht abgefahren? (bei spätem Beginn zählt die Abfahrt am tatsächlichen Startbahnhof)
        ab_ev = o if (o and not o_c) else (ev.get(("START", "dp")) or via_ab)
        if status == "ausstehend" and ab_ev and not ab_ev["cancelled"] \
                and iso(ab_ev["actual"] or ab_ev["planned"]) > t_now:
            status = "geplant"
        dep_delay = minutes(o["planned"], o["actual"]) if o and not o_c else None
        arr_delay = minutes(d["planned"], d["actual"]) if d and not d_c else None
        if sev:   # Bus statt Zug: nicht als pünktliche Zugankunft werten
            dep_delay = arr_delay = None
        # Ankunft am tatsächlichen Endbahnhof bei vorzeitigem Ende
        e_ev = ev.get(("END", "ar")) if d_c and not sev else None
        e_c = bool(e_ev and e_ev["cancelled"])
        end_delay = minutes(e_ev["planned"], e_ev["actual"]) if e_ev and not e_c else None
        # Abfahrt am tatsächlichen Startbahnhof bei spätem Beginn
        s_ev = (ev.get(("START", "dp")) or via_ab) if o_c and not sev else None
        s_c = bool(s_ev and s_ev["cancelled"])
        start_delay = minutes(s_ev["planned"], s_ev["actual"]) if s_ev and not s_c else None
        plan_arr = d["planned"] if d else None
        final = bool(plan_arr) and t_now > iso(plan_arr) + FINAL_AFTER
        parts = [p for x in (o, d) if x and x["reasons"] for p in x["reasons"].split(" | ")]
        reasons = " | ".join(dict.fromkeys(parts))
        if sev:
            code = "ersatzverkehr"
        elif status == "ausgefallen":
            code = "ausgefallen"
        elif status == "geplant":
            code = "geplant"
        elif status.startswith("ausstehend"):
            code = "ausstehend"
        elif status.startswith("unvollständig"):
            code = "unvollstaendig"
        elif status.startswith("Teilausfall – Ziel"):
            code = "teilausfall_ziel"
        elif status.startswith("Teilausfall – nicht ab"):
            code = "teilausfall_start"
        else:
            code = "angekommen"
        machine = {
            "trip_key": key, "datum": day,
            "richtung": "hin" if hin else "rueck",
            "zugnr": any_ev["train_no"],
            "soll_ab": o["planned"] if o else None, "ist_ab": None if (not o or o_c) else o["actual"],
            "versp_ab": dep_delay,
            "quelle_ab": (o["time_type"] if o and not o_c else None),
            "soll_an": d["planned"] if d else None, "ist_an": None if (not d or d_c) else d["actual"],
            "versp_an": arr_delay,
            "quelle_an": (d["time_type"] if d and not d_c else None),
            "status": code,
            "endete_in": stops.get(d["differing_destination"] or "") if d_c and d else None,
            "ende_soll": e_ev["planned"] if e_ev else None,
            "ende_ist": e_ev["actual"] if e_ev and not e_c else None,
            "versp_ende": end_delay,
            "startete_in": stops.get(start_eva or "", start_eva) if o_c and o else None,
            "start_soll": s_ev["planned"] if s_ev else None,
            "start_ist": s_ev["actual"] if s_ev and not s_c else None,
            "versp_start": start_delay,
            "abgeschlossen": int(final),
        }
        out.append({
            "_m": machine,
            "Betriebstag": day,
            "Datum": ref[:10],   # Kalendertag der Soll-Abfahrt (ohne Abfahrt: der Soll-Ankunft)
            "Richtung": richtung,
            "Zug": zugname(any_ev),
            "Abfahrt Soll": o["planned"][11:16] if o else "",
            "Abfahrt Ist": ("ausgefallen" if o_c else (o["actual"] or "")[11:16]) if o else "",
            "Abfahrt Verspätung (Min)": "" if dep_delay is None else dep_delay,
            "Ist-Quelle Abfahrt": IST_QUELLE.get(o["time_type"], o["time_type"] or "") if o and not o_c else "",
            "Ankunft Soll": d["planned"][11:16] if d else "",
            "Ankunft Ist": ("ausgefallen" if d_c else (d["actual"] or "")[11:16]) if d else "",
            "Ankunft Verspätung (Min)": "" if arr_delay is None else arr_delay,
            "Ist-Quelle Ankunft": IST_QUELLE.get(d["time_type"], d["time_type"] or "") if d and not d_c else "",
            "Status": status,
            "Startete in": stops.get(start_eva or "", start_eva or "") if o_c and o else "",
            "Abfahrt dort Soll": s_ev["planned"][11:16] if s_ev else "",
            "Abfahrt dort Ist": ("ausgefallen" if s_c else (s_ev["actual"] or "")[11:16]) if s_ev else "",
            "Abfahrtsverspätung dort (Min)": "" if start_delay is None else start_delay,
            "Endete in": stops.get(d["differing_destination"] or "", d["differing_destination"] or "") if d_c and d else "",
            "Ankunft dort Soll": e_ev["planned"][11:16] if e_ev else "",
            "Ankunft dort Ist": ("ausgefallen" if e_c else (e_ev["actual"] or "")[11:16]) if e_ev else "",
            "Verspätung dort (Min)": "" if end_delay is None else end_delay,
            "Ist-Quelle dort": IST_QUELLE.get(e_ev["time_type"], e_ev["time_type"] or "") if e_ev and not e_c else "",
            "Ersatz durch": (o["replaced_by"] or "") if o else "",
            "Gründe / Meldungen": reasons,
            "Abgeschlossen": "ja" if final else "nein",
            "Fahrt-Schlüssel": key,
        })
    # nach vollständigem Zeitpunkt sortieren, damit Fahrten nach Mitternacht am Ende ihres Tages stehen
    out.sort(key=lambda x: (x["Betriebstag"], x["_m"]["soll_ab"] or x["_m"]["soll_an"]))
    return out


def cmd_export(args):
    data = [{k: v for k, v in t.items() if k != "_m"} for t in trips(db(), args.von, args.bis)]
    out = args.out or f"{LINIE['id']}_{args.von or 'alle'}_{args.bis or 'heute'}.csv"
    with open(out, "w", newline="", encoding="utf-8-sig") as f:
        w = csv.DictWriter(f, fieldnames=list(data[0].keys()) if data else ["Betriebstag"], delimiter=";")
        w.writeheader()
        w.writerows(data)
    print(f"{len(data)} Fahrten -> {out}")


def cmd_bericht(args):
    con = db()
    data = [t for t in trips(con, args.von, args.bis) if t["Abgeschlossen"] == "ja"]
    if not data:
        print("Keine abgeschlossenen Fahrten im Zeitraum.")
        return

    def stats(rows, title):
        n = len(rows)
        ausfall = sum(r["Status"] == "ausgefallen" for r in rows)
        sev = sum(r["Status"].startswith("Ersatzverkehr") for r in rows)
        teil = sum(r["Status"].startswith("Teilausfall – Ziel") for r in rows)
        d = [int(r["Ankunft Verspätung (Min)"]) for r in rows if r["Ankunft Verspätung (Min)"] != ""]
        print(f"\n{title}")
        print(f"  Fahrten geplant:            {n}")
        print(f"  ausgefallen:                {ausfall} ({ausfall/n:.1%})")
        print(f"  Ersatzverkehr:              {sev} ({sev/n:.1%})")
        print(f"  Ziel nicht erreicht:        {teil} ({teil/n:.1%})")
        ed = [int(r["Verspätung dort (Min)"]) for r in rows if r["Verspätung dort (Min)"] != ""]
        if ed:
            print(f"    Ø Verspätung am vorzeitigen Endbahnhof: {sum(ed)/len(ed):.1f} Min, max. {max(ed)} Min")
        if d:
            p = sum(x < 6 for x in d)
            print(f"  am Ziel angekommen:         {len(d)}")
            print(f"  pünktlich (< 6 Min):        {p} ({p/len(d):.1%})")
            print(f"  ≥ 6 Min verspätet:          {sum(x >= 6 for x in d)}")
            print(f"  ≥ 20 Min verspätet:         {sum(x >= 20 for x in d)}")
            print(f"  ≥ 60 Min verspätet:         {sum(x >= 60 for x in d)}")
            print(f"  Ø Ankunftsverspätung:       {sum(d)/len(d):.1f} Min, max. {max(d)} Min")

    print(f"{LINIE['linie']} {LINIE['a']['name']} ↔ {LINIE['b']['name']}, "
          f"Betriebstage {data[0]['Betriebstag']} bis {data[-1]['Betriebstag']}")
    stats(data, "Gesamt")
    for r in (richtung_text(True), richtung_text(False)):
        rows = [t for t in data if t["Richtung"] == r]
        if rows:
            stats(rows, r)
    fails = con.execute("SELECT COUNT(*) FROM polls WHERE ok=0").fetchone()[0]
    total = con.execute("SELECT COUNT(*) FROM polls").fetchone()[0]
    print(f"\nAbfragen gesamt: {total}, davon fehlgeschlagen: {fails}")


def cmd_daten(args):
    """Export für die Auswertung (R, Website): UTF-8, Komma, ISO-Zeiten."""
    con = db()
    out = Path(args.out)
    out.mkdir(parents=True, exist_ok=True)
    rows = trips(con, args.von, args.bis)
    fahrten = [r["_m"] for r in rows]

    def write(name, recs, fields):
        with open(out / name, "w", newline="", encoding="utf-8") as f:
            w = csv.DictWriter(f, fieldnames=fields)
            w.writeheader()
            w.writerows(recs)

    if fahrten:
        write("fahrten.csv", fahrten, list(fahrten[0].keys()))
    # Gründe: eine Zeile je Fahrt und Meldung
    gr = []
    for r in rows:
        for part in filter(None, r["Gründe / Meldungen"].split(" | ")):
            m = re.match(r"\[(\w+)\]\s*(.*)", part)
            art = "grund" if m else ("stoerung" if part.startswith("Störung") else "hinweis")
            gr.append({"trip_key": r["_m"]["trip_key"], "art": art,
                       "code": m.group(1) if m else "", "text": m.group(2) if m else part})
    write("gruende.csv", gr, ["trip_key", "art", "code", "text"])
    # Strecke und Halte
    route = [dict(r) for r in con.execute("SELECT pos, eva, name FROM route ORDER BY pos")]
    write("strecke.csv", route, ["pos", "eva", "name"])
    pos = {r["eva"]: r["pos"] for r in route}
    keys = {f["trip_key"] for f in fahrten}
    halte = []
    for e in con.execute("SELECT * FROM events"):
        if e["trip_key"] not in keys:
            continue
        eva = e["stop_eva"]
        halte.append({
            "trip_key": e["trip_key"], "eva": eva, "pos": pos.get(eva, ""),
            "art": "ab" if e["kind"] == "dp" else "an", "quelle_tafel": e["station"].split(":")[0],
            "soll": e["planned"], "ist": None if (e["cancelled"] or e["journey_cancelled"]) else e["actual"],
            "zeitart": e["time_type"], "ausfall": int(bool(e["cancelled"] or e["journey_cancelled"])),
        })
    write("halte.csv", halte, ["trip_key", "eva", "pos", "art", "quelle_tafel", "soll", "ist", "zeitart", "ausfall"])
    stops = [dict(r) for r in con.execute("SELECT eva, name FROM stops")]
    write("haltestellen.csv", stops, ["eva", "name"])
    p = con.execute("SELECT COUNT(*) n, SUM(ok=0) f, MIN(ts) a, MAX(ts) b FROM polls").fetchone()
    man = DATA / "raw" / "MANIFEST.sha256"
    meta = {"linie": {k: LINIE[k] for k in ("id", "linie", "beiname", "betreiber") if k in LINIE}
            | {"a": LINIE["a"]["name"], "b": LINIE["b"]["name"],
               "richtungen": {"hin": richtung_text(True), "rueck": richtung_text(False)}},
            "erzeugt": now().isoformat(timespec="seconds"), "abrufe": p["n"], "abrufe_fehler": p["f"] or 0,
            "erster_abruf": p["a"], "letzter_abruf": p["b"],
            "rohdateien": sum(1 for _ in open(man, encoding="utf-8")) if man.exists() else 0}
    (out / "meta.json").write_text(json.dumps(meta, ensure_ascii=False, indent=1), encoding="utf-8")
    print(f"{len(fahrten)} Fahrten, {len(halte)} Halte -> {out}")


def cmd_pruefen(_args):
    ok = bad = 0
    for line in (DATA / "raw" / "MANIFEST.sha256").read_text(encoding="utf-8").splitlines():
        sha, rel = line.split()[:2]
        with gzip.open(DATA / rel, "rb") as f:
            if hashlib.sha256(f.read()).hexdigest() == sha:
                ok += 1
            else:
                bad += 1
                print("ABWEICHUNG:", rel)
    print(f"{ok} Dateien in Ordnung, {bad} abweichend.")


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--linie", default=os.environ.get("BM_LINIE"),
                   help="Linie aus tracker/linien/ (z. B. rb31, re10); Standard: $BM_LINIE")
    p.add_argument("--daten", help="Datenverzeichnis (Standard: $BM_DATEN/<linie>)")
    sub = p.add_subparsers(dest="cmd", required=True)
    sub.add_parser("test").set_defaults(f=cmd_test)
    sub.add_parser("poll").set_defaults(f=cmd_poll)
    e = sub.add_parser("export"); e.set_defaults(f=cmd_export)
    b = sub.add_parser("bericht"); b.set_defaults(f=cmd_bericht)
    for x in (e, b):
        x.add_argument("--von", help="YYYY-MM-DD")
        x.add_argument("--bis", help="YYYY-MM-DD")
    e.add_argument("--out")
    sub.add_parser("pruefen").set_defaults(f=cmd_pruefen)
    dd = sub.add_parser("daten"); dd.set_defaults(f=cmd_daten)
    dd.add_argument("--out", required=True); dd.add_argument("--von"); dd.add_argument("--bis")
    a = p.parse_args()
    if not a.linie:
        p.error("--linie fehlt (oder BM_LINIE setzen)")
    setze_linie(lade_linie(a.linie), a.daten)
    a.f(a)


if __name__ == "__main__":
    main()
