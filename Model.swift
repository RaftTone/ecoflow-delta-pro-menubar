// Модель даних EcoFlow: конфіг із Keychain, знімок стану, підписаний API (читання й запис), стан картки.
//
// 🔑 «Вхід» = лише ЗОВНІШНІЙ: мережа (inv.inputWatts) + DC-вхід (mppt.inWatts: сонячні панелі; раніше сюди в екстрених випадках подавали Tesla). Застосунок EcoFlow показує
// pd.wattsInSum, куди входить і перелив з другої батареї в основну (315 Вт при вимкненому світлі); тут,
// як просив власник, без мережі й сонця вхід = 0.
//
// 🔴 EcoFlow на будь-яку команду відповідає code=0 «Success», це лише «прийнято до пересилання».
// Єдина чесна перевірка запису: зчитати значення назад (так само, як у ecoflow_client.py).

import AppKit
import CryptoKit
import Network

// MARK: - Конфіг із Keychain

struct EFConfig {
    let accessKey: String
    let secretKey: String
    let sn: String?          // необов'язковий: пристрої беремо зі списку акаунта, це лише запасний/типовий
    let host: String

    static func load() -> EFConfig? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        p.arguments = ["find-generic-password", "-s", "ua.rafttone.ecoflowbar", "-a", "ecoflow", "-w"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = Pipe()
        do { try p.run() } catch { return nil }
        p.waitUntilExit()
        guard p.terminationStatus == 0,
              let obj = try? JSONSerialization.jsonObject(with: out.fileHandleForReading.readDataToEndOfFile()) as? [String: Any],
              let ak = obj["access_key"] as? String, let sk = obj["secret_key"] as? String else { return nil }
        let sn = obj["sn"] as? String
        let region = (obj["region"] as? String) ?? "eu"
        return EFConfig(accessKey: ak, secretKey: sk, sn: sn,
                        host: region == "us" ? "https://api-a.ecoflow.com" : "https://api-e.ecoflow.com")
    }
}

// MARK: - Пристрій

struct Device: Identifiable, Equatable {
    var id: String { sn }
    let sn: String
    var name: String
    var online: Bool
    var product: String
}

// MARK: - Знімок стану станції

struct Snapshot {
    var soc: Double?                 // ems.f32LcdShowSoc: те саме число, що на екрані станції
    var socMaster: Double?
    var socSlave: Double?
    var acInW = 0.0                  // inv.inputWatts: мережа
    var dcInW = 0.0                  // mppt.inWatts: DC-вхід = сонячні панелі або авто (див. fromCar)
    var panelV = 0.0                 // mppt.inVol/10: напруга гілки панелей (0 Вт при ~100 В = станція не бере)
    var acInV = 0.0                  // inv.acInVol/1000: напруга мережі на вході
    var acOutW = 0.0                 // inv.outputWatts
    var dc12W = 0.0                  // mppt.dcdc12vWatts («12V DC»)
    var carW = 0.0                   // pd.carWatts («12V 30A»)
    var usb1 = 0.0, usb2 = 0.0       // USB-A
    var qc1 = 0.0, qc2 = 0.0         // FAST
    var c1 = 0.0, c2 = 0.0           // Type-C
    var totalOutW = 0.0              // pd.wattsOutSum, як «Output» в застосунку
    var xboost = false
    var maxSoc: Int?                 // ems.maxChargeSoc: «Заряджати до»
    var minSoc: Int?                 // ems.minDsgSoc: «Розряджати до»
    var acChargeW: Int?              // inv.cfgSlowChgWatts: швидкість зарядки від мережі
    var chgRemainMin: Double?
    var dsgRemainMin: Double?
    var tempC: Double?
    var batteryW: Double?            // DELTA 2: струм × напруга батареї, мінус = розряд. Видно й те, чого станція не показує (AC до ~20 Вт, сам інвертор)
    var missingWh: Double?           // DELTA 2: скільки бракує до межі заряду
    var usableWh: Double?            // DELTA 2: скільки ще можна віддати до межі розряду
    var readsPorts = false           // порти прочитано (DELTA Pro і DELTA 2)
    var supportsControls = false     // лише DELTA Pro (legacy-команди): для інших моделей картка тільки читає
    var fetched = Date()             // коли хмара востаннє віддала НОВІ дані інвертора (див. keepingAge)
    var invFields = ""               // усі поля inv.* одним рядком: за ними видно, чи дані живі

