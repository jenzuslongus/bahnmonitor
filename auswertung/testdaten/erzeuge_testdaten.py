#!/usr/bin/env python3
"""Erzeugt synthetische Testdaten im Format von `bahnmonitor.py daten`.
Nur zum Entwickeln der Auswertung – keine echten Messwerte!

python3 erzeuge_testdaten.py OUTDIR [--linie rb31|re10] [--von 2026-10-01] [--bis 2026-12-18]
"""
import csv
import datetime as dt
import json
import math
import random
import sys
from pathlib import Path
from zoneinfo import ZoneInfo

TZ = ZoneInfo("Europe/Berlin")
LINIEN = {
    "rb31": dict(
        meta={"id": "rb31", "linie": "RB31", "beiname": "Der Niederrheiner", "betreiber": "RheinRuhrBahn",
              "a": "Xanten", "b": "Duisburg Hbf"},
        route=[  # Name, Minuten ab A
            ("Xanten", 0), ("Alpen", 9), ("Millingen (b Rheinberg)", 13), ("Rheinberg (Rheinl)", 18),
            ("Moers", 26), ("Trompet", 31), ("Rumeln", 35), ("Duisburg-Rheinhausen", 38), ("Duisburg Hbf", 45)],
        kurz=4, nummer=26000, hin=1, rueck=10),
    "re10": dict(
        meta={"id": "re10", "linie": "RE10", "beiname": "Niers-Express", "betreiber": "RheinRuhrBahn",
              "a": "Kleve", "b": "Düsseldorf Hbf"},
        route=[
            ("Kleve", 0), ("Bedburg-Hau", 4), ("Goch", 11), ("Weeze", 17), ("Kevelaer", 23), ("Geldern", 31),
            ("Nieukerk", 36), ("Aldekerk", 40), ("Kempen (Niederrhein)", 47), ("Krefeld Hbf", 58),
            ("Krefeld-Oppum", 63), ("Meerbusch-Osterath", 70), ("Düsseldorf-Bilk", 80), ("Düsseldorf Hbf", 88)],
        kurz=9, nummer=75000, hin=5, rueck=37),
}
L = LINIEN["rb31"]
ROUTE = L["route"]
DAUER = ROUTE[-1][1]
EVA = [f"80{i:05d}" for i in range(len(ROUTE))]
MOERS = L["kurz"]        # Halt, an dem Züge vorzeitig enden/später beginnen
REASONS = [("54", "Verfügbarkeit der Gleise derzeit eingeschränkt", 31),
           ("44", "Warten auf einen entgegenkommenden Zug", 22),
           ("38", "Reparatur an der Strecke", 14),
           ("48", "Verspätung aus vorheriger Fahrt", 11),
           ("47", "verspätete Bereitstellung des Zuges", 7),
           ("49", "kurzfristiger Personalausfall", 5),
           ("36", "Reparatur am Zug", 4),
           ("43", "Verspätung eines vorausfahrenden Zuges", 6)]


def main():
    global L, ROUTE, DAUER, EVA, MOERS
    L = LINIEN[arg("--linie", "rb31")]
    ROUTE, DAUER, MOERS = L["route"], L["route"][-1][1], L["kurz"]
    EVA = [f"8{L['nummer'] // 1000:02d}{i:04d}" for i in range(len(ROUTE))]
    out = Path(sys.argv[1])
    out.mkdir(parents=True, exist_ok=True)
    von = dt.date.fromisoformat(arg("--von", "2026-10-01"))
    bis = dt.date.fromisoformat(arg("--bis", "2026-12-18"))
    jetzt = dt.datetime.combine(bis, dt.time(9, 30), TZ)
    rnd = random.Random(L["nummer"])
    fahrten, halte, gruende = [], [], []
    d = von
    while d <= bis:
        wd = d.weekday()
        deps = [(4, 58), (5, 58)] + [(h, L["hin"]) for h in range(7, 24)]
        if wd < 5:
            deps += [(6, 23), (7, 23)]
        back = [(h, L["rueck"]) for h in range(5, 24)] + [(0, 8)] + ([(6, 40), (7, 40)] if wd < 5 else [])
        for richtung, plan in (("hin", deps), ("rueck", back)):
            for hh, mm in sorted(plan):
                # Abfahrten vor 3 Uhr gehören zum Betriebstag d, liegen aber am Kalendertag danach
                start = dt.datetime.combine(d + dt.timedelta(days=hh < 3), dt.time(hh, mm), TZ)
                if start > jetzt + dt.timedelta(hours=1):
                    continue
                trip(rnd, d, richtung, start, jetzt, fahrten, halte, gruende)
        d += dt.timedelta(days=1)

    write(out / "fahrten.csv", fahrten)
    write(out / "halte.csv", halte)
    write(out / "gruende.csv", gruende, ["trip_key", "art", "code", "text"])
    write(out / "strecke.csv", [{"pos": i, "eva": EVA[i], "name": n} for i, (n, _) in enumerate(ROUTE)])
    write(out / "haltestellen.csv", [{"eva": EVA[i], "name": n} for i, (n, _) in enumerate(ROUTE)])
    (out / "meta.json").write_text(json.dumps({
        "erzeugt": jetzt.isoformat(), "abrufe": 22560, "abrufe_fehler": 3,
        "erster_abruf": f"{von}T00:00:00+01:00", "letzter_abruf": jetzt.isoformat(),
        "rohdateien": 48211, "testdaten": True,
        "linie": L["meta"] | {"richtungen": {"hin": f"{L['meta']['a']} → {L['meta']['b']}",
                                             "rueck": f"{L['meta']['b']} → {L['meta']['a']}"}}},
        indent=1, ensure_ascii=False), encoding="utf-8")
    print(f"{len(fahrten)} Fahrten -> {out}")


