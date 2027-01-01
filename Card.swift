// Картка по кліку (SwiftUI у NSPopover): за мотивами застосунку EcoFlow, але українською, і «Вхід» лише зовнішній.

import SwiftUI
import Charts

extension Color {
    static let efGreen = Color(red: 0.20, green: 0.80, blue: 0.45)
    static let efOrange = Color(red: 1.0, green: 0.69, blue: 0.16)
    static let efBlue = Color(red: 0.27, green: 0.42, blue: 0.96)
}

// MARK: - Дрібні елементи

private struct Tile<Content: View>: View {
    let content: Content
    init(@ViewBuilder _ c: () -> Content) { content = c() }
    var body: some View {
        content
            .padding(.horizontal, 10).padding(.vertical, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)      // плитки одного рядка однакові заввишки
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.07)))
    }
}

/// Власна кнопка замість системної: однаково поводиться в popover і в офскрін-рендері.
private struct Chip: View {
    let title: String
    var filled = false
    var tint: Color = .efGreen
    var enabled = true
    var small = false
    let action: () -> Void
    var body: some View {
        Text(title).lineLimit(1).fixedSize()
            .font(.system(size: small ? 11 : 12, weight: .semibold, design: .rounded))
            .foregroundStyle(filled && enabled ? Color.black.opacity(0.85) : (enabled ? Color.primary : Color.secondary))
            .padding(.horizontal, small ? 6 : 11).padding(.vertical, small ? 3 : 5)
            .background(Capsule().fill(filled && enabled ? tint : Color.primary.opacity(0.10)))
            .contentShape(Capsule())
            .onTapGesture { if enabled { action() } }
    }
}

private struct RoundButton: View {
    let symbol: String
    var enabled = true
    var size: CGFloat = 22
    let action: () -> Void
    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 10, weight: .bold))
            .frame(width: size, height: size)
            .background(Circle().fill(Color.primary.opacity(0.10)))
            .opacity(enabled ? 1 : 0.35)
            .contentShape(Circle())
            .onTapGesture { if enabled { action() } }
    }
}

/// Шкала заряду з двома ручками меж: тягни «Розряд до» (0…30) і «Заряд до» (50…100) прямо по батареї, плавно по 1%.
/// Змінене лише ПРОПОНУЄТЬСЯ (про це кажуть кнопки «Застосувати»/«Скасувати»); у станцію піде після «Застосувати».
private struct BatteryBar: View {
    let soc: Double
    @Binding var minSoc: Int
    @Binding var maxSoc: Int
    var pending = false
    var enabled = true
    var showLimits = true
    var draggable = true                       // false = межі лише видно, ручок нема
    @State private var active: Int?            // 0 = нижня ручка, 1 = верхня

    private let barH: CGFloat = 24