    /// 🔑 Хмара EcoFlow відповідає «успішно» і застиглими даними: DELTA 2 26.12 віддавала ту саму мережу 209,6 В до 56 хв, хоча світла вже не було.
    /// У живих даних inv.* міняється щохвилини (напруги в мВ), тому незмінні поля = той самий старий знімок, і вік лишаємо старий.
    /// Струм батареї стрибає між замірами (13…49 Вт за 40 с), тому поки дані свіжі, згладжуємо його.
    func keepingAge(of old: Snapshot?) -> Snapshot {
        guard let old else { return self }
        var s = self
        if !invFields.isEmpty, invFields == old.invFields { s.fetched = old.fetched; s.batteryW = old.batteryW; return s }
        if !old.stale, old.grid == grid, abs(old.dcInW - dcInW) < 30, let b = batteryW, let o = old.batteryW, abs(b - o) < 100 { s.batteryW = o * 0.7 + b * 0.3 }
        return s
    }
    var stale: Bool { Date().timeIntervalSince(fetched) > 300 }

    /// 🔑 Панелі й авто йдуть в один роз'єм. Бортова мережа дає 11–15 В, панелі на 30+ В, тому розрізняємо за напругою:
    /// mppt.chgType не годиться, відкриті джерела тлумачать його код 1 по-різному. Та сама межа в solar-log (is_car).
    var fromCar: Bool { dcInW > 0 && panelV > 5 && panelV < 16 }
    var solarW: Double { fromCar ? 0 : dcInW }
    var externalInW: Double { acInW + dcInW }
    /// Те, що реально віддається споживачам (AC і порти).
    var loadOutW: Double { acOutW + dc12W + carW + usb1 + usb2 + qc1 + qc2 + c1 + c2 }
    /// Перелив з основного блока в додаткову батарею: `pd.wattsOutSum` його рахує як «вихід», хоча з станції це нікуди не йде.
    /// Менше 20 Вт = власне споживання електроніки, не показуємо.
    var batteryTransferW: Double { supportsControls ? (totalOutW - loadOutW >= 20 ? totalOutW - loadOutW : 0) : 0 }
    /// «Вихід» у картці: без переливу між батареями (для інших моделей без змін).
    /// DELTA 2 без мережі: усе, що йде з батареї й сонця, разом із власним споживанням станції.
    var shownOutW: Double {
        if batteryTransferW > 0 { return loadOutW }
        if let b = batteryW, !grid { return max(totalOutW, dcInW - b) }
        return totalOutW
    }
    /// Вихід узято з батареї, бо станція показує менше.
    var outFromBattery: Bool { batteryW != nil && !grid && shownOutW >= totalOutW + 5 }
    /// Запас часу: для DELTA 2 за реальною віддачею батареї (оцінка станції не бачить дрібного навантаження: 32 год замість ~24).
    var remainMin: Double? {
        if let b = batteryW, let wh = usableWh { return b < -5 ? wh / -b * 60 : nil }
        return dsgRemainMin
    }
    var toFullMin: Double? {
        if let b = batteryW, let wh = missingWh { return b > 5 ? wh / b * 60 : nil }
        return chgRemainMin
    }
    /// Сонце дає більше, ніж споживає станція (живе відмічається зеленим).
    var solarSurplus: Bool { solarW >= 5 && solarW > shownOutW }
    var grid: Bool { acInV > 50 }
    /// Мережа поза 230 В ±10% (207…253): підсвічуємо жовтим.
    var gridVBad: Bool { grid && (acInV < 207 || acInV > 253) }
    var charging: Bool { externalInW > 5 }
    /// Чистий заряд батареї: вхід більший за споживання (блискавка в менюбарі й підпис «До повної»).
    var netCharging: Bool { externalInW > 5 && externalInW > shownOutW }
}

// MARK: - Сервер (Pi) по ssh

