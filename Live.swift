// Підписка MQTT на станції акаунта: поки є слухач, станція шле дані в хмару щокілька секунд, і звичайний REST живий.
// Без слухача DELTA 2 мовчить годинами. Те саме робить solar-log/ecoflow_live.py на Pi, але Pi живиться від станції
// й зникає разом із нею (28.12.2026), тому застосунок слухає і сам. Лише читання; вміст не розбираємо, його віддає REST.

import Foundation
import Network

final class LiveFeed {
    private static let keepalive: UInt16 = 60
    private let queue = DispatchQueue(label: "ecoflow.live")
    private var lastBytes = Date(), lastData = Date()      // торкаємось лише з queue

    static func text(_ s: String) -> Data {
        let b = Data(s.utf8)
        return Data([UInt8(b.count >> 8), UInt8(b.count & 255)]) + b
    }

    static func packet(_ kind: UInt8, _ body: Data = Data()) -> Data {
        var out = Data([kind]), n = body.count
        repeat {
            let b = UInt8(n & 127)
            n >>= 7
            out.append(b | (n > 0 ? 128 : 0))
        } while n > 0
        return out + body
    }

    /// Власний ідентифікатор кожного Mac: однакові витісняли б одне одного, а нові щоразу EcoFlow обмежує.
    private static var clientID: String {
        let d = UserDefaults.standard
        if let id = d.string(forKey: "liveClientID") { return id }
        let id = "efbar-" + UUID().uuidString.prefix(8)
        d.set(id, forKey: "liveClientID")
        return id
    }

    /// Слухати, поки застосунок працює. `onData`: пішли перші дані нової сесії.
    func run(onData: @escaping @Sendable () -> Void) async {
        var pause: UInt64 = 5
        while !Task.isCancelled {
            let start = Date()
            do { try await session(onData: onData) } catch { NSLog("EcoFlow live: %@", error.localizedDescription) }
            pause = Date().timeIntervalSince(start) > 60 ? 5 : min(300, pause * 2)
            try? await Task.sleep(nanoseconds: pause * 1_000_000_000)
        }
    }

    /// Одна сесія; завершується сама, коли зв'язок обірвався (сон Mac), станції мовчать 5 хв або минула година (свіжий список станцій).
    private func session(onData: @escaping @Sendable () -> Void) async throws {
        guard let cfg = EFConfig.load() else { throw EFError.msg("no keys") }
        let devices = try await EcoFlowAPI.devices(cfg)
        let cert = try await EcoFlowAPI.certification(cfg)
        let c = NWConnection(host: .init(cert.host), port: cert.port, using: .tls)
        defer { c.cancel() }
        c.start(queue: queue)
        let start = Date()
        let watchdog = Task { [queue] in                   // receive сам не має тайм-ауту
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 20_000_000_000)
                queue.async {
                    let dead = Date().timeIntervalSince(self.lastBytes) > 90 || Date().timeIntervalSince(self.lastData) > 300
                    if dead || Date().timeIntervalSince(start) > 3600 { c.cancel() } else { c.send(content: Self.packet(0xC0), completion: .idempotent) }
                }
            }
        }
        defer { watchdog.cancel() }
        queue.sync { lastBytes = start; lastData = start }

        let hello = Self.text("MQTT") + Data([4, 0xC2, 0, UInt8(Self.keepalive)])
            + Self.text(Self.clientID) + Self.text(cert.account) + Self.text(cert.password)
        c.send(content: Self.packet(0x10, hello), completion: .idempotent)
        let ack = try await receive(c, min: 4, max: 4)
        guard ack[ack.startIndex] == 0x20, ack[ack.startIndex + 3] == 0 else { throw EFError.msg("broker refused the connection") }
        let topics = devices.reduce(Data([0, 1])) { $0 + Self.text("/open/\(cert.account)/\($1.sn)/quota") + Data([0]) }
        c.send(content: Self.packet(0x82, topics), completion: .idempotent)

        var told = false
        while true {
            let d = try await receive(c, min: 1, max: 65536)
            let real = d.count > 16                          // не відповідь на ping чи підписку
            queue.sync { lastBytes = Date(); if real { lastData = Date() } }
            if real, !told { told = true; onData() }
        }
    }

    private func receive(_ c: NWConnection, min: Int, max: Int) async throws -> Data {
        try await withCheckedThrowingContinuation { k in
            c.receive(minimumIncompleteLength: min, maximumLength: max) { d, _, _, e in
                if let d, d.count >= min { k.resume(returning: d) } else { k.resume(throwing: e ?? EFError.msg("connection closed")) }
            }
        }
    }
}
