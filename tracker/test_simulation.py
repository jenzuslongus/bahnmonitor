"""Offline-Test mit nachgebauten OpenBoards-Antworten (kein API-Zugang nötig)."""
import datetime as dt
import json
import os
import sys
import tempfile

os.environ["RB31_DATA"] = os.environ.get("SIM_DIR") or tempfile.mkdtemp()
os.environ["DB_CLIENT_ID"] = os.environ["DB_API_KEY"] = "x"
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import rb31_tracker as T  # noqa: E402

T.time.sleep = lambda s: None
base = T.now().replace(minute=0, second=0, microsecond=0) - dt.timedelta(hours=3)
ts = lambda m: (base + dt.timedelta(minutes=m)).isoformat()
XAN, DU, MOE, ALP, RHB = "8006552", "8000086", "8000644", "8000522", "8000301"
STOPS = [{"evaNumber": e, "localizedNames": [{"language": "deu", "name": n}]}
         for e, n in ((XAN, "Xanten"), (DU, "Duisburg Hbf"), (MOE, "Moers"), (ALP, "Alpen"), (RHB, "Rheinberg (Rheinl)"))]


def ev(kind, eva, no, start_m, sched_m, real_m=None, ttype="SCHEDULE", line="RB31", cat="RB",
       canc=False, jcanc=False, dest=DU, origin=XAN, dest_canc=False, differ=None, repl=None, msgs=(),
       differ_o=None):
    e = {
        f"{'departure' if kind == 'dp' else 'arrival'}Id": "1", "evaNumber": eva,
        "journeyId": f"J{no}", "timeSchedule": ts(sched_m),
        "time": ts(real_m if real_m is not None else sched_m), "timeType": ttype,
        "cancelled": canc, "messages": list(msgs),
        "transport": {"administrationId": "TDRR", "category": cat, "categoryInternal": cat,
                      "journeyDescription": f"{cat} {line[2:] if line else ''} ({no})",
                      "journeyNumber": no, "operationalJourneyNumber": str(no),
                      "type": "REGIONAL_TRAIN", "line": {"name": line}},
        "journeyInfo": {"headerAdministrationId": "TDRR", "headerJourneyNumber": no,
                        "scheduledStartTime": ts(start_m), "journeyCancelled": jcanc, "type": "REGULAR",
                        "origin": {"evaNumber": origin}, "destination": {"evaNumber": dest, "cancelled": dest_canc},
                        "transportAtStart": {}},
    }
    if differ:
        e["journeyInfo"]["differingDestination"] = {"evaNumber": differ}
    if eva == XAN and kind == "dp":
        e["transport"]["via"] = [{"evaNumber": v, "displayPriority": i + 1} for i, v in enumerate((ALP, RHB, MOE))]
    if differ_o:
        e["journeyInfo"]["differingOrigin"] = {"evaNumber": differ_o}
    if repl:
        e["transport"]["replacementTransport"] = {"realType": repl}
    return e


BOARD = {
    ("departures", "XAN"): [
        ev("dp", XAN, 75345, 10, 10, 12, "REAL"),
        ev("dp", XAN, 75347, 70, 70, 71, "REAL", dest_canc=True, differ=MOE),
        ev("dp", XAN, 75349, 130, 130, repl="BUS"),
        ev("dp", XAN, 75351, 160, 160, canc=True, differ_o=MOE),
    ],
    ("arrivals", "XAN"): [
        ev("ar", XAN, 75336, 10, 55, jcanc=True, canc=True, origin=DU, dest=XAN),
    ],
    ("departures", "DU"): [
        ev("dp", DU, 75336, 10, 10, jcanc=True, canc=True, origin=DU, dest=XAN),
        ev("dp", DU, 10101, 0, 5, line="RE10", cat="RE", origin=DU, dest=MOE),
        ev("dp", DU, 75400, 20, 20, line="RB31", origin=DU, dest=MOE),   # nur bis Moers
    ],
    ("departures", "RHB"): [
        ev("dp", RHB, 75345, 10, 25, 28, "REAL"),
        ev("dp", RHB, 75336, 10, 38, jcanc=True, canc=True, origin=DU, dest=XAN),
    ],
    ("departures", "ALP"): [ev("dp", ALP, 75345, 10, 19, 21, "REAL")],
    ("departures", "MOE"): [
        ev("dp", MOE, 75345, 10, 36, 41, "REAL"),
        ev("dp", MOE, 75351, 160, 186, 191, "REAL", differ_o=MOE),
    ],
    ("arrivals", "MOE"): [
        ev("ar", MOE, 75347, 70, 97, 109, "REAL", dest_canc=True, differ=MOE),
        ev("ar", MOE, 75400, 20, 47, 48, "REAL", origin=DU, dest=MOE),     # nicht betroffen
    ],
    ("arrivals", "DU"): [
        ev("ar", DU, 75345, 10, 46, 53, "REAL", msgs=[1]),
        ev("ar", DU, 75347, 70, 106, canc=True, dest_canc=True, differ=MOE),
        ev("ar", DU, 75349, 130, 166, repl="BUS"),
        ev("ar", DU, 75351, 160, 196, 203, "REAL", differ_o=MOE),
    ],
}
calls = []


def fake(endpoint, body):
    sel = body["stopPlaceOrStation"]
    st = "XAN" if sel.get("stada") else {DU: "DU", MOE: "MOE", ALP: "ALP", RHB: "RHB"}[sel["evaNumbers"][0]]
    s, e = (T.iso(body["timeWindow"][k]) for k in ("timeStart", "timeEnd"))
    calls.append((endpoint, st))
    items = [x for x in BOARD.get((endpoint, st), []) if s <= T.iso(x["timeSchedule"]) < e]
    key = "departures" if endpoint == "departures" else "arrivals"
    data = {key: items, "stopPlaces": STOPS, "administrations": [], "meta": {},
            "messages": {"risCauseCodes": [{"messageID": 1, "code": "43", "descriptions": [
                {"language": "deu", "text": "Verspätung eines vorausfahrenden Zuges"}]}]}}
    return data, json.dumps(data).encode(), "Thu, 17 Dec 2026 21:00:00 GMT"


T.api_post = fake
T.cmd_poll(None)
T.cmd_poll(None)
con = T.db()
print(len(calls), "API-Aufrufe für 2 Polls")
for t in T.trips(con):
    print({k: v for k, v in t.items() if k not in ("Fahrt-Schlüssel",)})


class A:
    von = bis = None
    out = os.path.join(os.environ["RB31_DATA"], "x.csv")


T.FINAL_AFTER = dt.timedelta(0)
T.cmd_export(A)
T.cmd_bericht(A)
T.cmd_pruefen(None)
print(con.execute("select count(*) from history").fetchone()[0], "Einträge im Prüfpfad")
print(sorted(os.listdir(os.path.join(os.environ["RB31_DATA"], "raw"))))

T.cmd_daten(type("A", (), {"out": os.path.join(os.environ["RB31_DATA"], "export"), "von": None, "bis": None}))
for f in ("strecke.csv", "halte.csv", "fahrten.csv", "gruende.csv"):
    print("==", f); print(open(os.path.join(os.environ["RB31_DATA"], "export", f)).read()[:600])
