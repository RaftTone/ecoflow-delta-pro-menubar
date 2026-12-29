# EcoFlow DELTA Pro for the macOS menu bar

[Українською](README.uk.md)

A small native menu bar app for the **first-generation EcoFlow DELTA Pro**: battery level as a ring in the menu bar, and a compact panel with time remaining, input/output power, port loads, and **limit handles you drag right on the battery**.

![menu bar icons](docs/menubar-icons.png)

| Blackout | Charging | Editing limits |
|---|---|---|
| ![](docs/card-blackout-dark.png) | ![](docs/card-charging-light.png) | ![](docs/card-editing-limits-dark.png) |

![several devices](docs/card-multiple-devices-dark.png)

*(Screenshots are rendered from sample data with `--cards`.)*

## What it does

- **Menu bar:** a white template ring (adapts to light/dark menu bars like the system icons) with the charge % in the middle; a bolt appears while external power is flowing in; dimmed when data is older than 5 minutes. About 37 pt wide. While charging from the grid, the input voltage appears next to it (e.g. `228V`), orange outside 207 to 253 V (230 V ±10%).
- **Panel (click):** time remaining (or time to full), a charge bar with markers, input / output watts, AC load with the X-Boost badge, USB-A / FAST / Type-C / 12 V ports.
- **Limits by dragging:** drag the *Discharge to* (0 to 30%) and *Charge to* (50 to 100%) handles on the bar, smoothly in 1% steps. Changes are only proposed until you press **Apply** (the Apply / Cancel buttons appear while there are unapplied changes).
- **Charging speed:** AC charging power, 200 to 2900 W.
- **Honest writes:** EcoFlow answers `code=0 Success` to *any* command, even nonsense, so after every write the app reads the value back (up to 20 s) and tells you whether the station confirmed it.
- **Input means external input:** input = AC inlet + DC inlet. EcoFlow's own app shows `pd.wattsInSum`, which also counts energy moving between the main and the extra battery, so it can show hundreds of watts during a blackout. This app shows 0 W when nothing is plugged in.
- **Several EcoFlow devices:** every device bound to your account is discovered automatically (no serial numbers to list). The panel shows every device side by side, one column each, with the history charts below; right-click the icon to pin any of them to the menu bar (one icon with a ring per pinned device; hover shows the names) or to hide a station, for example one that is away for repair (*Show stations*). Up to 8 devices, one request per device per minute. Only the DELTA Pro has controls; other models get a **read-only** panel. The DELTA 2 mapping is checked on real hardware except solar input (units taken from the Home Assistant integration): without mains, *Output* and *Remaining* come from the real battery current, so they include small AC loads and the inverter itself, which the station does not report. Remaining models are best-effort and **untested**.
- **Frozen data:** the EcoFlow cloud can keep answering "success" with an old snapshot (a DELTA 2 stayed silent for up to 103 minutes). The panel then says how long the station has been silent and stops claiming anything about mains. While something is subscribed over MQTT, the station reports every few seconds, so the app holds a read-only subscription itself. For the logger to stay live while the Mac sleeps, also run [`solar-log/ecoflow_live.py`](solar-log/) on the always-on box.
- **Solar:** when the DC input (solar panels) gives 5 W or more, its watts appear next to the ring (e.g. `80W`), in green while solar exceeds what the station is consuming. The panel has a *Solar* tile with the panel voltage and a chart (1 h / 6 h / 24 h / 3 d / 7 d / 30 d, 1 h by default), green where solar beats consumption (dashed line) and orange otherwise, plus the energy produced over the period. Hover the chart to read solar and load at any point. The history comes from a small logger on an always-on server (a Raspberry Pi), see [`solar-log/`](solar-log/); enable the tile with `defaults write ua.rafttone.ecoflowbar solarLogHost <ssh-host>` (key-based ssh, script in `~/ajax`).
- **Grid:** a second tile with the mains input voltage over the same period: the average line with a min to max band, a gap during outages, and the period's min and max. It uses the same logger.
- **Bolt and "To full" only for a net charge:** the bolt and the *To full* label appear only when input exceeds consumption; otherwise the panel shows *Remaining* (solar of 80 W against a 260 W load is a discharge). When input covers the load the panel says *Not discharging*. *Remaining* also counts extra batteries that have not started discharging yet (the station's own estimate leaves them out).
- **Car charging:** a car uses the same DC input as the panels, so the app tells them apart by voltage (under 16 V is a car). Its watts and energy are shown separately in blue and never count as solar. A 24 V vehicle would still be taken for solar.
- Right-click the icon for *Refresh* / pinning / hiding stations / *Quit*. English and Ukrainian UI (follows the system language).
- Lightweight: ~0% CPU idle, ~30 to 40 MB RAM, one HTTPS request per minute.

## Download (no build needed)

1. Download `EcoFlowBar-<version>-macos.zip` from the [Releases](../../releases) page, unzip it and drag **EcoFlowBar.app** to *Applications*. It is a universal binary (Apple Silicon and Intel), macOS 14+.
2. The app is **not notarized** (no paid Apple Developer ID), so macOS will refuse the first launch. Allow it once: *System Settings → Privacy & Security → "Open Anyway"*, or in Terminal: `xattr -dr com.apple.quarantine /Applications/EcoFlowBar.app`.
3. Add your keys to the Keychain (see **Install** below, the `security add-generic-password` command), then start the app.
4. To start it at login: *System Settings → General → Login Items → add EcoFlowBar*. (`./build.sh` installs a LaunchAgent instead.)

Prefer to build it yourself? See below.

## Requirements

- macOS 14+; Xcode Command Line Tools (`xcode-select --install`) only if you build from source
- An EcoFlow **developer** account with an Access Key and Secret Key ([developer.ecoflow.com](https://developer.ecoflow.com)); your DELTA Pro bound to the same account

## Get EcoFlow API keys

1. Go to [developer.ecoflow.com](https://developer.ecoflow.com) and sign in with the **same account your DELTA Pro is bound to** in the EcoFlow app.
2. Open the security / access-key page, apply for API access (EcoFlow reviews the request, it may take a few days) and create an **Access Key** and **Secret Key**.
3. Use the `eu` region for Europe or `us` for the Americas / rest of the world (the host differs: `api-e.ecoflow.com` vs `api-a.ecoflow.com`).

## Install

```sh
git clone https://github.com/RaftTone/ecoflow-delta-pro-menubar.git
cd ecoflow-delta-pro-menubar
./build.sh           # builds ~/Applications/EcoFlowBar.app and starts it at login
```

Store your keys in the macOS Keychain (nothing is kept in files or in the code):

```sh
security add-generic-password -U -s ua.rafttone.ecoflowbar -a ecoflow -w \
  '{"access_key":"YOUR_ACCESS_KEY","secret_key":"YOUR_SECRET_KEY","sn":"OPTIONAL_DEFAULT_SN","region":"eu"}'
```

`sn` is optional (a fallback if the device list cannot be fetched). `region` is `eu` (api-e.ecoflow.com) or `us` (api-a.ecoflow.com). Check it works without the UI: `build/EcoFlowBar --once`.

Replace the keys later by running the same `security add-generic-password -U ...` command again, then right-click the icon and choose *Refresh*.

First run: the ring appears in the menu bar within a few seconds. Click it to open the panel; right-click for the menu.

## Troubleshooting

| Symptom | What to do |
|---|---|
| No icon in the menu bar | macOS 26 may hide new menu bar apps: *System Settings → Menu Bar → allow EcoFlowBar*. If the bar is crowded macOS silently drops items; quit another menu bar app or run `killall ControlCenter`. |
| Panel says "No EcoFlow keys in Keychain" | Run the `security add-generic-password` command above exactly once; check with `build/EcoFlowBar --once`. |
| `EcoFlow: ...` error, or "signature" / "access denied" | Wrong region, keys not approved yet, or the device is bound to a different account. |
| Icon dimmed | Data is older than 5 minutes (no network, or EcoFlow's cloud is slow). It recovers by itself. |
| macOS asks to allow Keychain access | Choose *Always Allow* once. |
| A write shows "not confirmed within 20 s" | The station ignored the command (wrong model, or it is offline). Nothing was changed; the panel re-reads the real value. |
| Garbage "ghost" slots in the menu bar after unpinning | A macOS 26 quirk: `killall ControlCenter` clears them. |

Uninstall: `launchctl bootout gui/$(id -u)/ua.rafttone.ecoflow-bar; rm -rf ~/Applications/EcoFlowBar.app ~/Library/LaunchAgents/ua.rafttone.ecoflow-bar.plist`, then delete the Keychain item.

## Notes and limits

- **Tested only on the first-generation DELTA Pro.** It uses the *legacy* command set (`cmdSet 32`), which differs from DELTA 2 / Pro Ultra. Other models will read fine if the field names match, but writes will not work.
- Only the *charging speed* command (`id 69`) has been confirmed on hardware so far. The *charge limit* (`id 49`) and *discharge limit* (`id 51`) commands follow the same legacy format (and match third-party integrations) but are **not yet confirmed here**; after every write the app reads the value back and tells you honestly if the station ignored it.
- Charge % is `ems.f32LcdShowSoc`, the same number as on the station's display, not a single battery's `bmsMaster.soc` (the two batteries differ by a percent or two).
- `mppt.inWatts` (solar / DC input) is reported by the station in tenths of a watt (`740` means 74 W); the app divides by 10.
- Remaining-time estimates from the station are discarded when implausible (e.g. hundreds of hours while on mains).
- Use at your own risk: this writes settings to a device that may power things you care about. Lowering the discharge limit shortens blackout autonomy.
- Unofficial. Not affiliated with or endorsed by EcoFlow. EcoFlow and DELTA are trademarks of their owners.

## Development

Plain AppKit + SwiftUI, no dependencies. `build.sh` compiles `*.swift` with `swiftc`. Handy flags: `--once` (print the state), `--render <dir>` (menu bar icon preview), `--cards <dir>` (panel PNGs, dark/light), `--open-popup` (open the panel programmatically for screenshots). Set `ECOFLOWBAR_LANG=uk|en` to force a language. Code comments are mostly in Ukrainian.

## Related projects

- [matguig/ecoflowbar](https://github.com/matguig/ecoflowbar): menu bar app over Bluetooth LE, built for River 3 Plus, with shutdown protection.
- [bereto-dev/efstatus](https://github.com/bereto-dev/efstatus): menu bar status for DELTA 2 / 3 over MQTT/REST.
- [tolwi/hassio-ecoflow-cloud](https://github.com/tolwi/hassio-ecoflow-cloud): Home Assistant integration, a good reference for command formats.

## License

MIT, see [LICENSE](LICENSE).
