// Standard chess rules. Squares are 0...63 with a1 = 0 and h8 = 63.

public enum PieceColor: Sendable, Hashable {
    case white, black
    public var opposite: PieceColor { self == .white ? .black : .white }
}

public enum PieceKind: Character, Sendable, CaseIterable {
    case pawn = "p", knight = "n", bishop = "b", rook = "r", queen = "q", king = "k"
}

public struct Piece: Sendable, Hashable {
    public var color: PieceColor
    public var kind: PieceKind
    public init(_ color: PieceColor, _ kind: PieceKind) {
        self.color = color
        self.kind = kind
    }
}

public struct Move: Sendable, Hashable {
    public var from: Int
    public var to: Int
    public var promotion: PieceKind?
    public init(from: Int, to: Int, promotion: PieceKind? = nil) {
        self.from = from
        self.to = to
        self.promotion = promotion
    }
    public var uci: String {
        Square.name(from) + Square.name(to) + (promotion.map { String($0.rawValue) } ?? "")
    }
}

public enum Square {
    public static func name(_ s: Int) -> String {
        String(Array("abcdefgh")[s % 8]) + String(s / 8 + 1)
    }
    public static func index(_ name: some StringProtocol) -> Int? {
        let c = Array(name)
        guard c.count == 2, let f = "abcdefgh".firstIndex(of: c[0]),
              let r = c[1].wholeNumberValue, (1...8).contains(r) else { return nil }
        return (r - 1) * 8 + "abcdefgh".distance(from: "abcdefgh".startIndex, to: f)
    }
}

public struct CastlingRights: OptionSet, Sendable, Hashable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let whiteKing = CastlingRights(rawValue: 1)
    public static let whiteQueen = CastlingRights(rawValue: 2)
    public static let blackKing = CastlingRights(rawValue: 4)
    public static let blackQueen = CastlingRights(rawValue: 8)
}

public struct Position: Sendable, Hashable {
    public private(set) var board: [Piece?]
    public private(set) var turn: PieceColor
    public private(set) var castling: CastlingRights
    public private(set) var enPassant: Int?
    public private(set) var halfmoveClock: Int
    public private(set) var fullmoveNumber: Int

    public static let startFEN = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
    public static let start = Position(fen: startFEN)!

    public subscript(_ square: Int) -> Piece? { board[square] }

    // MARK: FEN

    public init?(fen: String) {
        let fields = fen.split(separator: " ").map(String.init)
        guard fields.count >= 2 else { return nil }
        var board = [Piece?](repeating: nil, count: 64)
        let ranks = fields[0].split(separator: "/", omittingEmptySubsequences: false)
        guard ranks.count == 8 else { return nil }
        for (i, rank) in ranks.enumerated() {
            var file = 0
            for ch in rank {
                // ASCII digits only: other Unicode numerals can be huge.
                if let n = ch.wholeNumberValue, ch.isASCII {
                    guard (1...8).contains(n), file + n <= 8 else { return nil }
                    file += n
                } else {
                    guard file < 8, let kind = PieceKind(rawValue: Character(ch.lowercased())) else { return nil }
                    board[(7 - i) * 8 + file] = Piece(ch.isUppercase ? .white : .black, kind)
                    file += 1
                }
            }
            guard file == 8 else { return nil }
        }
        guard fields[1] == "w" || fields[1] == "b" else { return nil }
        self.board = board
        turn = fields[1] == "w" ? .white : .black

        // Keep only the rights that the piece placement still allows.
        var rights: CastlingRights = []
        let flags = fields.count > 2 ? fields[2] : "-"
        func home(_ king: Int, _ rook: Int, _ color: PieceColor) -> Bool {
            board[king] == Piece(color, .king) && board[rook] == Piece(color, .rook)
        }
        if flags.contains("K"), home(4, 7, .white) { rights.insert(.whiteKing) }
        if flags.contains("Q"), home(4, 0, .white) { rights.insert(.whiteQueen) }
        if flags.contains("k"), home(60, 63, .black) { rights.insert(.blackKing) }
        if flags.contains("q"), home(60, 56, .black) { rights.insert(.blackQueen) }
        castling = rights

        enPassant = nil
        halfmoveClock = fields.count > 4 ? max(0, Int(fields[4]) ?? 0) : 0
        fullmoveNumber = fields.count > 5 ? max(1, Int(fields[5]) ?? 1) : 1
        if fields.count > 3, let ep = Square.index(fields[3]), ep / 8 == (turn == .white ? 5 : 2) {
            let pawn = turn == .white ? ep - 8 : ep + 8
            if board[pawn] == Piece(turn.opposite, .pawn), board[ep] == nil { enPassant = ep }
        }

        // Each side needs exactly one king, and the side that moved cannot be in check.
        for color in [PieceColor.white, .black] {
            guard board.filter({ $0 == Piece(color, .king) }).count == 1 else { return nil }
        }
        if (0..<8).contains(where: { board[$0]?.kind == .pawn || board[56 + $0]?.kind == .pawn }) { return nil }
        if isAttacked(kingSquare(turn.opposite), by: turn) { return nil }
    }

