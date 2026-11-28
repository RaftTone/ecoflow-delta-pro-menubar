# Solar log (optional, for the Solar tile)

A tiny logger for any always-on Linux box (tested on a Raspberry Pi). It keeps 30 days of one-minute samples and serves bucketed history to the menu bar app over ssh.

- `ecoflow_solar_log.py --once` appends `[unix_ts, solar_W, grid_W, load_W, soc_%, panel_V, grid_V]` to `solar_log.jsonl` (`mppt.inWatts / 10`, panel volts = `mppt.inVol / 10`, grid volts = `inv.acInVol / 1000`, older rows have fewer fields; load = AC + ports, without battery-to-battery transfer). A minute with a network or API error is skipped.
- `ecoflow_solar_log.py --history HOURS` prints JSON (at most 120 averaged points with grid voltage average/min/max, plus produced Wh); if the box has no battery-backed clock and boots with an old time, "now" is taken as the newest logged row so the chart stays in range; `--selftest` checks the maths.
- It uses `ecoflow_client.py` (EcoFlow IoT Open API client with signing and `config.json`) from the same folder, not included here; adapt `sample()` if you use another client.
- Install: copy the files to `~/ajax`, put the two units in `/etc/systemd/system/` (adjust user and paths), `systemctl enable --now ecoflow-solar-log.timer`.
- On the Mac: `defaults write ua.rafttone.ecoflowbar solarLogHost <ssh-host>`; the host must work with `ssh -o BatchMode=yes` (keys, no passphrase prompt). The app runs `~/ajax/.venv/bin/python ~/ajax/ecoflow_solar_log.py --history N`.
