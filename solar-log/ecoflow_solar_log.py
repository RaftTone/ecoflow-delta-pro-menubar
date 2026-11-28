#!/usr/bin/env python3
"""Журнал сонячного входу EcoFlow: раз на хвилину один рядок у solar_log.jsonl (зберігаємо 30 діб).

  ecoflow_solar_log.py --once          опитати станцію й дописати рядок (таймер)
  ecoflow_solar_log.py --history HRS   віддати JSON для віджета Mac: точки (усереднені відра) + кВт·год за період
  ecoflow_solar_log.py --selftest

Рядок: [unix_ts, сонце_Вт (mppt.inWatts/10: станція віддає десяті частки вата), мережа_Вт (inv.inputWatts), споживання_Вт (AC + порти), заряд_%, напруга_панелей_В (mppt.inVol/10, з 09.11), напруга_мережі_В (inv.acInVol/1000, з 10.11; у старих рядках нема)].
"""
import json
import sys
import time
from pathlib import Path

import ecoflow_client as ef

LOG = Path(__file__).resolve().parent / "solar_log.jsonl"
KEEP_S = 30 * 86400
MAX_POINTS = 120
MAX_GAP_S = 180          # довший розрив у журналі не рахуємо як вироблену енергію


def sample() -> list:
    cfg = ef.load_config()
    cfg["sn"] = cfg.get("sn") or ef.device_list(cfg)[0]["sn"]
    f = ef._flatten(ef.quota_all(cfg["sn"], cfg))
    g = lambda k: float(f.get(k) or 0)
    # Споживання = змінний струм + порти (без переливу між батареями, який рахує pd.wattsOutSum).
    load = sum(g(k) for k in ("inv.outputWatts", "mppt.dcdc12vWatts", "pd.carWatts", "pd.usb1Watts", "pd.usb2Watts",
                              "pd.qcUsb1Watts", "pd.qcUsb2Watts", "pd.typec1Watts", "pd.typec2Watts"))
    return [int(time.time()), round(g("mppt.inWatts") / 10), round(g("inv.inputWatts")),   # mppt у десятих частках вата
            round(load), round(g("ems.f32LcdShowSoc"), 1), round(g("mppt.inVol") / 10, 1),   # inVol 1065 = 106,5 В
            round(g("inv.acInVol") / 1000, 1)]                                # acInVol у мВ: 181144 = 181,1 В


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


def history(hours: float, now: int | None = None, data: list | None = None) -> dict:
    rs = rows() if data is None else data
    # Pi без годинника на батарейці: після вимкнення станції стартує з часом у минулому, і «зараз» раніше за записи в журналі
    now = now or max([int(time.time()), *(r[0] for r in rs)])
    since = now - int(hours * 3600)
    data = sorted((r for r in rs if since <= r[0] <= now), key=lambda r: r[0])
    wh = sum(a[1] * min(b[0] - a[0], MAX_GAP_S) / 3600 for a, b in zip(data, data[1:]))
    bucket = max(60, int(hours * 3600 / MAX_POINTS))
    acc: dict = {}
    vol: dict = {}
    for ts, sol, grid, out, soc, *rest in data:       # rest: напруга панелей, мережі (у нових рядках)
        k = ts // bucket * bucket
        acc.setdefault(k, []).append((sol, out, grid, soc))
        if len(rest) > 1 and rest[1] > 50:            # мережа є; відключення в середнє не тягнемо
            vol.setdefault(k, []).append(rest[1])
    pts = []
    for k, v in sorted(acc.items()):
        av = vol.get(k, [])                            # без мережі у відрі: 0, 0, 0
        pts.append([k + bucket // 2] + [round(sum(c) / len(v), 1) for c in zip(*v)]
                   + ([round(sum(av) / len(av), 1), min(av), max(av)] if av else [0, 0, 0]))
    # точка: [ts, сонце, споживання, мережа_Вт, заряд, мережа_В середня, мін, макс]
    return {"since": since, "now": now, "bucket": bucket, "wh": round(wh), "points": pts}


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
    assert v["points"][0][5:] == [200.0, 180.0, 220.0], v                    # відключення (0 В) не тягне середнє вниз
    assert mixed["points"][0][5:] == [0, 0, 0], mixed                        # старі рядки без напруги мережі
    late = history(1, now=1000 + 3600, data=[[1600, 600, 0, 0, 0], [1000, 600, 0, 0, 0], [9000, 600, 0, 0, 0]])
    assert late["wh"] == 30 and len(late["points"]) == 2, late             # не по порядку і «з майбутнього»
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
        append(row)
    elif a[:1] == ["--history"]:
        print(json.dumps(history(float(a[1]))))
    elif a[:1] == ["--selftest"]:
        selftest()
    else:
        sys.exit(__doc__)
