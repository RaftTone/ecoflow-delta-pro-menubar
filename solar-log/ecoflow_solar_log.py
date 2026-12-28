#!/usr/bin/env python3
"""Журнал сонячного входу EcoFlow: раз на хвилину один рядок у solar_log.jsonl (зберігаємо 30 діб).

  ecoflow_solar_log.py --once          опитати станцію й дописати рядок (таймер)
  ecoflow_solar_log.py --history HRS   віддати JSON для віджета Mac: точки (усереднені відра) + кВт·год за період
  ecoflow_solar_log.py --selftest

Рядок: [unix_ts, DC-вхід_Вт (сонце або авто, див. is_car), мережа_Вт (inv.inputWatts), споживання_Вт (AC + порти), заряд_%, напруга_панелей_В (з 09.11), напруга_мережі_В (inv.acInVol/1000, з 10.11; у старих рядках нема)]. Застиглі дані хмари не пишемо.
"""
import json
import sys
import time
from pathlib import Path

import ecoflow_client as ef

LOG = Path(__file__).resolve().parent / "solar_log.jsonl"
SEEN = LOG.with_name("solar_log.seen.json")       # останній знімок inv.*: чи дані живі
STALE_S = 300
KEEP_S = 30 * 86400
MAX_POINTS = 120
MAX_GAP_S = 180          # довший розрив у журналі не рахуємо як вироблену енергію


def to_row(f: dict, ts: int) -> list:
    g = lambda k: float(f.get(k) or 0)
    pro = "ems.f32LcdShowSoc" in f                  # DELTA Pro; у DELTA 2 інші назви й одиниці
    solar = g("mppt.inWatts") / (10 if pro else 1)  # DELTA Pro: десяті частки вата, DELTA 2: вати
    panel_v = g("mppt.inVol") / (10 if pro else 1000)   # DELTA Pro: 1065 = 106,5 В; DELTA 2: мВ
    grid_v = g("inv.acInVol") / 1000                # мВ: 181144 = 181,1 В
    # Споживання = змінний струм + порти (без переливу між батареями, який рахує pd.wattsOutSum).
    load = sum(g(k) for k in ("inv.outputWatts", "mppt.dcdc12vWatts", "pd.carWatts", "pd.usb1Watts", "pd.usb2Watts",
                              "pd.qcUsb1Watts", "pd.qcUsb2Watts", "pd.typec1Watts", "pd.typec2Watts"))
    if not pro and grid_v <= 50:
        # DELTA 2 не показує дрібне навантаження AC і власне споживання; без мережі їх видно зі струму батареї (мінус = розряд)
        load = max(load, solar - g("bms_bmsStatus.amp") * g("bms_bmsStatus.vol") / 1e6)
    return [ts, round(solar), round(g("inv.inputWatts")), round(load),
            round(g("ems.f32LcdShowSoc") or g("bms_emsStatus.f32LcdShowSoc"), 1), round(panel_v, 1), round(grid_v, 1)]


def frozen(f: dict, now: float, seen: dict) -> tuple[bool, dict]:
    """Хмара «успішно» віддає і застиглий знімок: inv.* не міняється довше за STALE_S. Такий рядок не пишемо, на графіку буде розрив."""
    mark = "&".join(f"{k}={f[k]}" for k in sorted(f) if k.startswith("inv."))
    if mark != seen.get("mark"):
        return False, {"mark": mark, "since": now}
    return now - seen.get("since", now) > STALE_S, seen


def sample() -> list | None:
    cfg = ef.load_config()
    cfg["sn"] = cfg.get("sn") or ef.device_list(cfg)[0]["sn"]
    f = ef._flatten(ef.quota_all(cfg["sn"], cfg))
    try:
        seen = json.loads(SEEN.read_text())
    except (OSError, ValueError):
        seen = {}
    old, new = frozen(f, time.time(), seen)
    if new is not seen:
        SEEN.write_text(json.dumps(new))
    return None if old else to_row(f, int(time.time()))


def rows() -> list:
    out = []
    if LOG.exists():
        for line in LOG.read_text().splitlines():
            try:
                out.append(json.loads(line.strip("\x00")))   # NUL-хвіст від обірваного запису при зникненні живлення
            except ValueError:
                pass                     # обірваний останній рядок після збою живлення
    return out


def append(row: list) -> None:
    with LOG.open("a") as fh:
        fh.write(json.dumps(row) + "\n")
    # Раз на добу (о 00:00–00:01 UTC) відрізаємо старе; повний перезапис дешевий (~2 МБ).
    if row[0] % 86400 < 60:
        keep = [r for r in rows() if r[0] >= row[0] - KEEP_S]
        tmp = LOG.with_suffix(".tmp")
        tmp.write_text("".join(json.dumps(r) + "\n" for r in keep))
        tmp.replace(LOG)


def is_car(row: list) -> bool:
    """Авто йде в той самий роз'єм, що й панелі: бортова мережа 11–15 В, панелі 30+ В (та сама межа, що Snapshot.fromCar)."""
    return row[1] > 0 and len(row) > 5 and 5 < row[5] < 16


