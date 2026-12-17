import AppKit
import ChessCore
import Observation
import UniformTypeIdentifiers

enum Opponent: String, CaseIterable, Identifiable {
    case engine = "Computer", human = "Another Person"
    var id: Self { self }
}

enum TimeControl: String, CaseIterable, Identifiable {
    case none = "Untimed", blitz = "5 min + 3 s", rapid = "10 min", classical = "15 min + 10 s"
    var id: Self { self }
    var seconds: Double? {
        switch self {
        case .none: nil
        case .blitz: 300
        case .rapid: 600
        case .classical: 900
        }
    }
    var increment: Double {
        switch self {
        case .blitz: 3
        case .classical: 10
        default: 0
        }
    }
}

struct GameSetup {
    var opponent = Opponent.engine
    var humanColor = PieceColor.white
    var elo = 1600.0
    var fullStrength = false
    var timeControl = TimeControl.none
}

struct Analysis {
    var depth = 0
    var score = ""
    var whiteShare = 0.5
    var line = ""
}

@MainActor @Observable
final class GameModel {
    private(set) var game = Game()
    /// The ply shown on the board; equal to `game.plyCount` when following the game.
    private(set) var viewPly = 0
    private(set) var setup = GameSetup()
    private(set) var result: GameResult?
    private(set) var analysis = Analysis()
    private(set) var thinking = false
    private(set) var remaining: [PieceColor: Double] = [:]
    private(set) var tags: [String: String] = [:]

    var selection: Int?
    var pendingPromotion: (from: Int, to: Int)?
    var flipped = false
    var analyzing = false {
        didSet {
            guard analyzing != oldValue else { return }
            if analyzing && !engine.isAvailable { startEngine() } else { refreshEngine() }
        }
    }
    var showNewGame = false
    var showInspector = true
    var errorMessage: String?
    var resultDismissed = false
    var hasUnsavedMoves = false
    private(set) var engineFailed = false
    /// The position the engine is choosing its move in, if it is.
    @ObservationIgnored private var thinkingFEN: String?

    @ObservationIgnored private let engine = UCIEngine()
    @ObservationIgnored private var searchToken = 0
    @ObservationIgnored private var searchPosition = Position.start
    @ObservationIgnored private var clock: Task<Void, Never>?
    @ObservationIgnored private var lastTick = ContinuousClock.now

    /// Saved only once the engine has answered, so a bad choice is not reused.
    var enginePath: String

    var position: Position { game.positions[viewPly] }
    var atEnd: Bool { viewPly == game.plyCount }
    var lastMove: Move? { viewPly > 0 ? game.moves[viewPly - 1] : nil }
    var isEngineTurn: Bool {
        setup.opponent == .engine && result == nil && game.last.turn != setup.humanColor
    }
    var targets: Set<Int> {
        guard let selection else { return [] }
        return Set(position.legalMoves().filter { $0.from == selection }.map(\.to))
    }

    init() {
        let candidates = ["/opt/homebrew/bin/stockfish", "/usr/local/bin/stockfish", "/usr/local/games/stockfish"]
        let saved = UserDefaults.standard.string(forKey: "enginePath")
        enginePath = saved.flatMap { FileManager.default.isExecutableFile(atPath: $0) ? $0 : nil }
            ?? candidates.first { FileManager.default.isExecutableFile(atPath: $0) } ?? ""
        engine.onEvent = { [weak self] in self?.handle($0) }
        startEngine()
    }

    func startEngine() {
        guard !enginePath.isEmpty else {
            errorMessage = "No chess engine found. Install Stockfish (brew install stockfish) or choose one in Settings."
            return
        }
        engineFailed = false
        thinkingFEN = nil
        // Its clock waits until the engine has answered.
        if setup.opponent == .engine { stopClock() }
        engine.launch(path: enginePath)
        refreshEngine()
    }

    // MARK: Moving

    /// The human may move the side to play, except when it is the engine's turn.
    func canMove(from square: Int) -> Bool {
        guard let piece = position[square], piece.color == position.turn else { return false }
        if atEnd {
            if result != nil { return false }
            if isEngineTurn { return false }
        } else if setup.opponent == .engine && position.turn != setup.humanColor {
            return false
        }
        return true
    }

    func tap(_ square: Int) {
        if let selection, targets.contains(square) {
            attemptMove(from: selection, to: square)
        } else if canMove(from: square) && selection != square {
            selection = square
        } else {
            selection = nil
        }
    }

    func attemptMove(from: Int, to: Int) {
        guard canMove(from: from) else { return }
        let moves = position.legalMoves().filter { $0.from == from && $0.to == to }
        if moves.count > 1 {
            pendingPromotion = (from, to)
        } else if let move = moves.first {
            play(move)
        }
        selection = nil
    }

    func promote(to kind: PieceKind) {
        guard let p = pendingPromotion, canMove(from: p.from) else { return }
        pendingPromotion = nil
        play(Move(from: p.from, to: p.to, promotion: kind))
    }

