import Testing
@testable import ChessCore

// Node counts from the Chess Programming Wiki "Perft Results" page.
@Test(arguments: [
    (Position.startFEN, 4, 197_281),
    ("r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1", 3, 97_862),
    ("8/2p5/3p4/KP5r/1R3p1k/8/4P1P1/8 w - - 0 1", 4, 43_238),
    ("r3k2r/Pppp1ppp/1b3nbN/nP6/BBP1P3/q4N2/Pp1P2PP/R2Q1RK1 w kq - 0 1", 3, 9_467),
    ("rnbq1k1r/pp1Pbppp/2p5/8/2B5/8/PPP1NnPP/RNBQK2R w KQ - 1 8", 3, 62_379),
])
func perft(fen: String, depth: Int, nodes: Int) throws {
    #expect(try #require(Position(fen: fen)).perft(depth) == nodes)
}

private func play(_ sans: [String], from start: Position = .start) throws -> Game {
    var game = Game(start: start)
    for san in sans {
        let move = try #require(game.last.move(san: san), "illegal \(san)")
        game.append(move)
    }
    return game
}

@Test func checkmate() throws {
    let game = try play(["f3", "e5", "g4", "Qh4#"])
    #expect(game.san.last == "Qh4#")
    #expect(game.forcedResult == .blackWins("Checkmate"))
}

@Test func threefoldRepetition() throws {
    let game = try play(["Nf3", "Nf6", "Ng1", "Ng8", "Nf3", "Nf6", "Ng1", "Ng8"])
    #expect(game.forcedResult == .draw("Threefold repetition"))
}

@Test func pgnRoundTrip() throws {
    let game = try play(["e4", "e5", "Nf3", "Nc6", "Bb5", "a6", "Ba4", "Nf6", "O-O"])
    let text = PGN.write(game, tags: ["White": "A \"quoted\" name"])
    let read = try PGN.read(text)
    #expect(read.game.moves == game.moves)
    #expect(read.tags["White"] == "A \"quoted\" name")
}

@Test func pgnSkipsCommentsAndVariations() throws {
    let text = """
    [Event "x"]

    1.e4 {a comment
    over two lines} e5 (1...c5 2.Nf3 (2.c3)) 2. Nf3! $1 ; rest of line
    2...Nc6 *

    [Event "second game"]

    1. d4 *
    """
    #expect(try PGN.read(text).game.san == ["e4", "e5", "Nf3", "Nc6"])
}

@Test func pgnRejectsIllegalMove() {
    #expect(throws: PGN.Failure.self) { try PGN.read("1. e5 *") }
}

@Test(arguments: ["", "8/8/8/8/8/8/8/8 w - - 0 1", "k7/8/8/8/8/8/8/K6P w - - 0 1", "not a fen"])
func rejectsBadFEN(fen: String) {
    #expect(Position(fen: fen) == nil)
}

@Test func rejectsHugeUnicodeNumerals() {
    let rank = String(repeating: "京", count: 1000)
    #expect(Position(fen: "\(rank)/8/8/8/8/8/8/8 w - - 0 1") == nil)
}

@Test(arguments: ["e2e4", "e2-e4", "Ng1f3", "Ngf3", "N1f3", "g1f3"])
func tolerantSAN(text: String) {
    #expect(Position.start.move(san: text) != nil)
}

@Test func lowercasePromotion() throws {
    let position = try #require(Position(fen: "8/P6k/8/8/8/8/8/K7 w - - 0 1"))
    for text in ["a8=q", "a8q", "a7a8q"] {
        #expect(position.move(san: text)?.promotion == .queen)
    }
}

@Test func pgnOpenCommentAndSharedTagLine() throws {
    #expect(throws: PGN.Failure.self) { try PGN.read("1. e4 {never closed e5") }
    let tags = try PGN.read("[White \"A\"] [Black \"B\"]\n\n1. e4 *").tags
    #expect(tags["White"] == "A" && tags["Black"] == "B")
}