def arg(name, default):
    return sys.argv[sys.argv.index(name) + 1] if name in sys.argv else default


def write(path, rows, fields=None):
    with open(path, "w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=fields or list(rows[0].keys()))
        w.writeheader()
        w.writerows(rows)


def iso(t):
    return t.isoformat(timespec="minutes") if t else None


def trip(rnd, d, richtung, start, jetzt, fahrten, halte, gruende):
    no = f"{L['nummer'] + start.hour * 2 + (1 if richtung == 'hin' else 0)}"
    key = f"{no}@{start.isoformat()}"
    order = list(range(len(ROUTE))) if richtung == "hin" else list(reversed(range(len(ROUTE))))
    off = {i: (ROUTE[i][1] if richtung == "hin" else DAUER - ROUTE[i][1]) for i in order}
    rush = start.weekday() < 5 and (6 <= start.hour <= 8 or 16 <= start.hour <= 18)
    stress = 1.0 + (0.6 if rush else 0) + (0.4 if start.month == 12 else 0) + (0.3 if start.weekday() < 5 else 0)
    r = rnd.random()
    status = "angekommen"
    cut_end = cut_start = None
    if r < 0.077:
        status = "ausgefallen"
    elif r < 0.077 + 0.012 * stress:
        status = "ersatzverkehr"
    elif r < 0.077 + 0.012 * stress + 0.06 * stress:
        status = "teilausfall_ziel"
        cut_end = order.index(MOERS)
    elif r < 0.077 + 0.012 * stress + 0.06 * stress + 0.02 * stress:
        status = "teilausfall_start"
        cut_start = order.index(MOERS)
    base = max(0.0, rnd.lognormvariate(0.6, 1.0) * stress - 1.5)
    grow = rnd.uniform(0.0, 0.25) * stress
    delays = [max(0, round(base + grow * k + rnd.uniform(-1, 1))) for k in range(len(order))]
    final = jetzt > start + dt.timedelta(minutes=DAUER) + dt.timedelta(hours=3)
    if start > jetzt and status == "angekommen":
        status = "geplant"
    elif start + dt.timedelta(minutes=DAUER) > jetzt and status == "angekommen":
        status = "ausstehend"
    rec = {"trip_key": key, "datum": d.isoformat(), "richtung": richtung, "zugnr": no}
    for k, i in enumerate(order):
        soll = start + dt.timedelta(minutes=off[i])
        cancelled = status in ("ausgefallen", "ersatzverkehr") or \
            (cut_end is not None and k > cut_end) or (cut_start is not None and k < cut_start)
        ist = None if cancelled else soll + dt.timedelta(minutes=delays[k])
        if ist and ist > jetzt:
            zeitart = "PREVIEW"
        else:
            zeitart = "REAL" if rnd.random() < 0.85 else "PREVIEW"
        art = "an" if k == len(order) - 1 or (cut_end is not None and k == cut_end) else "ab"
        tafel = {0: "A", len(ROUTE) - 1: "B"}.get(i, "VIA")
        halte.append({"trip_key": key, "eva": EVA[i], "pos": i, "art": art, "quelle_tafel": tafel,
                      "soll": iso(soll), "ist": iso(ist), "zeitart": zeitart, "ausfall": int(cancelled)})
        if cut_end is not None and k == cut_end and not cancelled:
            # wie in echten Daten: am vorzeitigen Endbahnhof gibt es zusätzlich die ausgefallene Abfahrt
            halte.append({"trip_key": key, "eva": EVA[i], "pos": i, "art": "ab", "quelle_tafel": "VIA",
                          "soll": iso(soll), "ist": None, "zeitart": "SCHEDULE", "ausfall": 1})
        if k == 0:
            rec.update(soll_ab=iso(soll), ist_ab=iso(ist), versp_ab=None if cancelled else delays[k],
                       quelle_ab=None if cancelled else zeitart)
        if k == len(order) - 1:
            rec.update(soll_an=iso(soll), ist_an=iso(ist), versp_an=None if cancelled else delays[k],
                       quelle_an=None if cancelled else zeitart)
    if status == "ersatzverkehr":
        rec.update(versp_ab=None, versp_an=None)
    e = order[cut_end] if cut_end is not None else None
    s = order[cut_start] if cut_start is not None else None
    rec.update(
        status=status,
        endete_in=ROUTE[e][0] if e is not None else None,
        ende_soll=iso(start + dt.timedelta(minutes=off[e])) if e is not None else None,
        ende_ist=iso(start + dt.timedelta(minutes=off[e] + delays[cut_end])) if e is not None else None,
        versp_ende=delays[cut_end] if e is not None else None,
        startete_in=ROUTE[s][0] if s is not None else None,
        start_soll=iso(start + dt.timedelta(minutes=off[s])) if s is not None else None,
        start_ist=iso(start + dt.timedelta(minutes=off[s] + delays[cut_start])) if s is not None else None,
        versp_start=delays[cut_start] if s is not None else None,
        abgeschlossen=int(final))
    fahrten.append(rec)
    if status != "ausstehend" and (status != "angekommen" or delays[-1] >= 4):
        weights = [w for _, _, w in REASONS]
        for code, text, _ in rnd.choices(REASONS, weights, k=rnd.choice((1, 1, 2))):
            gruende.append({"trip_key": key, "art": "grund", "code": code, "text": text})
        if rnd.random() < 0.3:
            gruende.append({"trip_key": key, "art": "hinweis", "code": "",
                            "text": f"Hinweis: Bei einigen Fahrten der Linie {L['meta']['linie']} kommt es zu einem verminderten Platzangebot."})


if __name__ == "__main__":
    main()