    var body: some View {
        GeometryReader { g in
            let w = g.size.width
            let x: (Double) -> CGFloat = { CGFloat(min(100, max(0, $0))) / 100 * w }
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(0.09))
                    .frame(height: barH)
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(LinearGradient(colors: [Color.efGreen.opacity(0.95), Color.efGreen.opacity(0.62)], startPoint: .top, endPoint: .bottom))
                    .frame(width: max(12, x(soc)), height: barH)
                    .overlay(alignment: .top) {
                        Capsule().fill(Color.white.opacity(0.35)).frame(height: 1.2).padding(.horizontal, 6).padding(.top, 2)
                    }
                if showLimits {
                dash(at: x(Double(minSoc)))
                dash(at: x(Double(maxSoc)))
                }
                // поточний заряд
                HStack(spacing: 3) {
                    Image(systemName: "arrowtriangle.up.fill").font(.system(size: 6)).foregroundStyle(.secondary)
                    Text(verbatim: "\(Int(soc.rounded()))%").font(.system(size: 11, weight: .semibold, design: .rounded))
                }
                .fixedSize()
                .position(x: min(max(x(soc), 22), w - 22), y: barH + 10)
                if showLimits {
                label(L.t("Discharge to", "Розряд до"), minSoc, leading: true).offset(x: min(max(x(Double(minSoc)) + 7, 0), w - 96), y: barH + 22)
                label(L.t("Charge to", "Заряд до"), maxSoc, leading: false).offset(x: min(max(x(Double(maxSoc)) - 103, 0), w - 96), y: barH + 22)
                }
                if showLimits && draggable {
                knob(at: x(Double(minSoc)), isActive: active == 0)
                knob(at: x(Double(maxSoc)), isActive: active == 1)
                Rectangle().fill(Color.clear).contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { v in
                            guard enabled else { return }
                            if active == nil {
                                active = abs(v.startLocation.x - x(Double(minSoc))) <= abs(v.startLocation.x - x(Double(maxSoc))) ? 0 : 1
                            }
                            let pct = Int((v.location.x / max(w, 1) * 100).rounded())          // крок 1%
                            if active == 0 { minSoc = min(30, max(0, pct)) } else { maxSoc = min(100, max(50, pct)) }
                        }
                        .onEnded { _ in active = nil })
                }
            }
        }
        .frame(height: showLimits ? barH + 40 : barH + 22)
    }

    private func dash(at x: CGFloat) -> some View {
        Path { p in p.move(to: CGPoint(x: x, y: barH)); p.addLine(to: CGPoint(x: x, y: barH + 36)) }
            .stroke(Color.secondary.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
    }

    private func knob(at x: CGFloat, isActive: Bool) -> some View {
        Capsule()
            .fill(Color.white)
            .overlay(Capsule().stroke(Color.black.opacity(0.28), lineWidth: 0.8))
            .frame(width: isActive ? 8 : 6, height: barH + 8)
            .shadow(color: .black.opacity(0.35), radius: 1.5, y: 0.5)
            .position(x: x, y: barH / 2)
    }

    private func label(_ title: String, _ value: Int, leading: Bool) -> some View {
        HStack(spacing: 4) {
            Text(title).font(.system(size: 10)).foregroundStyle(.secondary)
            Text(verbatim: "\(value)%").font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(Color.primary)
        }
        .fixedSize()
        .frame(width: 96, alignment: leading ? .leading : .trailing)
    }
}

// MARK: - Графік сонця

private struct SolarTile: View {
    @ObservedObject var model: Model
    let nowW: Double
    let nowV: Double
    let carW: Double
    let surplus: Bool
    var stale = false
    @State private var hoverT: Date?                       // час під курсором на графіку

    private var hoverPoint: (t: Date, solar: Double, load: Double)? {
        guard let h = hoverT, let s = model.solar else { return nil }
        return s.points.min { abs($0.t.timeIntervalSince(h)) < abs($1.t.timeIntervalSince(h)) }
    }

    private var title: [String] { [L.t("1 h", "1 год"), L.t("6 h", "6 год"), L.t("24 h", "24 год"), L.t("3 d", "3 дн"), L.t("7 d", "7 дн"), L.t("30 d", "30 дн")] }