    public var fen: String {
        var ranks: [String] = []
        for r in stride(from: 7, through: 0, by: -1) {
            var s = ""
            var empty = 0
            for f in 0..<8 {
                if let p = board[r * 8 + f] {
                    if empty > 0 { s += String(empty); empty = 0 }
                    let c = String(p.kind.rawValue)
                    s += p.color == .white ? c.uppercased() : c
                } else {
                    empty += 1
                }
            }
            if empty > 0 { s += String(empty) }
            ranks.append(s)
        }
        var rights = ""
        if castling.contains(.whiteKing) { rights += "K" }
        if castling.contains(.whiteQueen) { rights += "Q" }
        if castling.contains(.blackKing) { rights += "k" }
        if castling.contains(.blackQueen) { rights += "q" }
        return [ranks.joined(separator: "/"), turn == .white ? "w" : "b",
                rights.isEmpty ? "-" : rights, enPassant.map(Square.name) ?? "-",
                String(halfmoveClock), String(fullmoveNumber)].joined(separator: " ")
    }

    // MARK: Attacks

    private static let knightSteps = [(1, 2), (2, 1), (2, -1), (1, -2), (-1, -2), (-2, -1), (-2, 1), (-1, 2)]
    private static let straight = [(1, 0), (-1, 0), (0, 1), (0, -1)]
    private static let diagonal = [(1, 1), (1, -1), (-1, 1), (-1, -1)]
    private static let allDirections = straight + diagonal

    private static func offset(_ s: Int, _ df: Int, _ dr: Int) -> Int? {
        let f = s % 8 + df, r = s / 8 + dr
        return (0..<8).contains(f) && (0..<8).contains(r) ? r * 8 + f : nil
    }

    public func kingSquare(_ color: PieceColor) -> Int {
        board.firstIndex(of: Piece(color, .king))!
    }

    public func isAttacked(_ square: Int, by color: PieceColor) -> Bool {
        let pawnRank = color == .white ? -1 : 1
        for df in [-1, 1] {
            if let s = Self.offset(square, df, pawnRank), board[s] == Piece(color, .pawn) { return true }
        }
        for (df, dr) in Self.knightSteps {
            if let s = Self.offset(square, df, dr), board[s] == Piece(color, .knight) { return true }
        }
        for (df, dr) in Self.allDirections {
            if let s = Self.offset(square, df, dr), board[s] == Piece(color, .king) { return true }
        }
        for (directions, slider) in [(Self.straight, PieceKind.rook), (Self.diagonal, .bishop)] {
            for (df, dr) in directions {
                var current = square
                while let s = Self.offset(current, df, dr) {
                    if let p = board[s] {
                        if p.color == color && (p.kind == slider || p.kind == .queen) { return true }
                        break
                    }
                    current = s
                }
            }
        }
        return false
    }

    public var isCheck: Bool { isAttacked(kingSquare(turn), by: turn.opposite) }

    // MARK: Move generation

    private func pseudoLegalMoves() -> [Move] {
        var moves: [Move] = []
        for from in 0..<64 {
            guard let piece = board[from], piece.color == turn else { continue }
            func add(_ to: Int) {
                if piece.kind == .pawn && (to / 8 == 0 || to / 8 == 7) {
                    for k in [PieceKind.queen, .rook, .bishop, .knight] {
                        moves.append(Move(from: from, to: to, promotion: k))
                    }
                } else {
                    moves.append(Move(from: from, to: to))
                }
            }
            func step(_ offsets: [(Int, Int)]) {
                for (df, dr) in offsets {
                    if let to = Self.offset(from, df, dr), board[to]?.color != turn { add(to) }
                }
            }
            func slide(_ directions: [(Int, Int)]) {
                for (df, dr) in directions {
                    var current = from
                    while let to = Self.offset(current, df, dr) {
                        if board[to]?.color == turn { break }
                        add(to)
                        if board[to] != nil { break }
                        current = to
                    }
                }
            }
            switch piece.kind {
            case .knight: step(Self.knightSteps)
            case .bishop: slide(Self.diagonal)
            case .rook: slide(Self.straight)
            case .queen: slide(Self.allDirections)
            case .king:
                step(Self.allDirections)
                addCastling(from, into: &moves)
            case .pawn:
                let dir = turn == .white ? 1 : -1
                if let one = Self.offset(from, 0, dir), board[one] == nil {
                    add(one)
                    if from / 8 == (turn == .white ? 1 : 6), let two = Self.offset(from, 0, 2 * dir), board[two] == nil {
                        add(two)
                    }
                }
                for df in [-1, 1] {
                    if let to = Self.offset(from, df, dir),
                       board[to]?.color == turn.opposite || to == enPassant { add(to) }
                }
            }
        }
        return moves
    }

