import Foundation

struct EngineInfo: Sendable {
    var depth = 0
    var centipawns: Int?
    var mate: Int?
    var line: [String] = []
}

struct SearchRequest: Sendable {
    var fen: String
    var options: [String: String]
    var go: String
}

enum EngineEvent: Sendable {
    case info(token: Int, EngineInfo)
    case bestMove(token: Int, String)
    case failed(String)
}

/// Talks UCI to one engine process. At most one search runs at a time: a new
/// request stops the old search and starts once the engine has answered it, so
/// replies can never be attributed to the wrong position.
@MainActor
final class UCIEngine {
    var onEvent: (EngineEvent) -> Void = { _ in }

    private var process: Process?
    private var input: FileHandle?
    private var buffer = Data()
    private var ready = false
    private var running: Int?
    private var stopping = false
    private var pending: (token: Int, request: SearchRequest)?
    private var nextToken = 0
    private var generation = 0

    func launch(path: String) {
        shutdown()
        let process = Process()
        let stdin = Pipe(), stdout = Pipe()
        process.executableURL = URL(fileURLWithPath: path)
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice

        let generation = self.generation
        // The handler runs on a private queue; the main queue keeps chunks in order.
        stdout.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.receive(data, generation: generation) }
            }
        }
        do {
            try process.run()
        } catch {
            onEvent(.failed("Could not start the engine at \(path): \(error.localizedDescription)"))
            return
        }
        self.process = process
        input = stdin.fileHandleForWriting
        send("uci")
    }

    func shutdown() {
        generation += 1
        if let process, process.isRunning {
            send("quit")
            process.terminate()
        }
        process = nil
        input = nil
        buffer = Data()
        ready = false
        running = nil
        stopping = false
        pending = nil
    }

    var isAvailable: Bool { process != nil }

    /// Returns the token that this search's events will carry.
    @discardableResult
    func search(_ request: SearchRequest) -> Int {
        nextToken += 1
        pending = (nextToken, request)
        advance()
        return nextToken
    }

    func stop() {
        pending = nil
        if running != nil && !stopping {
            stopping = true
            send("stop")
        }
    }

    private func advance() {
        guard ready, let next = pending else { return }
        if running != nil {
            if !stopping {
                stopping = true
                send("stop")
            }
            return
        }
        pending = nil
        running = next.token
        stopping = false
        for (name, value) in next.request.options.sorted(by: { $0.key < $1.key }) {
            send("setoption name \(name) value \(value)")
        }
        send("position fen \(next.request.fen)")
        send(next.request.go)
    }

    private func send(_ command: String) {
        try? input?.write(contentsOf: Data((command + "\n").utf8))
    }

    private func receive(_ data: Data, generation: Int) {
        guard generation == self.generation else { return }
        if data.isEmpty {
            shutdown()
            onEvent(.failed("The engine quit unexpectedly."))
            return
        }
        buffer.append(data)
        while let newline = buffer.firstIndex(of: 0x0A) {
            let line = String(decoding: buffer[buffer.startIndex..<newline], as: UTF8.self)
            buffer.removeSubrange(buffer.startIndex...newline)
            handle(line.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    private func handle(_ line: String) {
        let words = line.split(separator: " ").map(String.init)
        switch words.first {
        case "uciok":
            send("isready")
        case "readyok":
            ready = true
            advance()
        case "info":
            guard let token = running, !stopping, let info = Self.parse(words) else { return }
            onEvent(.info(token: token, info))
        case "bestmove":
            guard let token = running else { return }
            let wasStopped = stopping
            running = nil
            stopping = false
            // A stopped search's move is stale; only deliver moves we still want.
            if !wasStopped && words.count > 1 { onEvent(.bestMove(token: token, words[1])) }
            advance()
        default:
            break
        }
    }

    private static func parse(_ words: [String]) -> EngineInfo? {
        var info = EngineInfo()
        var i = 1
        while i < words.count {
            let next = i + 1 < words.count ? words[i + 1] : ""
            switch words[i] {
            case "depth": info.depth = Int(next) ?? 0; i += 1
            case "multipv": if next != "1" { return nil }; i += 1
            case "lowerbound", "upperbound": return nil
            case "cp": info.centipawns = Int(next); i += 1
            case "mate": info.mate = Int(next); i += 1
            case "pv": info.line = Array(words[(i + 1)...]); i = words.count
            case "string": return nil
            default: break
            }
            i += 1
        }
        return info.centipawns == nil && info.mate == nil ? nil : info
    }
}
