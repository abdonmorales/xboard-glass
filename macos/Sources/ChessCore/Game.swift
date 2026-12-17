public enum GameResult: Sendable, Equatable {
    case whiteWins(String), blackWins(String), draw(String)

    public var pgn: String {
        switch self {
        case .whiteWins: "1-0"
        case .blackWins: "0-1"
        case .draw: "1/2-1/2"
        }
    }
    public var headline: String {
        switch self {
        case .whiteWins: "White wins"
        case .blackWins: "Black wins"
        case .draw: "Draw"
        }
    }
    public var reason: String {
        switch self {
        case .whiteWins(let r), .blackWins(let r), .draw(let r): r
        }
    }
}

/// The main line of one game.
public struct Game: Sendable {
    public private(set) var positions: [Position]
    public private(set) var moves: [Move] = []
    public private(set) var san: [String] = []

    public init(start: Position = .start) {
        positions = [start]
    }

    public var start: Position { positions[0] }
    public var last: Position { positions[positions.count - 1] }
    public var plyCount: Int { moves.count }

    /// Appends a legal move. Returns false and changes nothing if it is illegal.
    @discardableResult
    public mutating func append(_ move: Move) -> Bool {
        let position = last
        guard position.legalMoves().contains(move) else { return false }
        san.append(position.san(for: move))
        moves.append(move)
        positions.append(position.applying(move))
        return true
    }

    public mutating func truncate(to ply: Int) {
        guard ply >= 0, ply < moves.count else { return }
        moves.removeLast(moves.count - ply)
        san.removeLast(san.count - ply)
        positions.removeLast(positions.count - ply - 1)
    }

    /// The result that the rules force in the final position, if any.
    public var forcedResult: GameResult? {
        let position = last
        if position.legalMoves().isEmpty {
            if position.isCheck {
                return position.turn == .white ? .blackWins("Checkmate") : .whiteWins("Checkmate")
            }
            return .draw("Stalemate")
        }
        if position.hasInsufficientMaterial { return .draw("Insufficient material") }
        if position.halfmoveClock >= 100 { return .draw("Fifty-move rule") }
        let key = position.repetitionKey
        if positions.filter({ $0.repetitionKey == key }).count >= 3 { return .draw("Threefold repetition") }
        return nil
    }
}