enum PiHost {
    /// `host` = запис із ~/.ssh/config (ключі без пароля). nil = не відповів або команда впала.
    static func run(_ host: String, _ command: String) async -> Data? {
        await withCheckedContinuation { cont in
            DispatchQueue.global().async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
                p.arguments = ["-o", "BatchMode=yes", "-o", "ConnectTimeout=6", "--", host, command]
                let out = Pipe()
                p.standardOutput = out
                p.standardError = Pipe()
                guard (try? p.run()) != nil else { return cont.resume(returning: nil) }
                let data = out.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                cont.resume(returning: p.terminationStatus == 0 ? data : nil)
            }
        }
    }

    /// Автошвидкість зарядки (ecoflow_autocharge.py на сервері): файл autocharge.off = вимкнено.
    /// `set` nil = лише прочитати. Повертає стан ПІСЛЯ дії; nil = скрипта там нема або сервер мовчить.
    static func autoSpeed(_ host: String, set on: Bool? = nil) async -> Bool? {
        let act = on.map { $0 ? "rm -f autocharge.off && " : "touch autocharge.off && " } ?? ""
        let cmd = "cd ~/ajax && test -f ecoflow_autocharge.py && \(act)if test -e autocharge.off; then echo off; else echo on; fi"
        guard let d = await run(host, cmd), let s = String(data: d, encoding: .utf8) else { return nil }
        return ["on": true, "off": false][s.trimmingCharacters(in: .whitespacesAndNewlines)]
    }
}

// MARK: - Журнал сонця (веде Pi: ecoflow_solar_log.py, раз на хвилину; Mac читає його по ssh)

struct SolarHistory {
    var since: Date, now: Date
    var wh: Double                                   // вироблено за період, Вт·год
    var points: [(t: Date, solar: Double, load: Double)]
    var volts: [(t: Date, v: Double, lo: Double, hi: Double)] = []   // напруга мережі по відрах: середня, мін, макс (лише відра, де мережа була)

    /// Більший проміжок між точками = даних не було (3 відра, не менше 3 хв).
    var gap: TimeInterval { max(180, now.timeIntervalSince(since) / 120 * 3) }
    /// Споживання з номером відрізка: новий після кожного розриву.
    var loadRuns: [(run: Int, t: Date, load: Double)] {
        var run = 0, prev: Date?
        return points.map { p in
            if let q = prev, p.t.timeIntervalSince(q) > gap { run += 1 }
            prev = p.t
            return (run, p.t, p.load)
        }
    }

    var car: [(t: Date, w: Double)] = []             // зарядка від авто: лише відра, де вона була
    var carWh = 0.0

    static let hoursChoices: [Double] = [1, 6, 24, 72, 168, 720]

    /// Скрипт лежить у ~/ajax на сервері.
    static func fetch(host: String, hours: Double) async -> SolarHistory? {
        guard let data = await PiHost.run(host, "~/ajax/.venv/bin/python ~/ajax/ecoflow_solar_log.py --history \(hours)"),
              let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let since = o["since"] as? Double, let now = o["now"] as? Double,
              let pts = o["points"] as? [[Double]] else { return nil }
        return SolarHistory(
            since: Date(timeIntervalSince1970: since), now: Date(timeIntervalSince1970: now),
            wh: (o["wh"] as? Double) ?? 0,
            points: pts.compactMap { $0.count >= 3 ? (Date(timeIntervalSince1970: $0[0]), $0[1], $0[2]) : nil },
            volts: pts.compactMap { $0.count >= 8 && $0[5] > 0 ? (Date(timeIntervalSince1970: $0[0]), $0[5], $0[6], $0[7]) : nil },
            car: pts.compactMap { $0.count >= 9 && $0[8] > 0 ? (Date(timeIntervalSince1970: $0[0]), $0[8]) : nil },
            carWh: (o["car_wh"] as? Double) ?? 0)
    }
}

// MARK: - API

enum EFError: LocalizedError {
    case msg(String)
    var errorDescription: String? { if case .msg(let m) = self { return m }; return nil }
}

enum EcoFlowAPI {
    static func hmacHex(key: String, message: String) -> String {
        let mac = HMAC<SHA256>.authenticationCode(for: Data(message.utf8), using: SymmetricKey(data: Data(key.utf8)))
        return mac.map { String(format: "%02x", $0) }.joined()
    }

    static func flatten(_ obj: Any, prefix: String = "", into out: inout [String: Any]) {
        if let d = obj as? [String: Any] {
            for (k, v) in d { flatten(v, prefix: prefix.isEmpty ? k : prefix + "." + k, into: &out) }
        } else {
            out[prefix] = obj
        }
    }

    static func number(_ v: Any?) -> Double? {
        if let n = v as? NSNumber { return n.doubleValue }
        if let s = v as? String { return Double(s) }
        return nil
    }

