import XCTest
@testable import SubShout

final class VocabularyTests: XCTestCase {
    func testEditorNormalizesWhitespaceAndDeduplicatesInOrder() throws {
        XCTAssertEqual(
            try Vocabulary.parse("  SubShout  \n\nNew\t York\r\nsubshout\n NEW  YORK \nCafé\ncAFÉ"),
            ["SubShout", "New York", "Café"]
        )
        XCTAssertEqual(try Vocabulary.parse(" \t\n\r\n"), [])
        XCTAssertEqual(try Vocabulary.normalize(["one\n two", "three\u{00a0}four", "a\u{1c}b"]),
                       ["one two", "three four", "a b"])
        XCTAssertEqual(try Vocabulary.normalize(["Straße", "STRASSE"]), ["Straße"])
    }

    func testNonWhitespaceControlsAreRejectedWithoutExposingTerms() {
        for control in ["\u{00}", "\u{07}", "\u{7f}", "\u{200b}", "\u{e000}", "\u{0378}"] {
            XCTAssertThrowsError(try Vocabulary.parse("secret\(control)term")) { error in
                XCTAssertEqual(error as? Vocabulary.ValidationError, .controlCharacter(1))
                XCTAssertFalse(error.localizedDescription.contains("secret"))
            }
        }
        XCTAssertThrowsError(try Vocabulary.normalize([" \t\n"])) { error in
            XCTAssertEqual(error as? Vocabulary.ValidationError, .emptyPhrase(1))
        }
    }

    func testPhraseLimitCountsUTF8BytesAfterNormalization() throws {
        let boundary = String(repeating: "é", count: 128)
        XCTAssertEqual(try Vocabulary.normalize(["  \(boundary)  "]), [boundary])
        XCTAssertThrowsError(try Vocabulary.normalize([boundary + "a"])) { error in
            XCTAssertEqual(error as? Vocabulary.ValidationError, .phraseTooLong(1))
        }
    }

    func testEntryLimitCountsUniqueNormalizedEntries() throws {
        let boundary = (0..<128).map { "term \($0)" }
        XCTAssertEqual(try Vocabulary.normalize(boundary + ["TERM 0"]), boundary)
        XCTAssertThrowsError(try Vocabulary.normalize(boundary + ["another"])) { error in
            XCTAssertEqual(error as? Vocabulary.ValidationError, .tooManyEntries)
        }
    }

    func testPersistenceDefaultsEmptyAndDoesNotChangeModel() throws {
        let suite = "subshout.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        XCTAssertEqual(settings.vocabulary, [])
        settings.modelID = "selected-test-model"
        try settings.saveVocabulary(["  SubShout ", "subshout", "New\tYork"])
        let restored = AppSettings(defaults: defaults)
        XCTAssertEqual(restored.vocabulary, ["SubShout", "New York"])
        XCTAssertEqual(restored.modelID, "selected-test-model")
        XCTAssertThrowsError(try settings.saveVocabulary(["bad\u{00}term"]))
        XCTAssertEqual(settings.vocabulary, ["SubShout", "New York"])
        XCTAssertEqual(AppSettings(defaults: defaults).vocabulary, ["SubShout", "New York"])
        try settings.saveVocabulary([])
        XCTAssertEqual(AppSettings(defaults: defaults).vocabulary, [])
    }

    func testDictionaryRulesAndBoundaries() throws {
        let rules = try Vocabulary.parse("sub=>prefix\nsub shout => Subshout\nsubshout => NEXT\ngithub=>GitHub\nprice => $1\\a\nCafé => Shop")
        for (input, expected) in [
            ("SUB  shout, sub! Subshout", "Subshout, prefix! NEXT"),
            ("subway 1sub sub_ github", "subway 1sub sub_ GitHub"),
            ("price? CAFÉ!", "$1\\a? Shop!"), ("", "")
        ] { XCTAssertEqual(Vocabulary.apply(rules, to: input), expected) }
        XCTAssertEqual(Vocabulary.apply(["plain"], to: "Plain"), "Plain")
        for bad in ["=>word", "word=>", "a=>b=>c", "a=>b\nA=>B"] {
            XCTAssertThrowsError(try Vocabulary.parse(bad))
        }
    }

    func testEditableRowsRoundTripAndValidate() throws {
        let entries = ["Plain", "sub shout => Subshout"]
        var rows = entries.map(Vocabulary.Row.init)
        XCTAssertEqual(rows.map { [$0.heard, $0.replacement] }, [["Plain", ""], ["sub shout", "Subshout"]])
        XCTAssertEqual(try Vocabulary.entries(from: rows), entries)
        rows[0].replacement = " Plain Text "
        rows[1].replacement = "  "
        XCTAssertEqual(try Vocabulary.entries(from: rows), ["Plain => Plain Text", "sub shout"])
        for (heard, written) in [("", ""), (" ", "Name"), ("a=>b", ""), ("a", "b=>c"), ("plain", "Other")] {
            rows[1].heard = heard
            rows[1].replacement = written
            XCTAssertThrowsError(try Vocabulary.entries(from: rows))
        }
        XCTAssertEqual(try Vocabulary.entries(from: []), [])
    }