def history(hours: float, now: int | None = None, data: list | None = None) -> dict:
    rs = rows() if data is None else data
    # Pi без годинника на батарейці: після вимкнення станції стартує з часом у минулому, і «зараз» раніше за записи в журналі
    now = now or max([int(time.time()), *(r[0] for r in rs)])
    since = now - int(hours * 3600)
    data = sorted((r for r in rs if since <= r[0] <= now), key=lambda r: r[0])
    wh = {False: 0.0, True: 0.0}                     # сонце, авто
    for a, b in zip(data, data[1:]):
        wh[is_car(a)] += a[1] * min(b[0] - a[0], MAX_GAP_S) / 3600
    bucket = max(60, int(hours * 3600 / MAX_POINTS))
    acc: dict = {}
    vol: dict = {}
    for row in data:
        ts, dc, grid, out, soc, *rest = row           # rest: напруга панелей, мережі (у нових рядках)
        sol, car = (0, dc) if is_car(row) else (dc, 0)
        k = ts // bucket * bucket
        acc.setdefault(k, []).append((sol, out, grid, soc, car))
        if len(rest) > 1 and rest[1] > 50:            # мережа є; відключення в середнє не тягнемо
            vol.setdefault(k, []).append(rest[1])
    pts = []
    for k, v in sorted(acc.items()):
        av = vol.get(k, [])                            # без мережі у відрі: 0, 0, 0
        *mean, car = [round(sum(c) / len(v), 1) for c in zip(*v)]
        pts.append([k + bucket // 2] + mean + ([round(sum(av) / len(av), 1), min(av), max(av)] if av else [0, 0, 0]) + [car])
    # точка: [ts, сонце, споживання, мережа_Вт, заряд, мережа_В середня, мін, макс, авто_Вт]
    return {"since": since, "now": now, "bucket": bucket, "wh": round(wh[False]), "car_wh": round(wh[True]), "points": pts}


def selftest() -> None:
    d = [[1000 + 60 * i, 600, 0, 100, 50.0] for i in range(61)]           # година по 600 Вт
    h = history(1, now=1000 + 3600, data=d)
    assert abs(h["wh"] - 600) <= 1, h["wh"]
    assert all(p[1] == 600 for p in h["points"])
    gap = history(1, now=1000 + 3600, data=[[1000, 600, 0, 0, 0], [1000 + 3600, 600, 0, 0, 0]])
    assert gap["wh"] == 30, gap["wh"]                                      # розрив 1 год = лише 180 с
    mixed = history(1, now=1000 + 3600, data=[[1000, 600, 0, 0, 0], [1060, 600, 0, 0, 0, 104.5]])
    assert mixed["wh"] == 10, mixed                                         # старі (5) і нові (6 полів) рядки разом
    v = history(1, now=1000 + 3600, data=[[1020, 0, 800, 0, 0, 0, 220.0], [1050, 0, 800, 0, 0, 0, 180.0], [1070, 0, 0, 0, 0, 0, 0]])
    assert v["points"][0][5:8] == [200.0, 180.0, 220.0], v                    # відключення (0 В) не тягне середнє вниз
    assert mixed["points"][0][5:8] == [0, 0, 0], mixed                        # старі рядки без напруги мережі
    auto = history(1, now=1000 + 3600, data=[[1000, 120, 0, 0, 0, 14.3, 0], [1060, 120, 0, 0, 0, 14.3, 0], [1120, 600, 0, 0, 0, 36.0, 0], [1180, 0, 0, 0, 0, 1.5, 0]])
    assert (auto["wh"], auto["car_wh"]) == (10, 4), auto                      # авто не йде в сонячну енергію
    assert [(p[1], p[8]) for p in auto["points"]] == [(0, 120), (0, 120), (600, 0), (0, 0)], auto
    late = history(1, now=1000 + 3600, data=[[1600, 600, 0, 0, 0], [1000, 600, 0, 0, 0], [9000, 600, 0, 0, 0]])
    assert late["wh"] == 30 and len(late["points"]) == 2, late             # не по порядку і «з майбутнього»
    d2 = {"bms_emsStatus.f32LcdShowSoc": "98.2", "bms_bmsStatus.amp": "-900", "bms_bmsStatus.vol": "52000", "pd.carWatts": "5",
          "mppt.inWatts": "120", "mppt.inVol": "38500", "inv.acInVol": "0"}
    assert to_row(d2, 1) == [1, 120, 0, 167, 98.2, 38.5, 0.0], to_row(d2, 1)      # 120 сонця + 47 з батареї
    assert to_row({**d2, "inv.acInVol": "216400"}, 1)[3] == 5                      # є мережа: лише те, що каже станція
    pro = {"ems.f32LcdShowSoc": "50", "mppt.inWatts": "740", "mppt.inVol": "1065", "inv.outputWatts": "300", "inv.acInVol": "0"}
    assert to_row(pro, 1) == [1, 74, 0, 300, 50.0, 106.5, 0.0], to_row(pro, 1)
    _, seen = frozen({"inv.a": "1"}, 0, {})
    assert not frozen({"inv.a": "1"}, 200, seen)[0] and frozen({"inv.a": "1"}, 400, seen)[0]
    assert not frozen({"inv.a": "2"}, 400, seen)[0]
    print("selftest ok")


if __name__ == "__main__":
    a = sys.argv[1:]
    if a[:1] == ["--once"]:
        import requests
        try:
            row = sample()
        except (ef.EcoflowError, requests.RequestException) as e:
            # 20.11: DNS-збій і code=1020 будили тривогою щохвилини; дірка в журналі не біда,
            # а довгу недоступність станції ловить ecoflow_autocharge (~36 хв).
            print(f"пропускаю хвилину: {e}")
            sys.exit(0)
        if row:
            append(row)
        else:
            print("дані в хмарі застигли, хвилину не пишу")
    elif a[:1] == ["--history"]:
        print(json.dumps(history(float(a[1]))))
    elif a[:1] == ["--selftest"]:
        selftest()
    else:
        sys.exit(__doc__)