    /// A move made by hand on the position shown.
    private func play(_ move: Move) {
        if !atEnd {
            // Replaying the next move of the game just steps forward.
            if move == game.moves[viewPly] {
                show(ply: viewPly + 1)
                return
            }
            guard confirm("Replace the later moves?",
                          "The moves after this position will be removed from the game.",
                          action: "Replace") else { return }
            tick()
            let wasOver = result != nil
            game.truncate(to: viewPly)
            result = nil
            tags["Result"] = nil
            if wasOver { startClock() }
        }
        commit(move)
    }

    /// Adds a move to the end of the game, for whoever is to move there.
    private func commit(_ move: Move) {
        // Charge the mover first; their flag may already have fallen.
        tick()
        guard result == nil else { return }
        let following = atEnd
        let mover = game.last.turn
        guard game.append(move) else { return }
        result = nil
        tags["Result"] = nil
        if following { viewPly = game.plyCount }
        hasUnsavedMoves = true
        if remaining[mover] != nil { remaining[mover]! += setup.timeControl.increment }
        if let forced = game.forcedResult { finish(forced) }
        refreshEngine()
    }

    // MARK: Navigation

    func show(ply: Int) {
        let ply = min(max(ply, 0), game.plyCount)
        guard ply != viewPly else { return }
        viewPly = ply
        selection = nil
        pendingPromotion = nil
        refreshEngine()
    }

    func takeBack() {
        guard game.plyCount > 0 else { return }
        tick()
        var ply = game.plyCount - 1
        // Against the computer, return to the last position where it was your move.
        if setup.opponent == .engine && ply > 0 && game.positions[ply].turn != setup.humanColor { ply -= 1 }
        game.truncate(to: ply)
        viewPly = ply
        result = nil
        tags["Result"] = nil
        resultDismissed = false
        selection = nil
        pendingPromotion = nil
        hasUnsavedMoves = true
        startClock()
        refreshEngine()
    }

    // MARK: Game lifecycle

    func newGame(_ newSetup: GameSetup) {
        setup = newSetup
        reset(to: Game())
        flipped = newSetup.opponent == .engine && newSetup.humanColor == .black
        tags = [:]
        if let seconds = newSetup.timeControl.seconds {
            remaining = [.white: seconds, .black: seconds]
            startClock()
        }
        refreshEngine()
    }

    private func reset(to newGame: Game) {
        engine.stop()
        engine.newGame()
        thinkingFEN = nil
        stopClock()
        remaining = [:]
        game = newGame
        viewPly = newGame.plyCount
        result = nil
        resultDismissed = false
        selection = nil
        pendingPromotion = nil
        analysis = Analysis()
        thinking = false
        hasUnsavedMoves = false
    }

    func resign() {
        guard result == nil else { return }
        let loser = setup.opponent == .engine ? setup.humanColor : game.last.turn
        finish(loser == .white ? .blackWins("White resigned") : .whiteWins("Black resigned"))
        refreshEngine()
    }

    private func finish(_ outcome: GameResult) {
        result = outcome
        resultDismissed = false
        pendingPromotion = nil
        stopClock()
        tags["Result"] = outcome.pgn
        if game.plyCount > 0 { hasUnsavedMoves = true }
    }

    // MARK: Clock

    // No time passes while the game's window is closed.
    func windowClosed() { stopClock() }
    func windowOpened() {
        if !engineFailed || setup.opponent == .human { startClock() }
    }

    private func stopClock() {
        clock?.cancel()
        clock = nil
    }

