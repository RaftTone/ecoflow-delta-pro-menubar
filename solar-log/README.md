# Solar log (optional, for the Solar tile)

A tiny logger for any always-on Linux box (tested on a Raspberry Pi). It keeps 30 days of one-minute samples and serves bucketed history to the menu bar app over ssh.

- `ecoflow_solar_log.py --once` appends `[unix_ts, dc_input_W, grid_W, load_W, soc_%, panel_V, grid_V]` to `solar_log.jsonl` (older rows have fewer fields; load = AC + ports, without battery-to-battery transfer; on a DELTA 2 without mains it is the real battery draw). Units differ per model, see `to_row()`. A minute with a network or API error, or with cloud data frozen for over 5 minutes, is skipped and shows as a gap.
- `ecoflow_live.py` (service `ecoflow-live.service`) holds a read-only MQTT subscription for every device on the account. Without a subscriber a DELTA 2 reported to the cloud only every 14–103 minutes; with one, the REST API stays current. Standard library plus `ecoflow_client.py`, no extra packages.
- `ecoflow_solar_log.py --history HOURS` prints JSON (at most 120 averaged points with grid voltage average/min/max, plus produced Wh, with 12 V car charging, `panel_V` under 16, reported separately from solar); if the box has no battery-backed clock and boots with an old time, "now" is taken as the newest logged row so the chart stays in range; `--selftest` checks the maths.
- It uses `ecoflow_client.py` (EcoFlow IoT Open API client with signing and `config.json`) from the same folder, not included here; adapt `sample()` if you use another client.
- Install: copy the files to `~/ajax`, put the three units in `/etc/systemd/system/` (adjust user and paths), `systemctl enable --now ecoflow-solar-log.timer ecoflow-live.service`.
- On the Mac: `defaults write ua.rafttone.ecoflowbar solarLogHost <ssh-host>`; the host must work with `ssh -o BatchMode=yes` (keys, no passphrase prompt). The app runs `~/ajax/.venv/bin/python ~/ajax/ecoflow_solar_log.py --history N`.