    var body: some View {
        Tile {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(L.t("Solar", "Сонце")).font(.system(size: 12, weight: .medium)).foregroundStyle(surplus ? Color.efGreen : Color.efOrange)
                    if let p = hoverPoint {                         // наведення на графік: значення точки під курсором
                        Text(verbatim: "\(Int(p.solar.rounded())) \(L.w)").font(.system(size: 15, weight: .bold, design: .rounded)).monospacedDigit()
                        Text(verbatim: p.t.formatted(model.solarHours <= 24 ? .dateTime.hour().minute() : .dateTime.day().month(.defaultDigits).hour().minute()))
                            .font(.system(size: 12, weight: .medium, design: .rounded)).monospacedDigit().foregroundStyle(.secondary)
                        Spacer()
                        Text(verbatim: L.t("load", "спож.") + " \(Int(p.load.rounded())) \(L.w)").font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
                    } else {
                        Text(verbatim: stale ? "–" : "\(Int(nowW.rounded())) \(L.w)").font(.system(size: 15, weight: .bold, design: .rounded)).monospacedDigit()
                        Text(verbatim: stale ? "" : "\(Int(nowV.rounded())) " + L.t("V", "В")).font(.system(size: 12, weight: .medium, design: .rounded)).monospacedDigit().foregroundStyle(.secondary)
                        Spacer()
                        if let wh = model.solar?.wh {
                            Text(verbatim: energy(wh))
                                .font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                    }
                }
                chart.frame(height: 78)
                if let s = model.solar, carW > 0 || !s.car.isEmpty {
                    HStack(spacing: 5) {
                        Circle().fill(Color.efBlue).frame(width: 6, height: 6)
                        Text(L.t("Car", "Авто")).font(.system(size: 11, weight: .medium))
                        if carW > 0, !stale { Text(verbatim: "\(Int(carW.rounded())) \(L.w)").font(.system(size: 11, weight: .semibold, design: .rounded)).monospacedDigit() }
                        Spacer()
                        Text(verbatim: energy(s.carWh)).font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
                HStack(spacing: 4) {
                    ForEach(Array(SolarHistory.hoursChoices.enumerated()), id: \.offset) { i, h in
                        Chip(title: title[i], filled: model.solarHours == h, tint: .efOrange, small: true) { model.solarHours = h }
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .task(id: model.solarHours) {                      // поки картка на екрані: оновлювати раз на хвилину
            while !Task.isCancelled {
                await model.loadSolar()
                await model.loadAuto()
                try? await Task.sleep(nanoseconds: 60_000_000_000)
            }
        }
    }

    private func energy(_ wh: Double) -> String {
        wh >= 1000 ? String(format: "%.1f ", wh / 1000) + L.t("kWh", "кВт·год") : "\(Int(wh.rounded())) " + L.t("Wh", "Вт·год")
    }

    /// Криву сонця ріжемо на відрізки: зелений, де сонце більше за споживання, жовтий інакше. На перетині додаємо точку, щоб колір мінявся без стрибка.
    /// Розрив у журналі (даних не було) рве криву, а не тягне її навскіс.
    static func runs(_ pts: [(t: Date, solar: Double, load: Double)], gap: TimeInterval = .infinity) -> [(green: Bool, pts: [(t: Date, w: Double)])] {
        var out: [(green: Bool, pts: [(t: Date, w: Double)])] = []
        var prev: (t: Date, solar: Double, load: Double)?
        for p in pts {
            let g = p.solar > p.load
            if let q = prev, p.t.timeIntervalSince(q.t) > gap {
                out.append((g, []))
            } else if let q = prev, (q.solar > q.load) != g {
                let d0 = q.solar - q.load, d1 = p.solar - p.load
                let f = d0 / (d0 - d1)                                    // частка шляху до перетину
                let cross = (t: q.t.addingTimeInterval(p.t.timeIntervalSince(q.t) * f), w: q.solar + (p.solar - q.solar) * f)
                out[out.count - 1].pts.append(cross)
                out.append((g, [cross]))
            } else if prev == nil {
                out.append((g, []))
            }
            out[out.count - 1].pts.append((p.t, p.solar))
            prev = p
        }
        return out
    }

    @ViewBuilder private var chart: some View {
        if let s = model.solar {
            let top = max(100, (s.points.flatMap { [$0.solar, $0.load] } + s.car.map(\.w) + [0]).max()! * 1.1)
            Chart {
                ForEach(Array(SolarTile.runs(s.points, gap: s.gap).enumerated()), id: \.offset) { i, run in
                    let c = run.green ? Color.efGreen : Color.efOrange
                    ForEach(Array(run.pts.enumerated()), id: \.offset) { _, p in
                        AreaMark(x: .value("t", p.t), yStart: .value("0", 0), yEnd: .value("W", p.w), series: .value("run", "sun\(i)"))
                            .foregroundStyle(LinearGradient(colors: [c.opacity(0.55), c.opacity(0.05)], startPoint: .top, endPoint: .bottom))
                        LineMark(x: .value("t", p.t), y: .value("W", p.w), series: .value("run", "sun\(i)")).foregroundStyle(c)
                    }
                }
                ForEach(Array(SolarTile.runs(s.car.map { ($0.t, $0.w, 0) }, gap: s.gap).enumerated()), id: \.offset) { i, run in      // авто: окремим кольором
                    ForEach(Array(run.pts.enumerated()), id: \.offset) { _, p in
                        AreaMark(x: .value("t", p.t), yStart: .value("0", 0), yEnd: .value("W", p.w), series: .value("run", "car\(i)"))
                            .foregroundStyle(Color.efBlue.opacity(0.35))
                        LineMark(x: .value("t", p.t), y: .value("W", p.w), series: .value("run", "car\(i)")).foregroundStyle(Color.efBlue)
                    }
                    if run.pts.count == 1, let p = run.pts.first {                 // одна точка лінії не дає
                        PointMark(x: .value("t", p.t), y: .value("W", p.w)).symbolSize(12).foregroundStyle(Color.efBlue)
                    }
                }
                ForEach(Array(s.loadRuns.enumerated()), id: \.offset) { _, p in          // споживання станції, пунктиром
                    LineMark(x: .value("t", p.t), y: .value("W", p.load), series: .value("run", "load\(p.run)"))
                        .foregroundStyle(Color.secondary.opacity(0.8)).lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }
                if let p = hoverPoint {
                    RuleMark(x: .value("t", p.t)).foregroundStyle(Color.primary.opacity(0.35)).lineStyle(StrokeStyle(lineWidth: 1))
                    PointMark(x: .value("t", p.t), y: .value("W", p.solar)).symbolSize(24).foregroundStyle(p.solar > p.load ? Color.efGreen : Color.efOrange)
                }
            }
            .chartOverlay { proxy in
                GeometryReader { geo in
                    Rectangle().fill(.clear).contentShape(Rectangle())
                        .onContinuousHover { phase in
                            guard case .active(let loc) = phase, let f = proxy.plotFrame else { hoverT = nil; return }
                            hoverT = proxy.value(atX: loc.x - geo[f].origin.x, as: Date.self)
                        }
                }
            }
            .chartXScale(domain: s.since...s.now)
            .chartYScale(domain: 0...top)
            .chartPlotStyle { $0.clipped() }               // точка поза періодом (збитий годинник Pi) не вилазить за плитку
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                    AxisGridLine().foregroundStyle(Color.primary.opacity(0.08))
                    AxisValueLabel(format: model.solarHours <= 24 ? .dateTime.hour().minute() : model.solarHours <= 168 ? .dateTime.weekday(.abbreviated) : .dateTime.day().month(.defaultDigits))
                }
            }
            .chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in
                    AxisGridLine().foregroundStyle(Color.primary.opacity(0.08))
                    AxisValueLabel()
                }
            }
        } else {
            Text(L.t("Loading…", "Завантажую…")).font(.system(size: 11)).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

// MARK: - Напруга мережі (той самий журнал і період, що в «Сонці»)

private struct GridTile: View {
    @ObservedObject var model: Model
    let s: Snapshot
    @State private var hoverT: Date?

    private var hoverPoint: (t: Date, v: Double, lo: Double, hi: Double)? {
        guard let h = hoverT, let pts = model.solar?.volts, !pts.isEmpty else { return nil }
        return pts.min { abs($0.t.timeIntervalSince(h)) < abs($1.t.timeIntervalSince(h)) }
    }

    /// Відрізки без розривів: відключення (довше за 3 відра) рве лінію, а не тягне її навскіс.
    private func runs(_ h: SolarHistory) -> [[(t: Date, v: Double, lo: Double, hi: Double)]] {
        var out: [[(t: Date, v: Double, lo: Double, hi: Double)]] = []
        for p in h.volts {
            if let last = out.last?.last, p.t.timeIntervalSince(last.t) <= h.gap { out[out.count - 1].append(p) } else { out.append([p]) }
        }
        return out
    }

    var body: some View {
        Tile {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(L.t("Grid", "Мережа")).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                    if let p = hoverPoint {
                        Text(verbatim: "\(Int(p.v.rounded())) " + L.t("V", "В")).font(.system(size: 15, weight: .bold, design: .rounded)).monospacedDigit()
                        Text(verbatim: p.t.formatted(model.solarHours <= 24 ? .dateTime.hour().minute() : .dateTime.day().month(.defaultDigits).hour().minute()))
                            .font(.system(size: 12, weight: .medium, design: .rounded)).monospacedDigit().foregroundStyle(.secondary)
                        Spacer()
                        Text(verbatim: "\(Int(p.lo.rounded()))–\(Int(p.hi.rounded())) " + L.t("V", "В")).font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
                    } else if s.stale {
                        Text(verbatim: "–").font(.system(size: 15, weight: .bold, design: .rounded)).foregroundStyle(.secondary)
                        Spacer()
                    } else if s.grid {
                        Text(verbatim: "\(Int(s.acInV.rounded())) " + L.t("V", "В")).font(.system(size: 15, weight: .bold, design: .rounded)).monospacedDigit()
                            .foregroundStyle(s.gridVBad ? Color.efOrange : Color.primary)
                        Spacer()
                        if let all = model.solar?.volts, !all.isEmpty {
                            Text(verbatim: L.t("min", "мін") + " \(Int((all.map(\.lo).min() ?? 0).rounded())) · " + L.t("max", "макс") + " \(Int((all.map(\.hi).max() ?? 0).rounded()))")
                                .font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
                        }
                    } else {
                        Text(L.t("off", "немає")).font(.system(size: 15, weight: .bold, design: .rounded)).foregroundStyle(.secondary)
                        Spacer()
                    }
                }
                chart.frame(minHeight: 64, idealHeight: 64, maxHeight: .infinity)
            }
        }
    }

    @ViewBuilder private var chart: some View {
        if let h = model.solar, !h.volts.isEmpty {
            let lo = min(200, h.volts.map(\.lo).min() ?? 200) - 5, hi = max(245, h.volts.map(\.hi).max() ?? 245) + 5
            Chart {
                RuleMark(y: .value("V", 230)).foregroundStyle(Color.secondary.opacity(0.5)).lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                ForEach(Array(runs(h).enumerated()), id: \.offset) { i, run in
                    ForEach(Array(run.enumerated()), id: \.offset) { _, p in        // смуга мін…макс у відрі + середня лінія
                        AreaMark(x: .value("t", p.t), yStart: .value("lo", p.lo), yEnd: .value("hi", p.hi), series: .value("run", i))
                            .foregroundStyle(Color.efOrange.opacity(0.25))
                        LineMark(x: .value("t", p.t), y: .value("V", p.v), series: .value("run", i)).foregroundStyle(Color.efOrange)
                    }
                    if run.count == 1, let p = run.first {                       // одна точка лінії не дає
                        PointMark(x: .value("t", p.t), y: .value("V", p.v)).symbolSize(12).foregroundStyle(Color.efOrange)
                    }
                }
                if let p = hoverPoint {
                    RuleMark(x: .value("t", p.t)).foregroundStyle(Color.primary.opacity(0.35)).lineStyle(StrokeStyle(lineWidth: 1))
                    PointMark(x: .value("t", p.t), y: .value("V", p.v)).symbolSize(24).foregroundStyle(Color.efOrange)
                }
            }
            .chartOverlay { proxy in
                GeometryReader { geo in
                    Rectangle().fill(.clear).contentShape(Rectangle())
                        .onContinuousHover { phase in
                            guard case .active(let loc) = phase, let f = proxy.plotFrame else { hoverT = nil; return }
                            hoverT = proxy.value(atX: loc.x - geo[f].origin.x, as: Date.self)
                        }
                }
            }
            .chartXScale(domain: h.since...h.now)
            .chartYScale(domain: lo...hi)
            .chartPlotStyle { $0.clipped() }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                    AxisGridLine().foregroundStyle(Color.primary.opacity(0.08))
                    AxisValueLabel(format: model.solarHours <= 24 ? .dateTime.hour().minute() : model.solarHours <= 168 ? .dateTime.weekday(.abbreviated) : .dateTime.day().month(.defaultDigits))
                }
            }
            .chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in
                    AxisGridLine().foregroundStyle(Color.primary.opacity(0.08))
                    AxisValueLabel()
                }
            }
        } else {
            Text(model.solar == nil ? L.t("Loading…", "Завантажую…") : L.t("No grid voltage logged in this period yet", "За цей період напруги мережі в журналі ще нема"))
                .font(.system(size: 11)).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

// MARK: - Картка

struct CardView: View {
    @ObservedObject var model: Model
    var opaque = false                       // для офскрін-рендеру: суцільний фон замість матеріалу popover
    var onRefresh: () -> Void = {}
    var onQuit: () -> Void = {}

    private static let columnW: CGFloat = 296

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if model.devices.isEmpty {
                Text(model.error ?? L.t("Loading…", "Завантажую…")).foregroundStyle(.secondary)
                    .frame(width: Self.columnW, alignment: .leading)
            } else if model.devices.count > 3 {              // більше трьох на екран не влізе: гортаємо вбік
                ScrollView(.horizontal) { stations }.frame(width: 3 * Self.columnW + 2 * Self.gap)
            } else {
                stations
            }
            footer
        }
        .padding(12)
        .fixedSize()
        .background(opaque ? Color(nsColor: .windowBackgroundColor) : Color.clear)
    }

    private static let gap: CGFloat = 16
    private var hasCharts: Bool { model.solarHost != nil || model.solar != nil }

    /// Станції стовпчиками, блоки рядками спільної сітки: однакові блоки завжди на одному рівні.
    private var stations: some View {
        let many = model.devices.count > 1
        return Grid(alignment: .topLeading, horizontalSpacing: Self.gap, verticalSpacing: 8) {
            GridRow { ForEach(model.devices) { header($0).frame(width: Self.columnW) } }
            row { _, s in hero(s) }
            if model.devices.contains(where: { model.snaps[$0.sn]?.stale == true }) {
                row { _, s in Text(s.stale ? staleText(s) : " ").font(.system(size: 11)).foregroundStyle(.secondary) }
            }
            row { d, s in
                let edits = d.sn == model.selectedSN          // чернетка меж і швидкості одна: для обраної станції
                BatteryBar(soc: s.soc ?? 0, minSoc: edits ? $model.editMin : .constant(s.minSoc ?? 0), maxSoc: edits ? $model.editMax : .constant(s.maxSoc ?? 100),
                           pending: edits && model.dirty, enabled: edits && s.supportsControls && !model.busy,
                           showLimits: s.minSoc != nil && s.maxSoc != nil, draggable: edits && s.supportsControls)
            }
            row { _, s in flows(s).opacity(s.stale ? 0.4 : 1) }
            if !many, hasCharts, let s = model.snap {
                GridRow { solarTile(s) }
                GridRow { GridTile(model: model, s: s) }
            }
            row { _, s in if s.supportsControls || s.readsPorts { ports(s).opacity(s.stale ? 0.4 : 1) } }
            row { d, s in if s.acChargeW != nil { speedTile(s, edits: d.sn == model.selectedSN && s.supportsControls) } }
            row { d, s in
                if s.supportsControls, d.sn == model.selectedSN {
                    applyRow
                } else if s.supportsControls {
                    Chip(title: L.t("Control this station", "Керувати цією станцією"), enabled: !model.busy) { model.select(d.sn) }
                } else {
                    Text(L.t("Read-only for this model", "Цю модель лише читаємо")).font(.system(size: 10)).foregroundStyle(.secondary)
                }
            }
            if many, hasCharts, let s = model.snap {          // журнал один, тож графіки спільним рядом
                Text(L.t("History: ", "Історія: ") + model.title).font(.system(size: 11)).foregroundStyle(.secondary)
                GridRow {
                    solarTile(s).frame(width: Self.columnW)
                    GridTile(model: model, s: s).frame(width: Self.columnW)
                }
            }
        }
        .fixedSize()
    }

    private func row<V: View>(@ViewBuilder _ cell: @escaping (Device, Snapshot) -> V) -> some View {
        GridRow {
            ForEach(model.devices) { d in
                Group {
                    if let s = model.snaps[d.sn] { cell(d, s) }
                }
                .frame(width: Self.columnW, alignment: .topLeading)
            }
        }
    }

    private func solarTile(_ s: Snapshot) -> some View {
        SolarTile(model: model, nowW: s.solarW, nowV: s.fromCar ? 0 : s.panelV, carW: s.fromCar ? s.dcInW : 0, surplus: s.solarSurplus, stale: s.stale)
    }

    // — шапка стовпчика
    private func header(_ d: Device) -> some View {
        let s = model.snaps[d.sn]
        return HStack(spacing: 6) {
            Text(d.name).font(.system(size: 13, weight: .semibold, design: .rounded)).lineLimit(1)
            Circle().fill(s?.stale ?? true ? Color.efOrange : Color.efGreen).frame(width: 6, height: 6)
            Spacer()
            if let t = s?.tempC {
                Label(String(Int(t.rounded())) + " °C", systemImage: "thermometer.medium")
                    .font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
            }
        }
    }

    // — запас часу
    private func hero(_ s: Snapshot) -> some View {
        let (label, mins, text) = heroParts(s)
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(label).font(.system(size: 12)).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                if let m = mins {
                    let h = Int(m) / 60, mm = Int(m) % 60
                    if h > 0 { big(String(h)); unit(L.hour) }
                    big(h > 0 ? String(format: "%02d", mm) : String(mm)); unit(L.minute)
                } else {
                    big(text ?? "–", long: true)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(height: 34, alignment: .bottom)               // «1 хв» і «Заряджається» різного кегля, рядок однаковий
    }

    private func heroParts(_ s: Snapshot) -> (String, Double?, String?) {
        if s.stale { return (L.t("Battery", "Заряд"), nil, L.t("No fresh data", "Нема свіжих даних")) }
        if s.netCharging {           // чистий заряд: вхід більший за споживання (сонце 80 Вт при навантаженні 260 = розряд)
            if (s.soc ?? 0) >= 99 { return (L.t("Battery", "Заряд"), nil, L.t("Full", "Повний")) }
            if let m = s.toFullMin, m > 0, m < 48 * 60 { return (L.t("To full", "До повної"), m, nil) }
            return (L.t("Battery", "Заряд"), nil, L.t("Charging", "Заряджається"))
        }
        // вхід покриває споживання (повна, мережа йде напряму на навантаження): станція дає запас на тижні
        if s.externalInW > 5 && s.externalInW >= s.shownOutW - 5 {
            return (L.t("Battery", "Заряд"), nil, (s.soc ?? 0) >= 99 ? L.t("Full", "Повний") : L.t("Not discharging", "Не розряджається"))
        }
        // DELTA 2 на мережі: вхід станції 0 Вт, бо батарея повна, а дрібне навантаження вона не показує
        if s.grid, let b = s.batteryW, b > -30 {
            return (L.t("Battery", "Заряд"), nil, (s.soc ?? 0) >= 95 ? L.t("Full", "Повний") : L.t("Not discharging", "Не розряджається"))
        }
        if let m = s.remainMin, m > 0, m < 96 * 60 { return (L.t("Remaining", "Залишилось"), m, nil) }
        return (L.t("Remaining", "Залишилось"), nil, L.t("unreliable estimate", "оцінка недостовірна"))
    }

    private func staleText(_ s: Snapshot) -> String {
        let m = max(1, Int(Date().timeIntervalSince(s.fetched) / 60))
        let ago = m < 60 ? L.t("\(m) min", "\(m) хв") : L.t("\(m / 60) h \(m % 60) min", "\(m / 60) год \(m % 60) хв")
        return L.t("Silent for \(ago), last known values below", "Мовчить \(ago), нижче останні відомі дані")
    }

    private func big(_ t: String, long: Bool = false) -> some View {
        Text(verbatim: t).font(.system(size: long ? 16 : 28, weight: .heavy, design: .rounded)).monospacedDigit()
    }
    private func unit(_ t: String) -> some View {
        Text(t).font(.system(size: 12, weight: .medium, design: .rounded)).foregroundStyle(.secondary).padding(.trailing, 4)
    }

    // — вхід / вихід
    private func flows(_ s: Snapshot) -> some View {
        HStack(alignment: .top, spacing: 10) {
            flow(L.t("Input", "Вхід"), watts: s.externalInW, note: inputNote(s), color: .secondary, line: Color.primary.opacity(0.15))
            flow(L.t("Output", "Вихід"), watts: s.shownOutW, note: outputNote(s), color: .efOrange, line: .efOrange)
        }
    }

    private func flow(_ title: String, watts: Double, note: String, color: Color, line: Color) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(color)
                Spacer()
                Text(note).font(.system(size: 10)).foregroundStyle(.secondary)
            }
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(verbatim: String(Int(watts.rounded()))).font(.system(size: 22, weight: .bold, design: .rounded)).monospacedDigit()
                Text(L.w).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Rectangle().fill(line).frame(height: 1.5)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func outputNote(_ s: Snapshot) -> String {
        if s.batteryTransferW > 0 { return L.t("→ battery \(Int(s.batteryTransferW.rounded()))", "→ батарея \(Int(s.batteryTransferW.rounded()))") }
        if s.batteryW != nil, s.grid, s.acOutW == 0 { return L.t("small AC load hidden", "дрібне AC не видно") }
        return s.outFromBattery ? L.t("incl. station", "разом зі станцією") : ""
    }

    private func inputNote(_ s: Snapshot) -> String {
        if s.charging {
            var parts: [String] = []
            if s.acInW > 5 { parts.append(L.t("grid", "мережа")) }
            if s.dcInW > 5 { parts.append(s.fromCar ? L.t("car", "авто") + " \(String(format: "%.1f", s.panelV)) " + L.t("V", "В") : L.t("solar", "сонце")) }
            return parts.joined(separator: " + ")
        }
        if s.stale { return "" }                 // за старими даними не можна казати, чи є світло
        if s.grid { return L.t("mains", "мережа") + " \(Int(s.acInV.rounded())) " + L.t("V", "В") }
        return L.t("no mains", "мережі немає")
    }

    // — порти (AC і решта в одній плитці)
    private func ports(_ s: Snapshot) -> some View {
        let items: [(String, Double)] = [("USB-A", s.usb1), ("USB-A", s.usb2), ("FAST", s.qc1), ("FAST", s.qc2),
                                         ("Type-C", s.c1), ("Type-C", s.c2), ("12V DC", s.dc12W), ("12V 30A", s.carW)]
        return Tile {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text("AC").font(.system(size: 11)).foregroundStyle(.secondary)
                    Text(verbatim: "\(Int(s.acOutW.rounded())) \(L.w)")
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        .foregroundStyle(s.acOutW > 0 ? Color.efOrange : Color.primary)
                    Spacer()
                    if s.xboost {
                        Text("X-Boost").font(.system(size: 9, weight: .semibold))
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(Capsule().fill(Color.efBlue)).foregroundStyle(.white)
                    }
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 4), spacing: 4) {
                    ForEach(Array(items.enumerated()), id: \.offset) { _, it in
                        HStack(spacing: 3) {
                            Text(it.0).font(.system(size: 9)).foregroundStyle(.secondary).lineLimit(1)
                            Text(verbatim: String(Int(it.1.rounded())))
                                .font(.system(size: 10, weight: .semibold, design: .rounded))
                                .foregroundStyle(it.1 > 0 ? Color.efOrange : Color.secondary.opacity(0.8))
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
    }

    // — керування: межі тягнуться по шкалі, тут швидкість і «Застосувати»
    private func speedTile(_ s: Snapshot, edits: Bool) -> some View {
        Tile {
            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    Text(L.t("Charging speed", "Швидкість зарядки")).font(.system(size: 12))
                    Spacer()
                    if edits {
                        RoundButton(symbol: "minus", enabled: model.editSpeed > Model.speedRange.lowerBound && !model.busy) {
                            model.editSpeed = max(Model.speedRange.lowerBound, model.editSpeed - 100)
                        }
                    }
                    Text(verbatim: "\(edits ? model.editSpeed : s.acChargeW ?? 0) \(L.w)").font(.system(size: 12, weight: .semibold, design: .rounded)).monospacedDigit()
                        .frame(minWidth: edits ? 58 : nil, minHeight: 22)
                    if edits {
                        RoundButton(symbol: "plus", enabled: model.editSpeed < Model.speedRange.upperBound && !model.busy) {
                            model.editSpeed = min(Model.speedRange.upperBound, model.editSpeed + 100)
                        }
                    }
                }
                if edits {
                    HStack(spacing: 5) {
                        ForEach([500, 1000, 1500, 2900], id: \.self) { w in
                            Chip(title: String(w), filled: model.editSpeed == w, small: true) { model.editSpeed = w }
                        }
                        Spacer(minLength: 0)
                        if let on = model.autoSpeed {
                            Chip(title: L.t("Auto", "Авто"), filled: on, enabled: !model.autoBusy, small: true) { Task { await model.toggleAuto() } }
                                .help(on ? L.t("The server picks the charging speed. Click to set it yourself", "Швидкість підбирає сервер. Натисни, щоб ставити самому")
                                         : L.t("You set the charging speed. Click to let the server pick it", "Швидкість ставиш ти. Натисни, щоб підбирав сервер"))
                        }
                    }
                }
            }
        }
    }

    private var applyRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                if model.dirty || model.busy {
                    Chip(title: model.busy ? L.t("Applying…", "Застосовую…") : L.t("Apply", "Застосувати"), filled: true, enabled: model.dirty && !model.busy) {
                        Task { await model.apply() }
                    }
                    if !model.busy { Chip(title: L.t("Cancel", "Скасувати")) { model.syncEdits(force: true) } }
                } else {
                    Text(L.t("Drag the limits on the battery", "Тягни межі на шкалі заряду")).font(.system(size: 10)).foregroundStyle(.secondary)
                }
                Spacer()
            }
            ForEach(Array(model.result.enumerated()), id: \.offset) { _, line in
                Text(line).font(.system(size: 10)).foregroundStyle(line.hasPrefix("✓") ? Color.efGreen : Color.efOrange)
            }
        }
    }

    // — підвал
    private var footer: some View {
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                if let e = model.error { Text("⚠️ \(e)").font(.system(size: 10)).foregroundStyle(Color.efOrange) }
                let shown = model.devices.compactMap { model.snaps[$0.sn] }
                if let t = shown.map(\.fetched).max() {
                    Text((shown.allSatisfy(\.stale) ? L.t("Data is stale, last at ", "Дані застаріли, останні о ") : L.t("Updated at ", "Оновлено о ")) + Self.clock.string(from: t))
                        .font(.system(size: 10)).foregroundStyle(.secondary)
                }
            }
            Spacer()
            RoundButton(symbol: "arrow.clockwise", action: onRefresh)
            RoundButton(symbol: "power", action: onQuit)
        }
    }

    static let clock: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss"; return f
    }()
}