    func testDictionaryImport() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("\u{FEFF}sub shout=>Subshout\r\nNAME".utf8).write(to: url)
        XCTAssertEqual(try Vocabulary.importing(url, into: "Name"), "Name\nsub shout => Subshout")
        for data in [Data([255]), Data(repeating: 32, count: 65_537), Data("name=>other".utf8)] {
            try data.write(to: url)
            XCTAssertThrowsError(try Vocabulary.importing(url, into: "name => Name"))
        }
    }

    func testRememberedCorrectionsRequireTwoTakesAndApproval() throws {
        let suite = "subshout.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var settings = AppSettings(defaults: defaults)
        let first = Recognition(text: "private context sub shout!")
        for (heard, spelling) in [("shou", "show"), ("sub", "sub"), ("missing", "new"), ("sub", "a=>b")] {
            XCTAssertThrowsError(try settings.rememberCorrection(heard, as: spelling, in: first))
        }
        XCTAssertEqual(settings.corrections, [])
        try settings.rememberCorrection("sub shout", as: "Subshout", in: first)
        settings = AppSettings(defaults: defaults)
        let pending = try XCTUnwrap(settings.corrections.first)
        XCTAssertEqual(settings.corrections, [Correction(rule: "sub shout => Subshout", lastTake: first.id, repeated: false)])
        XCTAssertThrowsError(try settings.rememberCorrection("SUB shout", as: "Subshout", in: first))
        try settings.approveCorrection(pending)
        XCTAssertEqual(settings.vocabulary, [])
        let second = Recognition(text: first.text)
        try settings.rememberCorrection("SUB  shout", as: "Subshout", in: second)
        let suggestion = try XCTUnwrap(settings.corrections.first)
        XCTAssertTrue(suggestion.repeated)
        XCTAssertEqual(settings.vocabulary, [])
        try settings.saveVocabulary(["sub shout => Other"])
        XCTAssertThrowsError(try settings.approveCorrection(suggestion))
        XCTAssertEqual(settings.corrections, [suggestion])
        try settings.saveVocabulary([])
        try settings.approveCorrection(suggestion)
        settings = AppSettings(defaults: defaults)
        XCTAssertEqual(Vocabulary.apply(settings.vocabulary, to: second.text), "private context Subshout!")
        XCTAssertEqual(settings.corrections, [])
        XCTAssertThrowsError(try settings.rememberCorrection("sub shout", as: "Subshout", in: second))
    }

    func testCorrectionHistoryIsBoundedAndForgettable() throws {
        let suite = "subshout.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        for i in 0...32 {
            try settings.rememberCorrection("term \(i)", as: "Term\(i)", in: Recognition(text: "term \(i)"))
        }
        XCTAssertEqual(settings.corrections.map(\.rule), (1...32).reversed().map { "term \($0) => Term\($0)" })
        for item in settings.corrections { settings.forgetCorrection(item) }
        XCTAssertEqual(AppSettings(defaults: defaults).corrections, [])
    }

    func testTranscribeHeaderOmitsEmptyVocabulary() throws {
        let header = try DaemonClient.transcribeHeader(sampleRate: 16_000, vocabulary: [])
        XCTAssertEqual(Set(header.keys), Set(["type", "sample_rate"]))
        XCTAssertEqual(header["type"] as? String, "transcribe")
        XCTAssertEqual(header["sample_rate"] as? Int, 16_000)
    }

    func testTranscribeHeaderEncodesVocabularyAndKeepsPCM() throws {
        let header = try DaemonClient.transcribeHeader(
            sampleRate: 16_000, vocabulary: [" SubShout ", "subshout", "New York=>NYC", "new york => NYC"]
        )
        let pcm = Data([0, 1, 2, 3])
        let frame = try WireProtocol.encodeFrame(header: header, payload: pcm)
        let headerLength = Int(WireProtocol.headerLength(fromPrefix: Data(frame.prefix(4))))
        let decoded = try XCTUnwrap(JSONSerialization.jsonObject(
            with: frame.subdata(in: 4..<(4 + headerLength))
        ) as? [String: Any])
        XCTAssertEqual(decoded["vocabulary"] as? [String], ["SubShout", "New York"])
        XCTAssertEqual(decoded["payload_len"] as? Int, pcm.count)
        XCTAssertEqual(Data(frame.suffix(pcm.count)), pcm)
        XCTAssertThrowsError(try DaemonClient.transcribeHeader(
            sampleRate: 16_000, vocabulary: ["bad\u{00}term"]
        ))
    }
}