    private func addCastling(_ from: Int, into moves: inout [Move]) {
        let base = turn == .white ? 0 : 56
        let enemy = turn.opposite
        guard from == base + 4, !isAttacked(from, by: enemy) else { return }
        if castling.contains(turn == .white ? .whiteKing : .blackKing),
           board[base + 5] == nil, board[base + 6] == nil,
           !isAttacked(base + 5, by: enemy) {
            moves.append(Move(from: from, to: base + 6))
        }
        if castling.contains(turn == .white ? .whiteQueen : .blackQueen),
           board[base + 1] == nil, board[base + 2] == nil, board[base + 3] == nil,
           !isAttacked(base + 3, by: enemy) {
            moves.append(Move(from: from, to: base + 2))
        }
    }

    public func legalMoves() -> [Move] {
        pseudoLegalMoves().filter { move in
            let next = applying(move)
            return !next.isAttacked(next.kingSquare(turn), by: next.turn)
        }
    }

    /// Applies a move that is at least pseudo-legal in this position.
    public func applying(_ move: Move) -> Position {
        var next = self
        guard var piece = board[move.from] else { return next }
        let isPawn = piece.kind == .pawn
        var isCapture = board[move.to] != nil
        if isPawn && move.to == enPassant {
            next.board[turn == .white ? move.to - 8 : move.to + 8] = nil
            isCapture = true
        }
        if piece.kind == .king && abs(move.to - move.from) == 2 {
            let kingSide = move.to > move.from
            let rookFrom = kingSide ? move.from + 3 : move.from - 4
            let rookTo = kingSide ? move.from + 1 : move.from - 1
            next.board[rookTo] = next.board[rookFrom]
            next.board[rookFrom] = nil
        }
        if let promotion = move.promotion { piece.kind = promotion }
        next.board[move.to] = piece
        next.board[move.from] = nil

        for (square, right) in [(0, CastlingRights.whiteQueen), (7, .whiteKing), (56, .blackQueen), (63, .blackKing)]
        where move.from == square || move.to == square {
            next.castling.remove(right)
        }
        if piece.kind == .king {
            next.castling.subtract(turn == .white ? [.whiteKing, .whiteQueen] : [.blackKing, .blackQueen])
        }

        next.enPassant = isPawn && abs(move.to - move.from) == 16 ? (move.from + move.to) / 2 : nil
        next.halfmoveClock = isPawn || isCapture ? 0 : halfmoveClock + 1
        if turn == .black { next.fullmoveNumber += 1 }
        next.turn = turn.opposite
        return next
    }

    // MARK: Draw detection

    /// True when neither side can possibly give mate.
    public var hasInsufficientMaterial: Bool {
        var minors: [(PieceKind, Int)] = []
        for (square, piece) in board.enumerated() {
            guard let piece, piece.kind != .king else { continue }
            guard piece.kind == .knight || piece.kind == .bishop else { return false }
            minors.append((piece.kind, (square / 8 + square % 8) % 2))
        }
        if minors.count <= 1 { return true }
        // Any number of bishops that all stand on one square color.
        return minors.allSatisfy { $0.0 == .bishop && $0.1 == minors[0].1 }
    }

    /// Identity used for threefold repetition (ignores the move counters).
    public var repetitionKey: String {
        var p = self
        p.halfmoveClock = 0
        p.fullmoveNumber = 1
        // An en passant square only matters if the capture is actually possible.
        if let ep = enPassant, !legalMoves().contains(where: { $0.to == ep && board[$0.from]?.kind == .pawn }) {
            p.enPassant = nil
        }
        return p.fen
    }

    public func perft(_ depth: Int) -> Int {
        if depth == 0 { return 1 }
        return legalMoves().reduce(0) { $0 + applying($1).perft(depth - 1) }
    }
}
