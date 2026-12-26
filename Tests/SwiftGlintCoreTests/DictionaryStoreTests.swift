import Foundation
import SQLite3
import XCTest
@testable import SwiftGlintCore

final class DictionaryStoreTests: XCTestCase {
    func testChineseLookupUsesCleanCEDICTGlossesAndPOS() throws {
        let store = try fixture()
        let develop = store.lookupChinese("开发")
        XCTAssertEqual(develop.map(\.text), ["develop", "exploit (a resource)", "open up (for development)"])
        XCTAssertEqual(develop.first?.partsOfSpeech, [.verb])
        XCTAssertEqual(store.lookupChinese("開發"), develop)
        let efficiency = try XCTUnwrap(store.lookup(" 效率 ").first)
        XCTAssertEqual(efficiency.text, "efficiency")
        XCTAssertEqual(efficiency.partOfSpeechLabel, "n.")
        XCTAssertEqual(efficiency.badges, ["考试词汇"])
        XCTAssertEqual(Set(store.lookupChinese("显示器").map(\.text)), ["display device", "monitor"])
        XCTAssertEqual(store.status.entryCount, 6)
    }

    func testEnglishLookupIsCaseInsensitiveAndResolvesCEDICTTerms() throws {
        let store = try fixture()
        let display = store.lookupEnglish("DISPLAY")
        XCTAssertEqual(display.map(\.text), ["显示", "显示器", "夸示"])
        XCTAssertEqual(display.first?.partOfSpeechLabel, "n. / v.")
        XCTAssertEqual(display.first?.badges, ["Oxford", "考试词汇"])
        XCTAssertEqual(store.lookup("display"), display)
        XCTAssertEqual(store.lookupEnglish("Efficiency").map(\.text), ["效率", "功效"])
        XCTAssertEqual(store.lookupEnglish("test's missing"), [])
    }

    func testChineseRankingUsesOxfordCollinsExamThenCorpusRank() throws {
        let store = try fixture()
        let words = store.lookupChinese("排名").map(\.text)
        XCTAssertEqual(words, ["common", "rarer", "unmarked", "low collins", "outside oxford", "unrated"])
    }

    func testEnglishRankingUsesCorpusRankBeforeCollins() throws {
        let store = try fixture()
        XCTAssertEqual(store.lookupEnglish("sample").map(\.text), ["常用", "同频", "罕见", "未排名"])
    }

    func testIndexedEnglishLookupMatchesDirectQuery() throws {
        let root = try fixtureDirectory()
        let direct = DictionaryStore(directories: [root]).lookupEnglish("display")
        try database(root.appendingPathComponent("english_index.sqlite3"), sql: """
        CREATE TABLE metadata(key TEXT PRIMARY KEY, value TEXT);
        INSERT INTO metadata VALUES ('source_checksum','fixture'), ('schema','ecdict-rank-v4');
        CREATE TABLE english_index(english TEXT, term TEXT, PRIMARY KEY(english COLLATE NOCASE, term, english)) WITHOUT ROWID;
        INSERT INTO english_index VALUES ('display','显示'), ('Display','显示器'), ('display','夸示');
        """)
        XCTAssertEqual(DictionaryStore(directories: [root]).lookupEnglish("DISPLAY"), direct)
    }

    func testPrefixAndCompoundFallbackIdentifyMatchedChineseTerms() throws {
        let store = try fixture()
        let completion = try XCTUnwrap(store.lookupChinese("显示设").first)
        XCTAssertEqual(completion.matchedTerm, "显示设备")
        XCTAssertEqual(completion.text, "display equipment")
        let compound = store.lookupChinese("开发效率")
        XCTAssertEqual(Array(compound.prefix(2).compactMap(\.matchedTerm)), ["开发", "效率"])
        XCTAssertTrue(compound.contains { $0.text == "efficiency" })
    }

    func testPOSParsingAndGlossCleanup() {
        XCTAssertEqual(PartOfSpeech.parse(" noun / verb / noun | adj. , unknown"), [.noun, .verb, .adjective])
        XCTAssertEqual(Gloss.parse("old variant of 拿[na2]; (bound form) target; to test (trial; experiment); CL:个")
            .map(\.text), ["target", "test (trial; experiment)"])
        XCTAssertEqual(PartOfSpeech.parse(""), [])
    }