    /// Підпис: усі поля (параметри/тіло розгорнуті через крапку) за ASCII, далі accessKey, nonce, timestamp.
    static func signedHeaders(_ cfg: EFConfig, fields: [String: Any]) -> [String: String] {
        let nonce = String(Int.random(in: 100000...999999))
        let ts = String(Int(Date().timeIntervalSince1970 * 1000))
        var flat: [String: Any] = [:]
        flatten(fields, into: &flat)
        let q = flat.keys.sorted().map { "\($0)=\(flat[$0]!)" }.joined(separator: "&")
        let head = "accessKey=\(cfg.accessKey)&nonce=\(nonce)&timestamp=\(ts)"
        let sign = hmacHex(key: cfg.secretKey, message: (q.isEmpty ? "" : q + "&") + head)
        return ["accessKey": cfg.accessKey, "nonce": nonce, "timestamp": ts, "sign": sign]
    }

    static func decode(_ data: Data) throws -> [String: Any] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw EFError.msg(L.t("EcoFlow returned non-JSON", "EcoFlow віддав не JSON")) }
        guard "\(root["code"] ?? "")" == "0" else { throw EFError.msg("EcoFlow: \(root["message"] ?? L.t("error", "помилка"))") }
        return root
    }

    /// Усі пристрої акаунта (назва, чи онлайн). Це дає змогу не прописувати серійники вручну.
    static func devices(_ cfg: EFConfig) async throws -> [Device] {
        var req = URLRequest(url: URL(string: cfg.host + "/iot-open/sign/device/list")!, timeoutInterval: 20)
        for (k, v) in signedHeaders(cfg, fields: [:]) { req.setValue(v, forHTTPHeaderField: k) }
        let (data, _) = try await URLSession.shared.data(for: req)
        let root = try decode(data)
        let arr = (root["data"] as? [[String: Any]]) ?? []
        return arr.compactMap { d in
            guard let sn = d["sn"] as? String else { return nil }
            let product = (d["productName"] as? String) ?? ""
            let name = (d["deviceName"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? (product.isEmpty ? "EcoFlow" : product)
            return Device(sn: sn, name: name, online: "\(d["online"] ?? 1)" != "0", product: product)
        }
    }

    /// Доступ до MQTT-брокера для LiveFeed.
    static func certification(_ cfg: EFConfig) async throws -> (host: String, port: NWEndpoint.Port, account: String, password: String) {
        var req = URLRequest(url: URL(string: cfg.host + "/iot-open/sign/certification")!, timeoutInterval: 20)
        for (k, v) in signedHeaders(cfg, fields: [:]) { req.setValue(v, forHTTPHeaderField: k) }
        let (data, _) = try await URLSession.shared.data(for: req)
        guard let d = try decode(data)["data"] as? [String: Any], let host = d["url"] as? String, let port = NWEndpoint.Port("\(d["port"] ?? "")"),
              let acc = d["certificateAccount"] as? String, let pw = d["certificatePassword"] as? String else { throw EFError.msg("no MQTT access in the response") }
        return (host, port, acc, pw)
    }

    static func fetch(_ cfg: EFConfig, sn: String) async throws -> Snapshot {
        var comps = URLComponents(string: cfg.host + "/iot-open/sign/device/quota/all")!
        comps.queryItems = [URLQueryItem(name: "sn", value: sn)]
        var req = URLRequest(url: comps.url!, timeoutInterval: 20)
        for (k, v) in signedHeaders(cfg, fields: ["sn": sn]) { req.setValue(v, forHTTPHeaderField: k) }
        let (data, _) = try await URLSession.shared.data(for: req)
        let root = try decode(data)
        var f: [String: Any] = [:]
        flatten(root["data"] ?? [:], into: &f)
        return try parse(f)
    }

    /// Розбір відповіді. DELTA Pro (є `ems.f32LcdShowSoc` і `inv.cfgSlowChgWatts`) читається повністю й дозволяє керування.
    /// Інші моделі: «найкраща спроба» лише на читання за переліком типових назв полів (НЕ перевірено на їхньому залізі).
    static func parse(_ f: [String: Any]) throws -> Snapshot {
        func n(_ k: String) -> Double { number(f[k]) ?? 0 }
        func first(_ keys: [String]) -> Double? { for k in keys { if let v = number(f[k]) { return v } }; return nil }
        func i(_ k: String) -> Int? { number(f[k]).map { Int($0.rounded()) } }
        var s = Snapshot()
        s.invFields = f.keys.filter { $0.hasPrefix("inv.") }.sorted().map { "\($0)=\(f[$0]!)" }.joined(separator: "&")
        func ports() {
            s.dc12W = n("mppt.dcdc12vWatts"); s.carW = n("pd.carWatts")
            s.usb1 = n("pd.usb1Watts"); s.usb2 = n("pd.usb2Watts")
            s.qc1 = n("pd.qcUsb1Watts"); s.qc2 = n("pd.qcUsb2Watts")
            s.c1 = n("pd.typec1Watts"); s.c2 = n("pd.typec2Watts")
            s.readsPorts = true
        }
        s.supportsControls = f["ems.f32LcdShowSoc"] != nil && f["inv.cfgSlowChgWatts"] != nil
        if s.supportsControls {
            s.soc = number(f["ems.f32LcdShowSoc"])
            s.socMaster = number(f["bmsMaster.soc"])
            s.socSlave = number(f["bmsSlave1.soc"])
            s.acInW = n("inv.inputWatts"); s.dcInW = n("mppt.inWatts") / 10; s.panelV = n("mppt.inVol") / 10     // 🔑 mppt.inWatts у десятих частках вата (740 = 74 Вт)
            s.acInV = n("inv.acInVol") / 1000
            s.acOutW = n("inv.outputWatts"); ports()
            s.totalOutW = number(f["pd.wattsOutSum"]) ?? s.acOutW
            s.xboost = (i("inv.cfgAcXboost") ?? 0) == 1
            s.maxSoc = i("ems.maxChargeSoc"); s.minSoc = i("ems.minDsgSoc"); s.acChargeW = i("inv.cfgSlowChgWatts")
            s.chgRemainMin = number(f["ems.chgRemainTime"]); s.dsgRemainMin = number(f["ems.dsgRemainTime"])
            s.tempC = number(f["bmsMaster.temp"])
            // 🔑 ems.dsgRemainTime рахує лише батареї, що розряджаються зараз: додаткова, яка ще не стала в паралель
            // (вища напруга, потужність 0), у запас не входить (10.11: 851 хв при трьох батареях замість ~1250).
            // Множимо оцінку станції на (заряд усіх блоків) / (заряд тих, що розряджаються). Блоки bmsSlaveN хмара
            // віддає через раз, тому додаткові беремо з kit.productInfoDetails; нема його = лишається число станції.
            if let m = s.dsgRemainMin, let kits = f["kit.productInfoDetails"] as? [[String: Any]] {
                let floor = Double(s.minSoc ?? 0)
                var all = max(0, (s.socMaster ?? s.soc ?? 0) - floor), active = all
                for k in kits {
                    guard let soc = number(k["f32Soc"]), soc > 0 else { continue }      // порожній роз'єм
                    all += max(0, soc - floor)
                    if abs(number(k["curPower"]) ?? 0) >= 5 { active += max(0, soc - floor) }
                }
                if active > 0 { s.dsgRemainMin = m * all / active }
            }
        } else {
            s.soc = first(["ems.f32LcdShowSoc", "bms_emsStatus.f32LcdShowSoc", "bms_bmsStatus.f32ShowSoc", "bms_bmsStatus.soc",
                           "pd.soc", "bmsMaster.soc", "bms_emsStatus.lcdShowSoc", "ems.lcdShowSoc"])
            s.acInW = first(["inv.inputWatts", "pd.wattsInSum"]) ?? 0
            s.acInV = n("inv.acInVol") / 1000        // DELTA 2: мВ, як у DELTA Pro (звірено 25.12.2026)
            s.totalOutW = first(["pd.wattsOutSum", "inv.outputWatts"]) ?? 0
            s.acOutW = first(["inv.outputWatts"]) ?? s.totalOutW
            s.chgRemainMin = first(["ems.chgRemainTime", "bms_emsStatus.chgRemainTime", "pd.remainTime"])
            s.dsgRemainMin = first(["ems.dsgRemainTime", "bms_emsStatus.dsgRemainTime", "pd.remainTime"])
            s.tempC = first(["bmsMaster.temp", "bms_bmsStatus.temp", "inv.outTemp"])
            if let a = number(f["bms_bmsStatus.amp"]), let v = number(f["bms_bmsStatus.vol"]), f["mppt.inWatts"] != nil {      // DELTA 2
                s.batteryW = a * v / 1e6                                              // мА × мВ
                s.dcInW = n("mppt.inWatts"); s.panelV = n("mppt.inVol") / 1000        // вати й мВ, не десяті частки, як у DELTA Pro
                s.xboost = (i("inv.cfgAcXboost") ?? 0) == 1
                s.maxSoc = i("bms_emsStatus.maxChargeSoc"); s.minSoc = i("bms_emsStatus.minDsgSoc"); s.acChargeW = i("mppt.cfgChgWatts")
                ports()
                if let full = number(f["bms_bmsStatus.fullCap"]), let soc = s.soc {   // мА·год × номінал 51,2 В
                    let wh = full / 1000 * 51.2 / 100
                    s.usableWh = max(0, soc - Double(s.minSoc ?? 0)) * wh
                    s.missingWh = max(0, Double(s.maxSoc ?? 100) - soc) * wh
                }
            }
        }
        if s.soc == nil { throw EFError.msg(L.t("no charge level in the response (unsupported model?)", "у відповіді нема заряду (непідтримувана модель?)")) }
        return s
    }

    /// Запис параметра. Підписується ТІЛО (розгорнуте через крапку), формат legacy-набору DELTA Pro.
    static func put(_ cfg: EFConfig, body: [String: Any]) async throws {
        var req = URLRequest(url: URL(string: cfg.host + "/iot-open/sign/device/quota")!, timeoutInterval: 20)
        req.httpMethod = "PUT"
        for (k, v) in signedHeaders(cfg, fields: body) { req.setValue(v, forHTTPHeaderField: k) }
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, _) = try await URLSession.shared.data(for: req)
        _ = try decode(data)
    }
}

