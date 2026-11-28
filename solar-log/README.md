# Solar log (optional, for the Solar tile)

A tiny logger for any always-on Linux box (tested on a Raspberry Pi). It keeps 30 days of one-minute samples and serves bucketed history to the menu bar app over ssh.

- `ecoflow_solar_log.py --once` appends `[unix_ts, solar_W, grid_W, load_W, soc_%, panel_V]` to `solar_log.jsonl` (`mppt.inWatts / 10`, panel volts = `mppt.inVol / 10`, older rows have no volts; load = AC + ports, without battery-to-battery transfer).
- `ecoflow_solar_log.py --history HOURS` prints JSON (at most 120 averaged points plus produced Wh); `--selftest` checks the maths.
- It uses `ecoflow_client.py` (EcoFlow IoT Open API client with signing and `config.json`) from the same folder, not included here; adapt `sample()` if you use another client.
- Install: copy the files to `~/ajax`, put the two units in `/etc/systemd/system/` (adjust user and paths), `systemctl enable --now ecoflow-solar-log.timer`.
- On the Mac: `defaults write ua.rafttone.ecoflowbar solarLogHost <ssh-host>`; the host must work with `ssh -o BatchMode=yes` (keys, no passphrase prompt). The app runs `~/ajax/.venv/bin/python ~/ajax/ecoflow_solar_log.py --history N`.
