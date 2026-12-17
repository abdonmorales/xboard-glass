import Foundation

extension Position {
    /// Standard algebraic notation for a legal move.
    public func san(for move: Move) -> String {
        guard let piece = self[move.from] else { return move.uci }
        var text = ""
        if piece.kind == .king && abs(move.to - move.from) == 2 {
            text = move.to > move.from ? "O-O" : "O-O-O"
        } else {
            let capture = self[move.to] != nil || (piece.kind == .pawn && move.to == enPassant)
            let file = String(Square.name(move.from).prefix(1))
            if piece.kind == .pawn {
                if capture { text = file }
            } else {
                text = String(piece.kind.rawValue).uppercased()
                let rivals = legalMoves().filter {
                    $0.to == move.to && $0.from != move.from && self[$0.from] == piece
                }
                if !rivals.isEmpty {
                    if !rivals.contains(where: { $0.from % 8 == move.from % 8 }) {
                        text += file
                    } else if !rivals.contains(where: { $0.from / 8 == move.from / 8 }) {
                        text += String(move.from / 8 + 1)
                    } else {
                        text += Square.name(move.from)
                    }
                }
            }
            if capture { text += "x" }
            text += Square.name(move.to)
            if let promotion = move.promotion { text += "=" + String(promotion.rawValue).uppercased() }
        }
        let next = applying(move)
        if next.isCheck { text += next.legalMoves().isEmpty ? "#" : "+" }
        return text
    }

    /// Reads SAN, tolerating common variants: zeros in castling, over-disambiguation,
    /// long algebraic (e2e4, Ng1-f3) and lowercase promotion letters.
    public func move(san: String) -> Move? {
        let text = san.replacingOccurrences(of: "e.p.", with: "").filter { !"+#!?=".contains($0) }
        let legal = legalMoves()
        let castle = text.replacingOccurrences(of: "0", with: "O")
        if castle == "O-O" || castle == "O-O-O" {
            return legal.first {
                self[$0.from]?.kind == .king && $0.to - $0.from == (castle == "O-O" ? 2 : -2)
            }
        }
        guard let match = text.wholeMatch(of: /([KQRBN])?([a-h])?([1-8])?[x:\-]?([a-h][1-8])([QRBNqrbn])?/),
              let to = Square.index(match.4) else { return nil }
        let kind = match.1.flatMap { PieceKind(rawValue: Character($0.lowercased())) }
        let file = match.2.flatMap { "abcdefgh".firstIndex(of: $0.first!) }
            .map { "abcdefgh".distance(from: "abcdefgh".startIndex, to: $0) }
        let rank = match.3.flatMap { Int($0) }.map { $0 - 1 }
        let promotion = match.5.flatMap { PieceKind(rawValue: Character($0.lowercased())) }
        // With no piece letter it is a pawn, unless the whole origin square is given.
        let wanted = kind ?? (file != nil && rank != nil ? nil : .pawn)
        let found = legal.filter { move in
            move.to == to && move.promotion == promotion
                && (wanted == nil || self[move.from]?.kind == wanted)
                && (file == nil || move.from % 8 == file)
                && (rank == nil || move.from / 8 == rank)
        }
        return found.count == 1 ? found[0] : nil
    }

    public func move(uci: String) -> Move? {
        legalMoves().first { $0.uci == uci }
    }

    /// Writes a sequence of engine (UCI) moves as numbered SAN, stopping at the first illegal one.
    public func line(uci: [String]) -> String {
        var position = self
        var words: [String] = []
        for text in uci {
            guard let move = position.move(uci: text) else { break }
            if position.turn == .white {
                words.append("\(position.fullmoveNumber).")
            } else if words.isEmpty {
                words.append("\(position.fullmoveNumber)…")
            }
            words.append(position.san(for: move))
            position = position.applying(move)
        }
        return words.joined(separator: " ")
    }
}

public enum PGN {
    public struct Document: Sendable {
        public var tags: [String: String]
        public var game: Game
    }