// MARK: - Стан картки

@MainActor
final class Model: ObservableObject {
    @Published var allDevices: [Device] = []        // увесь акаунт, разом із прихованими
    @Published var devices: [Device] = []           // без прихованих: лише їх опитуємо й показуємо
    @Published var snaps: [String: Snapshot] = [:]
    @Published var selectedSN: String?
    @Published var error: String?
    @Published var editMax = 100
    @Published var editMin = 10
    @Published var editSpeed = 1550
    @Published var busy = false
    @Published var result: [String] = []
    @Published var solar: SolarHistory?
    @Published var solarHours: Double = UserDefaults.standard.object(forKey: "solarHours") as? Double ?? 1 {
        didSet { defaults.set(solarHours, forKey: "solarHours"); solar = nil }
    }

    static let maxRange = 50...100, minRange = 0...30, speedRange = 200...2900
    static let maxDevices = 8                       // стеля запитів за хвилину: по одному на пристрій
    private var devicesFetched = Date.distantPast
    private let defaults = UserDefaults.standard

    init() { selectedSN = defaults.string(forKey: "selectedSN") }

    /// Обраний пристрій: ним керуємо, його історія на графіках.
    var snap: Snapshot? { selectedSN.flatMap { snaps[$0] } }
    var selectedDevice: Device? { devices.first { $0.sn == selectedSN } }
    var title: String { selectedDevice?.name ?? "EcoFlow" }