    func testMissingAndInvalidFilesFallBackIndependently() throws {
        let empty = try tempDirectory()
        let missing = DictionaryStore(directories: [empty])
        XCTAssertFalse(missing.status.hasOfflineData)
        XCTAssertEqual(missing.lookupChinese("开发"), [])
        XCTAssertEqual(missing.lookupEnglish("display"), [])
        try Data("not a dictionary".utf8).write(to: empty.appendingPathComponent("cedict.sqlite3"))
        let sources = try fixtureDirectory()
        XCTAssertTrue(DictionaryStore(directories: [empty, sources]).status.isReady)
        try FileManager.default.removeItem(at: sources.appendingPathComponent("ecdict_rank.sqlite3"))
        let partial = DictionaryStore(directories: [empty, sources])
        XCTAssertTrue(partial.status.hasCEDICT)
        XCTAssertFalse(partial.status.isReady)
        XCTAssertEqual(partial.lookupChinese("效率").map(\.text), ["efficiency"])
        XCTAssertEqual(partial.lookupEnglish("efficiency"), [])
    }

    private func fixture() throws -> DictionaryStore {
        try DictionaryStore(directories: [fixtureDirectory()])
    }

    private func fixtureDirectory() throws -> URL {
        let root = try tempDirectory()
        try database(root.appendingPathComponent("cedict.sqlite3"), sql: """
        CREATE TABLE terms(term TEXT, entry_id INTEGER, PRIMARY KEY(term, entry_id)) WITHOUT ROWID;
        CREATE TABLE senses(entry_id INTEGER, sense_order INTEGER, gloss TEXT, PRIMARY KEY(entry_id, sense_order)) WITHOUT ROWID;
        CREATE TABLE metadata(key TEXT PRIMARY KEY, value TEXT);
        INSERT INTO metadata VALUES ('entry_count', '6');
        INSERT INTO terms VALUES ('开发',1),('開發',1),('效率',2),('显示器',3),('显示',4),('显示设备',5),('排名',6);
        INSERT INTO senses VALUES
            (1,0,'to exploit (a resource); to open up (for development); to develop'),
            (1,1,'to develop'), (2,0,'efficiency'), (3,0,'display device; monitor'),
            (4,0,'to display'), (5,0,'display equipment'),
            (6,0,'unrated; outside oxford; low collins; unmarked; rarer; common');
        """)
        try database(root.appendingPathComponent("ecdict_rank.sqlite3"), sql: """
        CREATE TABLE ranks(term TEXT, english TEXT, frequency INTEGER, collins INTEGER, oxford INTEGER, exam_tag INTEGER,
                           PRIMARY KEY(term, english)) WITHOUT ROWID;
        CREATE TABLE english_parts_of_speech(english_key TEXT PRIMARY KEY, parts_of_speech TEXT) WITHOUT ROWID;
        CREATE TABLE metadata(key TEXT PRIMARY KEY, value TEXT);
        INSERT INTO metadata VALUES ('source_checksum','fixture'), ('schema','ecdict-rank-v4');
        INSERT INTO ranks VALUES
            ('开发','exploit',4374,3,0,1), ('开发','develop',484,5,1,1), ('开发','tap',2800,3,1,1),
            ('開發','exploit',4374,3,0,1), ('開發','develop',484,5,1,1),
            ('效率','efficiency',3047,2,0,1), ('功效','efficiency',3047,2,0,1),
            ('显示','display',2092,4,1,1), ('显示器','Display',2092,4,1,1), ('夸示','display',2092,4,1,1),
            ('排名','outside oxford',3,5,0,1), ('排名','low collins',2,2,1,1),
            ('排名','unmarked',4,3,1,0), ('排名','rarer',400,3,1,1), ('排名','common',200,3,1,1),
            ('罕见','sample',300,5,1,1), ('同频','sample',100,4,1,1),
            ('常用','sample',100,5,1,1), ('未排名','sample',0,5,1,1);
        INSERT INTO english_parts_of_speech VALUES ('efficiency','noun'),('display','noun/verb'),('monitor','noun/verb');
        """)
        return root
    }

    private func tempDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        return directory
    }

    private func database(_ url: URL, sql: String) throws {
        var connection: OpaquePointer?
        guard sqlite3_open(url.path, &connection) == SQLITE_OK, let connection else {
            sqlite3_close(connection)
            throw NSError(domain: "SQLite fixture", code: 1)
        }
        defer { sqlite3_close(connection) }
        guard sqlite3_exec(connection, sql, nil, nil, nil) == SQLITE_OK else {
            throw NSError(domain: String(cString: sqlite3_errmsg(connection)), code: 2)
        }
    }
}