    public enum Failure: Error, LocalizedError {
        case badFEN, badMove(String), noGame, openComment
        public var errorDescription: String? {
            switch self {
            case .badFEN: "The starting position in this file is not a legal chess position."
            case .badMove(let m): "“\(m)” is not a legal move at that point in the game."
            case .noGame: "The file contains no chess game."
            case .openComment: "A comment in this file is never closed."
            }
        }
    }

    /// Reads the main line of the first game. Comments and variations are skipped.
    public static func read(_ text: String) throws -> Document {
        var tags: [String: String] = [:]
        var movetext = ""
        var braceDepth = false
        for rawLine in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if !braceDepth && line.hasPrefix("%") { continue }
            if !braceDepth && line.hasPrefix("[") {
                if !movetext.trimmingCharacters(in: .whitespaces).isEmpty { break } // next game
                for match in line.matches(of: /\[(\w+)\s+"((?:\\.|[^"\\])*)"\s*\]/) {
                    tags[String(match.1)] = String(match.2)
                        .replacingOccurrences(of: "\\\"", with: "\"")
                        .replacingOccurrences(of: "\\\\", with: "\\")
                }
                continue
            }
            // Strip comments here so a brace comment can span lines.
            for ch in line {
                if braceDepth {
                    if ch == "}" { braceDepth = false }
                } else if ch == "{" {
                    braceDepth = true
                    movetext.append(" ")
                } else if ch == ";" {
                    break
                } else {
                    movetext.append(ch)
                }
            }
            movetext.append(" ")
        }

        if braceDepth { throw Failure.openComment }

        let start: Position
        if let fen = tags["FEN"] {
            guard let p = Position(fen: fen) else { throw Failure.badFEN }
            start = p
        } else {
            start = .start
        }

        var game = Game(start: start)
        var variation = 0
        let spaced = movetext.replacingOccurrences(of: "(", with: " ( ")
            .replacingOccurrences(of: ")", with: " ) ")
        for token in spaced.split(whereSeparator: \.isWhitespace) {
            var word = String(token)
            if word == "(" { variation += 1; continue }
            if word == ")" { variation = max(0, variation - 1); continue }
            if variation > 0 || word.hasPrefix("$") || word == "e.p." { continue }
            if ["1-0", "0-1", "1/2-1/2", "*"].contains(word) { break }
            if let number = word.prefixMatch(of: /\d+\.+/) { word.removeSubrange(number.range) }
            if word.allSatisfy({ ".!?".contains($0) }) { continue }
            guard let move = game.last.move(san: word) else { throw Failure.badMove(word) }
            game.append(move)
        }
        if tags.isEmpty && game.plyCount == 0 { throw Failure.noGame }
        return Document(tags: tags, game: game)
    }

    public static func write(_ game: Game, tags: [String: String]) -> String {
        var all = tags
        let result = all["Result"] ?? "*"
        all["Result"] = result
        if game.start != .start {
            all["SetUp"] = "1"
            all["FEN"] = game.start.fen
        }
        let roster = ["Event", "Site", "Date", "Round", "White", "Black", "Result"]
        let order = roster + all.keys.filter { !roster.contains($0) }.sorted()
        var out = ""
        for key in order {
            let value = (all[key] ?? "?")
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
            out += "[\(key) \"\(value)\"]\n"
        }
        out += "\n"
        var words: [String] = []
        for (i, san) in game.san.enumerated() {
            let position = game.positions[i]
            if position.turn == .white {
                words.append("\(position.fullmoveNumber).")
            } else if i == 0 {
                words.append("\(position.fullmoveNumber)...")
            }
            words.append(san)
        }
        words.append(result)
        var line = ""
        for word in words {
            if line.count + word.count + 1 > 80 {
                out += line + "\n"
                line = ""
            }
            line += line.isEmpty ? word : " " + word
        }
        return out + line + "\n"
    }
}