    /// Які пристрої виносити в менюбар (правий клік → меню). Порожньо = лише обраний.
    var pinned: [String] {
        get { defaults.stringArray(forKey: "pinnedSNs") ?? [] }
        set { defaults.set(newValue, forKey: "pinnedSNs") }
    }
    /// Приховані станції (наприклад, у ремонті): правий клік → «Показувати станції».
    var hidden: [String] {
        get { defaults.stringArray(forKey: "hiddenSNs") ?? [] }
        set { defaults.set(newValue, forKey: "hiddenSNs"); showVisible() }
    }

    /// Якщо приховано всі (станцію прибрали з акаунта), показуємо все: порожня картка гірша.
    static func visible(_ all: [Device], hidden: [String]) -> [Device] {
        let live = all.filter { !hidden.contains($0.sn) }
        return live.isEmpty ? all : live
    }

    private func showVisible() { devices = Self.visible(allDevices, hidden: hidden) }

    func toggleHidden(_ sn: String) {
        guard !busy else { return }
        if let i = hidden.firstIndex(of: sn) { hidden.remove(at: i) } else if devices.count > 1 { hidden.append(sn) }
        if !devices.contains(where: { $0.sn == selectedSN }), let d = devices.first { select(d.sn) }
    }

    var menubarSNs: [String] {
        let live = pinned.filter { sn in devices.contains { $0.sn == sn } }
        return live.isEmpty ? [selectedSN].compactMap { $0 } : live
    }

