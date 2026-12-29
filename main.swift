// EcoFlowBar: вузький показник заряду EcoFlow у менюбарі macOS + картка по кліку з керуванням.
//
// Іконка: кільце-шкала з числом (Look.swift), шаблонна, тож macOS сама робить її білою/чорною.
// Клік: popover із карткою за мотивами застосунку EcoFlow (Card.swift) і керуванням межами та швидкістю.
// Правий клік: «Оновити» / «Вийти».
//
// Дані й запис: Model.swift (ключі лише в Keychain: service ua.rafttone.ecoflowbar, account ecoflow).
//
// Прапори без UI: --once (опитати й надрукувати), --render <тека> (прев'ю іконки),
// --cards <тека> (PNG картки: темна/світла, кілька станів).

import AppKit
import SwiftUI

@MainActor
final class App: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    var items: [String: NSStatusItem] = [:]       // за серійником: по одному елементу на закріплений пристрій
    let model = Model()
    let popover = NSPopover()
    var timer: Timer?

    func applicationDidFinishLaunching(_ n: Notification) {
        let card = CardView(model: model, onRefresh: { [weak self] in self?.refreshNow() }, onQuit: { NSApp.terminate(nil) })
        let host = NSHostingController(rootView: card)
        host.sizingOptions = [.preferredContentSize]
        popover.contentViewController = host
        popover.behavior = .transient
        popover.delegate = self
        redraw()
        refreshNow()
        Task.detached { [weak self] in
            await LiveFeed().run {                         // станція ожила: за кілька секунд хмара має повний знімок
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 5_000_000_000)
                    self?.refreshNow()
                }
            }
        }
        if CommandLine.arguments.contains("--open-popup") {                         // для перевірки без миші
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
                guard let self = self, let b = self.items.values.first?.button else { return }
                self.model.syncEdits()
                self.popover.show(relativeTo: b.bounds, of: b, preferredEdge: .minY)
            }
        }
    }

    /// Елементи менюбару = закріплені пристрої (або лише обраний). Зайві знімаємо, потрібні створюємо.
    func syncItems() {
        let want = model.menubarSNs.isEmpty ? ["_none"] : model.menubarSNs
        for sn in items.keys where !want.contains(sn) {
            NSStatusBar.system.removeStatusItem(items[sn]!)
            items[sn] = nil
        }
        for (idx, sn) in want.enumerated() where items[sn] == nil {
            let it = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            // Перший елемент лишає стару назву, щоб macOS пам'ятала його місце; без autosaveName macOS 26 лишає «привидів» Item-N.
            it.autosaveName = idx == 0 ? "ua.rafttone.ecoflowbar" : "ua.rafttone.ecoflowbar.\(sn)"
            if let b = it.button {
                b.imagePosition = .imageOnly
                b.target = self
                b.action = #selector(clicked(_:))
                b.sendAction(on: [.leftMouseUp, .rightMouseUp])
                b.identifier = NSUserInterfaceItemIdentifier(sn)
            }
            items[sn] = it
        }
    }

    @objc func clicked(_ sender: NSStatusBarButton) {
        if NSApp.currentEvent?.type == .rightMouseUp {
            let m = NSMenu()
            let r = NSMenuItem(title: L.t("Refresh", "Оновити"), action: #selector(menuRefresh), keyEquivalent: "r"); r.target = self
            m.addItem(r)
            if model.allDevices.count > 1 {
                m.addItem(.separator())
                let head = NSMenuItem(title: L.t("Show in menu bar", "Показувати в менюбарі"), action: nil, keyEquivalent: ""); head.isEnabled = false
                m.addItem(head)
                for d in model.devices {
                    let it = NSMenuItem(title: d.name, action: #selector(togglePin(_:)), keyEquivalent: "")
                    it.target = self
                    it.representedObject = d.sn
                    it.state = model.menubarSNs.contains(d.sn) ? .on : .off
                    m.addItem(it)
                }
                m.addItem(.separator())
                let shown = NSMenuItem(title: L.t("Show stations", "Показувати станції"), action: nil, keyEquivalent: ""); shown.isEnabled = false
                m.addItem(shown)
                for d in model.allDevices {
                    let it = NSMenuItem(title: d.name, action: #selector(toggleHidden(_:)), keyEquivalent: "")
                    it.target = self
                    it.representedObject = d.sn
                    it.state = model.devices.contains(d) ? .on : .off
                    m.addItem(it)
                }
                m.addItem(.separator())
            }
            m.addItem(NSMenuItem(title: L.t("Quit", "Вийти"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
            if let it = items.values.first(where: { $0.button === sender }) {
                it.menu = m
                sender.performClick(nil)
                it.menu = nil
            }
            return
        }
        if let sn = sender.identifier?.rawValue, sn != "_none" { model.select(sn) }   // клік по елементу обирає його пристрій
        if popover.isShown {
            popover.performClose(nil)
        } else {
            if model.snap == nil || Date().timeIntervalSince(model.snap!.fetched) > 20 { refreshNow() }
            model.syncEdits()
            popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    @objc func menuRefresh() { refreshNow() }

    @objc func togglePin(_ sender: NSMenuItem) {
        guard let sn = sender.representedObject as? String else { return }
        model.togglePinned(sn)
        redraw()
    }

    @objc func toggleHidden(_ sender: NSMenuItem) {
        guard let sn = sender.representedObject as? String else { return }
        model.toggleHidden(sn)
        redraw()
        refreshNow()
    }

    func schedule(_ seconds: TimeInterval) {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.refreshNow() }
        }
    }

    func refreshNow() {
        Task {
            let ok = await model.refresh()
            redraw()
            schedule(ok ? 60 : 180)
        }
    }

    func redraw() {
        syncItems()
        for (sn, it) in items {
            guard let b = it.button else { continue }
            let s = model.snaps[sn] ?? (sn == "_none" ? model.snap : nil)
            b.image = Look.battery(soc: s?.soc, bolt: s.map { $0.netCharging && !$0.stale } ?? false)
            let sun = s?.dcInW ?? 0                                  // ват від сонця чи авто поруч із кільцем, лише число
            let green = s?.solarSurplus ?? false
            let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
            let t = NSMutableAttributedString(string: sun >= 5 ? " \(Int(sun.rounded()))W" : "", attributes: [
                .font: font, .foregroundColor: green ? NSColor.systemGreen : NSColor.labelColor])
            if let s, !s.stale, s.grid, s.acInW > 5 {                          // заряд від мережі: напруга входу, жовта поза 207…253 В
                t.append(NSAttributedString(string: " \(Int(s.acInV.rounded()))V", attributes: [
                    .font: font, .foregroundColor: s.gridVBad ? NSColor.systemOrange : NSColor.labelColor]))
            }
            b.attributedTitle = t
            b.imagePosition = t.length > 0 ? .imageLeft : .imageOnly
            let name = model.devices.first { $0.sn == sn }?.name ?? "EcoFlow"
            b.toolTip = s?.soc.map { "\(name): \(Int($0.rounded()))%" } ?? "\(name): " + L.t("no data", "даних нема")
            b.appearsDisabled = s?.stale ?? true     // застарілі дані = притемнено
        }
    }
}

// MARK: - Рендер картки без екрана

@MainActor
func renderCards(to dir: URL) {
    func fake(soc: Double, grid: Bool, dirty: Bool, multi: Bool = false) -> Model {
        let m = Model()
        var s = Snapshot()
        s.soc = soc; s.socMaster = soc + 2; s.socSlave = soc - 1
        s.xboost = true; s.tempC = 26; s.supportsControls = true
        s.maxSoc = 100; s.minSoc = 10; s.acChargeW = 1550
        if grid {
            s.acInW = 1480; s.acInV = 230; s.acOutW = 120; s.totalOutW = 126; s.usb1 = 6
            s.chgRemainMin = 195; s.dsgRemainMin = 5000
        } else {
            s.acOutW = 503; s.totalOutW = 508; s.dsgRemainMin = 649; s.chgRemainMin = 15000; s.dc12W = 0; s.c1 = 5
        }
        s.dcInW = grid ? 0 : 980
        let t0 = Date().addingTimeInterval(-3600)                 // тестова крива за годину
        m.solar = SolarHistory(since: t0, now: Date(), wh: 842,
                               points: (0..<60).map { (t0.addingTimeInterval(Double($0) * 60), 300 + 700 * sin(Double($0) / 19), 420) })
        m.devices = [Device(sn: "A", name: "DELTA Pro", online: true, product: "")]
        m.snaps["A"] = s
        m.selectedSN = "A"
        if multi {
            var r = Snapshot(); r.soc = 88; r.acOutW = 40; r.totalOutW = 42; r.dsgRemainMin = 540; r.tempC = 24
            var g = Snapshot(); g.soc = 41; g.acInW = 300; g.totalOutW = 60; g.chgRemainMin = 130; g.tempC = 22
            m.devices += [Device(sn: "B", name: "River 2", online: true, product: ""), Device(sn: "C", name: "Garage", online: false, product: "")]
            m.snaps["B"] = r; m.snaps["C"] = g
        }
        m.syncEdits(force: true)
        if dirty { m.editMax = 90; m.editMin = 15; m.editSpeed = 2000 }
        return m
    }
    let multi = fake(soc: 73, grid: false, dirty: false, multi: true)
    multi.selectedSN = "B"                                   // обрано модель без керування: картка лише читає
    func delta2(_ f: [String: Any], age: TimeInterval = 0) -> Model {          // справжній розбір полів DELTA 2
        let m = fake(soc: 0, grid: false, dirty: false)
        let base: [String: Any] = ["bms_emsStatus.f32LcdShowSoc": 88, "bms_emsStatus.minDsgSoc": 10, "bms_bmsStatus.amp": -820, "bms_bmsStatus.vol": 52400, "bms_bmsStatus.fullCap": 19232,
                                   "bms_bmsStatus.temp": 26, "pd.wattsOutSum": 5, "pd.carWatts": 5, "mppt.inWatts": 0, "mppt.inVol": 0, "inv.acInVol": 0, "inv.outputWatts": 0, "inv.cfgAcXboost": 1]
        var s = try! EcoFlowAPI.parse(base.merging(f) { $1 })
        s.fetched = Date().addingTimeInterval(-age)
        m.devices = [Device(sn: "A", name: "DELTA Pro", online: false, product: ""), Device(sn: "D", name: "DELTA 2", online: true, product: "")]
        m.snaps["D"] = s
        m.selectedSN = "D"
        let t0 = Date().addingTimeInterval(-3600)
        m.solar = SolarHistory(since: t0, now: Date(), wh: 96,
                               points: (0..<60).filter { !(20..<34).contains($0) }.map { (t0.addingTimeInterval(Double($0) * 60), max(0, 160 * sin(Double($0) / 15)), 43) },
                               volts: (0..<60).filter { !(20..<34).contains($0) }.map { let v = 216 + 3 * sin(Double($0) / 4); return (t0.addingTimeInterval(Double($0) * 60), v, v - 1, v + 1) })
        return m
    }
    let cases: [(String, Model)] = [("d2-blackout", delta2([:])),
                                    ("d2-solar", delta2(["mppt.inWatts": 180, "mppt.inVol": 38400, "bms_bmsStatus.amp": 2600])),
                                    ("d2-mains", delta2(["bms_emsStatus.f32LcdShowSoc": 99.8, "inv.acInVol": 216400, "bms_bmsStatus.amp": -255])),
                                    ("d2-car", {
                                        let m = delta2(["mppt.inWatts": 114, "mppt.inVol": 14320, "bms_bmsStatus.amp": 0, "pd.wattsOutSum": 114, "inv.outputWatts": 94])
                                        m.solar!.points = m.solar!.points.map { ($0.t, 0, $0.load) }
                                        m.solar!.car = m.solar!.points.suffix(18).map { ($0.t, 114) }
                                        m.solar!.wh = 0; m.solar!.carWh = 34
                                        return m
                                    }()),
                                    ("d2-stale", delta2([:], age: 4300)),
                                    ("blackout", fake(soc: 73, grid: false, dirty: false)),
                                    ("grid", fake(soc: 34, grid: true, dirty: false)),
                                    ("edit", fake(soc: 73, grid: false, dirty: true)),
                                    ("multi-delta", fake(soc: 73, grid: false, dirty: false, multi: true)),
                                    ("multi-readonly", multi)]
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    for (name, model) in cases {
        for (scheme, appearance) in [("dark", NSAppearance.Name.darkAqua), ("light", NSAppearance.Name.aqua)] {
            let host = NSHostingView(rootView: CardView(model: model, opaque: true).fixedSize(horizontal: false, vertical: true))
            host.appearance = NSAppearance(named: appearance)
            host.frame = NSRect(x: 0, y: 0, width: 320, height: 10)
            let h = host.fittingSize.height
            host.frame = NSRect(x: 0, y: 0, width: 320, height: h)
            host.layoutSubtreeIfNeeded()
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { continue }
            rep.size = host.bounds.size
            host.cacheDisplay(in: host.bounds, to: rep)
            if let png = rep.representation(using: .png, properties: [:]) {
                try? png.write(to: dir.appendingPathComponent("card-\(name)-\(scheme).png"))
            }
        }
    }
    print("cards written to \(dir.path)")
}

// MARK: - Точка входу

let args = CommandLine.arguments

if let i = args.firstIndex(of: "--render") {
    let dir = URL(fileURLWithPath: i + 1 < args.count ? args[i + 1] : ".")
    _ = NSApplication.shared
    let st: [(String, Double?, Bool, Bool)] = [("charging", 100, true, false), ("74%", 74, false, false), ("34%", 34, true, false),
                                                ("12%", 12, false, false), ("3%", 3, false, false), ("stale", 74, false, true)]
    Look.preview(states: st, to: dir)
    Look.preview(states: st, to: dir, scale: 2, name: "ecoflowbar-real2x.png")      // справжні пікселі ретіни
    print("preview written to \(dir.path)/ecoflowbar-preview.png and ecoflowbar-real2x.png")
    exit(0)
}

if let i = args.firstIndex(of: "--sheet") {
    let dir = URL(fileURLWithPath: i + 1 < args.count ? args[i + 1] : ".")
    _ = NSApplication.shared
    Look.sheet(to: dir)
    exit(0)
}

if let i = args.firstIndex(of: "--cards") {
    let dir = URL(fileURLWithPath: i + 1 < args.count ? args[i + 1] : ".")
    _ = NSApplication.shared
    MainActor.assumeIsolated { renderCards(to: dir) }
    exit(0)
}

if args.contains("--selftest") {
    func snap(_ v: Int, _ t: Date) -> Snapshot {
        var s = try! EcoFlowAPI.parse(["pd.soc": 97, "inv.inputWatts": 79, "inv.acInVol": v])
        s.fetched = t
        return s
    }
    let old = snap(209625, Date().addingTimeInterval(-600))
    precondition(snap(209625, Date()).keepingAge(of: old).stale, "застиглі дані мають бути застарілими")
    precondition(!snap(209700, Date()).keepingAge(of: old).stale, "нові дані мають бути свіжими")
    precondition(!snap(209625, Date()).keepingAge(of: nil).stale, "перший знімок свіжий")
    var raw: [String: Any] = ["bms_emsStatus.f32LcdShowSoc": 60, "bms_emsStatus.minDsgSoc": 10, "bms_bmsStatus.amp": -800, "bms_bmsStatus.vol": 50000,
                              "bms_bmsStatus.fullCap": 20000, "pd.wattsOutSum": 5, "pd.carWatts": 5, "mppt.inWatts": 0, "mppt.inVol": 1500, "inv.acInVol": 0]
    let d2 = try! EcoFlowAPI.parse(raw)
    precondition(d2.shownOutW == 40 && d2.outFromBattery && abs(d2.remainMin! - 768) < 1, "DELTA 2: 800 мА × 50 В = 40 Вт, 512 Вт·год / 40 Вт = 12,8 год")
    raw["mppt.inWatts"] = 100
    precondition(try! EcoFlowAPI.parse(raw).shownOutW == 140, "сонце 100 + батарея 40")
    let car = try! EcoFlowAPI.parse(raw.merging(["mppt.inWatts": 114, "mppt.inVol": 14320]) { $1 })
    precondition(car.fromCar && car.solarW == 0 && car.externalInW == 114 && !car.solarSurplus, "14,3 В = авто, не сонце")
    let sun = try! EcoFlowAPI.parse(raw.merging(["mppt.inWatts": 114, "mppt.inVol": 36000]) { $1 })
    precondition(!sun.fromCar && sun.solarW == 114, "36 В = панелі")
    raw["inv.acInVol"] = 216000; raw["bms_bmsStatus.amp"] = -250
    precondition(try! EcoFlowAPI.parse(raw).shownOutW == 5, "на мережі показуємо те, що каже станція")
    let t0 = Date(timeIntervalSince1970: 0)
    let h = SolarHistory(since: t0, now: t0.addingTimeInterval(3600), wh: 0, points: [0, 60, 1200, 1260].map { (t0.addingTimeInterval($0), 10, 5) })
    precondition(h.loadRuns.map(\.run) == [0, 0, 1, 1], "розрив 19 хв рве лінію")
    precondition(LiveFeed.packet(0x30, Data(count: 200)).prefix(3) == Data([0x30, 0xC8, 1]) && LiveFeed.packet(0xC0) == Data([0xC0, 0]), "довжина пакета MQTT")
    precondition(LiveFeed.text("MQTT") == Data([0, 4, 77, 81, 84, 84]))
    let two = ["A", "B"].map { Device(sn: $0, name: $0, online: true, product: "") }
    MainActor.assumeIsolated {
        precondition(Model.visible(two, hidden: ["A"]).map(\.sn) == ["B"], "приховану станцію не показуємо")
        precondition(Model.visible(two, hidden: ["A", "B"]).count == 2, "приховано всі = показуємо всі")
    }
    print("selftest ok")
    exit(0)
}

if args.contains("--once") {
    guard let cfg = EFConfig.load() else { print("no keys in Keychain"); exit(2) }
    let sem = DispatchSemaphore(value: 0)
    Task {
        do {
            var list = try await EcoFlowAPI.devices(cfg)
            if list.isEmpty, let sn = cfg.sn { list = [Device(sn: sn, name: "EcoFlow", online: true, product: "")] }
            print("devices: \(list.count)")
            for d in list {
                do {
                    let s = try await EcoFlowAPI.fetch(cfg, sn: d.sn)
                    print("\(d.name) [\(d.sn.prefix(4))…] soc=\(s.soc ?? -1) batteries=\(s.socMaster ?? -1)/\(s.socSlave ?? -1) INPUT=\(s.externalInW) (grid \(s.acInW), \(s.fromCar ? "car" : "solar") \(s.dcInW)) OUTPUT=\(s.shownOutW) (+battery \(s.batteryTransferW)) AC=\(s.acOutW) | controls=\(s.supportsControls) limits \(s.minSoc ?? -1)…\(s.maxSoc ?? -1)% speed \(s.acChargeW ?? -1) W | remaining \(s.remainMin.map { String(Int($0)) } ?? "–") min | battery \(s.batteryW.map { String(format: "%.1f", $0) } ?? "–") W, grid \(s.acInV) V, panels \(s.panelV) V")
                } catch { print("\(d.name): ERROR \(error.localizedDescription)") }
            }
        } catch { print("ERROR: \(error.localizedDescription)") }
        sem.signal()
    }
    sem.wait()
    exit(0)
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let delegate = App()
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
}
