import XCTest

@MainActor
final class PracticeTests: XCTestCase {
    func testNoCardsAndFinishSession() async throws {
        let finished = Fixture.session.replacingOccurrences(of: #""finished_at":null"#, with: #""finished_at":"now","finish_reason":"interrupted""#)
        let f = try Fixture([.init("POST", "practice/sessions/", 204), .init("POST", "practice/sessions/", 201, Fixture.session),
                             .init("POST", "practice/sessions/s/finish", 200, finished)])
        let manager = PracticeManager(library: f.library, deck: "d", mode: .forward)
        try await manager.open()
        XCTAssertNil(manager.progress)
        try await manager.open()
        try await manager.finish()
        XCTAssertNil(manager.progress?.session.nextCard)
        await f.server.verify()
    }

    func testLostAcknowledgementSurvivesReopenAndIsReconciled() async throws {
        let accepted = Fixture.session.replacingOccurrences(of: #""grade":null"#, with: #""grade":4"#)
            .replacingOccurrences(of: #""answered":0,"successful":0"#, with: #""answered":1,"successful":1"#)
            .replacingOccurrences(of: #""finished_at":null"#, with: #""finished_at":"now""#)
        let f = try Fixture([.init("POST", "practice/sessions/", 201, Fixture.session),
                             .init("POST", "practice/sessions/s/answers/", 0),
                             .init("GET", "practice/sessions/s", 200, accepted),
                             .init("GET", "decks/d/cards/c", 200, Fixture.card)])
        let first = PracticeManager(library: f.library, deck: "d", mode: .forward)
        try await first.open()
        do { try await first.rate(XCTUnwrap(first.progress?.session.nextCard), grade: .good); XCTFail("Expected lost response") }
        catch is URLError {}
        let reopened = PracticeManager(library: f.library, deck: "d", mode: .forward)
        try reopened.restore()
        XCTAssertEqual(reopened.progress?.pending["sc"]?.grade, .good)
        try await reopened.open()
        XCTAssertTrue(reopened.progress?.pending.isEmpty == true)
        XCTAssertEqual(reopened.progress?.session.successful, 1)
        await f.server.verify()
    }

    func testRetryPreservesEventIdAndAppliesServerSchedule() async throws {
        let event = "761CFC8B-285B-472C-842F-DE2D3D6A907C"
        let review = """
        {"event_id":"\(event.lowercased())","session_card_id":"sc","accepted_at":"now","grade":4,
         "ef":"2.50","interval":3,"repetitions":1,"is_new":false,"next_review_at":"later","learned_at":null}
        """
        let f = try Fixture([.init("POST", "practice/sessions/", 201, Fixture.session),
                             .init("GET", "practice/sessions/s", 200, Fixture.session),
                             .init("POST", "practice/sessions/s/answers/", 200, review) { request in
                                 XCTAssertEqual(try jsonBody(request)["event_id"] as? String, event)
                             }])
        let manager = PracticeManager(library: f.library, deck: "d", mode: .forward)
        try await manager.open()
        var value = try XCTUnwrap(manager.progress)
        value.pending["sc"] = Answer(sessionCardId: "sc", eventId: event, grade: .good)
        try f.library.cache.transaction { try f.library.cache.write(value, to: "deck/d/practice/forward") }
        try manager.restore()
        let stored: Card = try f.api.decode(Data(Fixture.card.utf8))
        try f.library.record(stored, deck: "d")
        try await manager.rate(XCTUnwrap(value.session.nextCard), grade: .good)
        XCTAssertEqual(manager.progress?.session.successful, 1)
        XCTAssertNil(manager.progress?.pending["sc"])
        XCTAssertEqual(try f.library.cachedCard("c", deck: "d")?.nextReviewAt, "later")
        await f.server.verify()
    }
}