    func select(_ sn: String) {
        guard sn != selectedSN, !busy else { return }
        selectedSN = sn
        defaults.set(sn, forKey: "selectedSN")
        result = []
        syncEdits(force: true)
    }

    func togglePinned(_ sn: String) {
        var p = menubarSNs
        if let i = p.firstIndex(of: sn) { if p.count > 1 { p.remove(at: i) } } else { p.append(sn) }
        pinned = p
    }

    /// Графік сонця з'являється лише коли задано сервер журналу: `defaults write ua.rafttone.ecoflowbar solarLogHost <ssh-хост>`.
    var solarHost: String? { defaults.string(forKey: "solarLogHost") }

    func loadSolar() async {
        guard let host = solarHost else { return }
        let h = solarHours
        if let r = await SolarHistory.fetch(host: host, hours: h), h == solarHours { solar = r }
    }

    /// Автошвидкість на сервері. nil = невідомо (сервера чи скрипта нема), тоді кнопки «Авто» не показуємо.
    @Published var autoSpeed: Bool?
    @Published var autoBusy = false

    func loadAuto() async {
        guard let host = solarHost, !autoBusy else { return }
        let now = await PiHost.autoSpeed(host)
        if !autoBusy { autoSpeed = now }
    }

    func toggleAuto() async {
        guard let host = solarHost, let on = autoSpeed, !autoBusy else { return }
        autoBusy = true
        defer { autoBusy = false }
        if let now = await PiHost.autoSpeed(host, set: !on) { autoSpeed = now }
        else { result = [L.t("⚠️ Auto: the server did not answer", "⚠️ Авто: сервер не відповів")] }
    }

    var dirty: Bool {
        guard let s = snap, s.supportsControls else { return false }
        return editMax != s.maxSoc || editMin != s.minSoc || editSpeed != s.acChargeW
    }

    /// Останні значення зі станції, з якими синхронізовано чернетку: за ними видно, яке поле людина справді правила.
    private var base: (max: Int?, min: Int?, speed: Int?) = (nil, nil, nil)

    /// Підтягнути поля керування зі станції. Поле, яке людина не чіпала (збігається з попереднім значенням станції),
    /// слідує за станцією, навіть якщо станцію змінили ззовні (автопідсилення зарядки на Pi); те, що вона правила, не затираємо.
    func syncEdits(force: Bool = false) {
        guard let s = snap, !busy else { return }
        // станцію змінив хтось інший (автопідсилення Pi): старе «✓ підтвердила» вже бреше
        if !force, base != (nil, nil, nil), (s.maxSoc, s.minSoc, s.acChargeW) != base { result = [] }
        if force || base == (nil, nil, nil) || !dirtyAgainst(base) {
            if let v = s.maxSoc { editMax = v }
            if let v = s.minSoc { editMin = v }
            if let v = s.acChargeW { editSpeed = v }
        } else {
            if let v = s.maxSoc, editMax == base.max { editMax = v }
            if let v = s.minSoc, editMin == base.min { editMin = v }
            if let v = s.acChargeW, editSpeed == base.speed { editSpeed = v }
        }
        base = (s.maxSoc, s.minSoc, s.acChargeW)
    }

    private func dirtyAgainst(_ b: (max: Int?, min: Int?, speed: Int?)) -> Bool {
        editMax != b.max || editMin != b.min || editSpeed != b.speed
    }