    private func startClock() {
        stopClock()
        guard !remaining.isEmpty, result == nil else { return }
        lastTick = .now
        clock = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                if Task.isCancelled { return }
                self?.tick()
            }
        }
    }

    private func tick() {
        let now = ContinuousClock.now
        let elapsed = (now - lastTick) / .seconds(1)
        lastTick = now
        let side = game.last.turn
        guard clock != nil, result == nil, let left = remaining[side] else { return }
        remaining[side] = max(0, left - elapsed)
        if left - elapsed <= 0 {
            // No win on time against a bare king.
            let winner = side.opposite
            let bare = !(0..<64).contains { game.last[$0].map { $0.color == winner && $0.kind != .king } ?? false }
            if bare {
                finish(.draw("Time expired, but no mating material"))
            } else {
                finish(winner == .white ? .whiteWins("Black ran out of time") : .blackWins("White ran out of time"))
            }
            refreshEngine()
        }
    }

    // MARK: Engine

    /// Decides what the engine should be doing now.
    private func refreshEngine() {
        analysis = Analysis()
        guard engine.isAvailable else {
            thinking = false
            return
        }
        // The engine keeps working on its move while you look back through the game.
        if isEngineTurn {
            thinking = true
            if thinkingFEN == game.last.fen { return }
            thinkingFEN = game.last.fen
            var options = ["UCI_LimitStrength": setup.fullStrength ? "false" : "true"]
            if !setup.fullStrength { options["UCI_Elo"] = String(Int(setup.elo)) }
            var go = "go movetime 1000"
            if let w = remaining[.white], let b = remaining[.black] {
                let inc = Int(setup.timeControl.increment * 1000)
                go = "go wtime \(max(1, Int(w * 1000))) btime \(max(1, Int(b * 1000))) winc \(inc) binc \(inc)"
            }
            start(SearchRequest(fen: game.last.fen, options: options, go: go))
            return
        }
        thinking = false
        thinkingFEN = nil
        if analyzing && !position.legalMoves().isEmpty {
            start(SearchRequest(fen: position.fen, options: ["UCI_LimitStrength": "false"], go: "go infinite"))
        } else {
            engine.stop()
        }
    }

    private func start(_ request: SearchRequest) {
        searchPosition = Position(fen: request.fen) ?? position
        searchToken = engine.search(request)
    }

    private func handle(_ event: EngineEvent) {
        switch event {
        case .ready:
            UserDefaults.standard.set(enginePath, forKey: "enginePath")
            if clock == nil { startClock() }
        case .info(let token, let info):
            // While you review during the engine's turn, its search is about another position.
            guard token == searchToken, !thinking || atEnd else { return }
            let sign = searchPosition.turn == .white ? 1 : -1
            var next = Analysis(depth: info.depth)
            if let mate = info.mate {
                next.score = (mate * sign > 0 ? "+" : "−") + "M\(abs(mate))"
                next.whiteShare = mate * sign > 0 ? 1 : 0
            } else if let cp = info.centipawns {
                let white = Double(cp * sign) / 100
                next.score = String(format: "%+.2f", white)
                next.whiteShare = 1 / (1 + exp(-white / 2))
            }
            next.line = searchPosition.line(uci: info.line)
            analysis = next
        case .bestMove(let token, let text):
            guard token == searchToken, thinking, isEngineTurn else { return }
            guard let move = game.last.move(uci: text) else {
                engine.shutdown()
                handle(.failed("The engine answered with a move that is not legal here (\(text))."))
                return
            }
            thinking = false
            thinkingFEN = nil
            commit(move)
        case .failed(let message):
            engineFailed = true
            thinking = false
            thinkingFEN = nil
            // Nobody loses on time because their opponent broke.
            if setup.opponent == .engine { stopClock() }
            analyzing = false
            errorMessage = message
        }
    }

    // MARK: Files and clipboard

    func open() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "pgn") ?? .plainText, .plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        open(url)
    }

    private func confirm(_ title: String, _ detail: String, action: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: action).hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// Asks before replacing a game that has unsaved moves.
    func confirmDiscard() -> Bool {
        !hasUnsavedMoves || confirm("Discard the current game?", "Its moves have not been saved.", action: "Discard")
    }

    func open(_ url: URL) {
        guard confirmDiscard() else { return }
        do {
            let data = try Data(contentsOf: url)
            // Older PGN files are Latin-1.
            let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
            let document = try PGN.read(text)
            load(document.game, tags: document.tags)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Loaded games are for review and study: both sides are played by hand.
    private func load(_ loaded: Game, tags newTags: [String: String]) {
        setup = GameSetup(opponent: .human)
        reset(to: loaded)
        tags = newTags
        if let forced = loaded.forcedResult {
            result = forced
            resultDismissed = true
        }
        viewPly = 0
        flipped = false
        refreshEngine()
    }

    func save() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "pgn") ?? .plainText]
        panel.nameFieldStringValue = "game.pgn"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        var all = tags
        let date = DateFormatter()
        date.locale = Locale(identifier: "en_US_POSIX")
        date.dateFormat = "yyyy.MM.dd"
        if all["Date"] == nil { all["Date"] = date.string(from: .now) }
        if all["Event"] == nil { all["Event"] = "Casual game" }
        if all["White"] == nil { all["White"] = name(of: .white) }
        if all["Black"] == nil { all["Black"] = name(of: .black) }
        do {
            try PGN.write(game, tags: all).write(to: url, atomically: true, encoding: .utf8)
            hasUnsavedMoves = false
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func copyFEN() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(position.fen, forType: .string)
    }

    func pastePosition() {
        let text = NSPasteboard.general.string(forType: .string)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if let pasted = Position(fen: text) {
            guard confirmDiscard() else { return }
            load(Game(start: pasted), tags: [:])
        } else if let document = try? PGN.read(text), document.game.plyCount > 0 {
            guard confirmDiscard() else { return }
            load(document.game, tags: document.tags)
        } else {
            errorMessage = "The clipboard does not contain a FEN position or a PGN game."
        }
    }

    func name(of color: PieceColor) -> String {
        if let tag = tags[color == .white ? "White" : "Black"], tag != "?" { return tag }
        if setup.opponent == .engine {
            if color == setup.humanColor { return "You" }
            return setup.fullStrength ? "Stockfish" : "Stockfish (\(Int(setup.elo)))"
        }
        return color == .white ? "White" : "Black"
    }
}