    @discardableResult
    func refresh() async -> Bool {
        guard let cfg = EFConfig.load() else {
            error = L.t("No EcoFlow keys in Keychain", "Немає ключів EcoFlow у Keychain")
            return false
        }
        // Список пристроїв: раз на 10 хв (або поки порожній). Не вдалось і є серійник у Keychain = працюємо з ним.
        if devices.isEmpty || Date().timeIntervalSince(devicesFetched) > 600 {
            do {
                let list = Array(try await EcoFlowAPI.devices(cfg).prefix(Model.maxDevices))
                if !list.isEmpty { allDevices = list; showVisible(); devicesFetched = Date() }
            } catch {
                if devices.isEmpty, let sn = selectedSN ?? cfg.sn { devices = [Device(sn: sn, name: "EcoFlow", online: true, product: "")] }
                else if devices.isEmpty { self.error = error.localizedDescription; return false }
            }
            if devices.isEmpty, let sn = selectedSN ?? cfg.sn { devices = [Device(sn: sn, name: "EcoFlow", online: true, product: "")] }
        }
        if selectedSN == nil || !devices.contains(where: { $0.sn == selectedSN }) {
            selectedSN = (cfg.sn.flatMap { s in devices.first { $0.sn == s }?.sn }) ?? devices.first?.sn
        }
        var firstError: String?
        // Усі пристрої паралельно: у панелі видно заряд кожного, в менюбарі можна закріпити будь-який.
        let results = await withTaskGroup(of: (String, Result<Snapshot, Error>).self) { group -> [(String, Result<Snapshot, Error>)] in
            for d in devices {
                group.addTask {
                    do { return (d.sn, .success(try await EcoFlowAPI.fetch(cfg, sn: d.sn))) }
                    catch { return (d.sn, .failure(error)) }
                }
            }
            var out: [(String, Result<Snapshot, Error>)] = []
            for await r in group { out.append(r) }
            return out
        }
        for (sn, r) in results {
            switch r {
            case .success(let s):
                // список станцій часом каже «офлайн» про живу (29.12.2026); нові дані надійніші за цей прапорець
                if let old = snaps[sn], old.invFields != s.invFields, let i = allDevices.firstIndex(where: { $0.sn == sn }), !allDevices[i].online {
                    allDevices[i].online = true
                    showVisible()
                }
                snaps[sn] = s.keepingAge(of: snaps[sn])
            case .failure(let e): if sn == selectedSN { firstError = e.localizedDescription }
            }
        }
        error = firstError
        // керування є лише в DELTA Pro: обраною тримаємо її, а не станцію, яку тільки читаємо
        if let s = snap, !s.supportsControls, let d = devices.first(where: { snaps[$0.sn]?.supportsControls == true }) { select(d.sn) }
        syncEdits()
        return firstError == nil
    }

    /// Записати лише змінене й ПЕРЕВІРИТИ зчитуванням: «Success» від EcoFlow нічого не доводить.
    func apply() async {
        guard let cfg = EFConfig.load(), let s = snap, s.supportsControls, let sn = selectedSN, !busy else { return }
        busy = true
        result = []
        defer { busy = false }

        struct Job { let name: String; let params: [String: Any]; let target: Int; let read: (Snapshot) -> Int? }
        var jobs: [Job] = []
        let mx = min(Model.maxRange.upperBound, max(Model.maxRange.lowerBound, editMax))
        let mn = min(Model.minRange.upperBound, max(Model.minRange.lowerBound, editMin))
        let sp = min(Model.speedRange.upperBound, max(Model.speedRange.lowerBound, editSpeed))
        if mx != s.maxSoc { jobs.append(Job(name: L.t("Charge to \(mx)%", "Заряджати до \(mx)%"), params: ["cmdSet": 32, "id": 49, "maxChgSoc": mx], target: mx, read: { $0.maxSoc })) }
        if mn != s.minSoc { jobs.append(Job(name: L.t("Discharge to \(mn)%", "Розряджати до \(mn)%"), params: ["cmdSet": 32, "id": 51, "discLvl": mn], target: mn, read: { $0.minSoc })) }
        if sp != s.acChargeW { jobs.append(Job(name: L.t("Charging speed \(sp) W", "Швидкість зарядки \(sp) Вт"), params: ["cmdSet": 32, "id": 69, "slowChgPower": sp], target: sp, read: { $0.acChargeW })) }

        for job in jobs {
            do {
                try await EcoFlowAPI.put(cfg, body: ["sn": sn, "operateType": "TCP", "params": job.params])
            } catch {
                result.append("⚠️ \(job.name): \(error.localizedDescription)")
                continue
            }
            var confirmed = false
            for _ in 0..<10 {                              // станція застосовує не миттєво
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                if let fresh = try? await EcoFlowAPI.fetch(cfg, sn: sn) {
                    snaps[sn] = fresh.keepingAge(of: snaps[sn])
                    if job.read(fresh) == job.target { confirmed = true; break }
                }
            }
            result.append(confirmed ? L.t("✓ \(job.name): confirmed by the station", "✓ \(job.name): станція підтвердила")
                                    : L.t("⚠️ \(job.name): not confirmed within 20 s", "⚠️ \(job.name): станція не підтвердила за 20 с"))
        }
        syncEdits(force: true)
    }
}
