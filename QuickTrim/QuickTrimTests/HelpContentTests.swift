//
//  HelpContentTests.swift
//  QuickTrimTests
//
//  Help pages are well formed and search finds the right topic.
//

import XCTest

final class HelpContentTests: XCTestCase {

    func testTopicIDsAreUnique() {
        let ids = HelpContent.topics.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count)
    }

    func testTheMenuAndAboutWindowTopicsExist() {
        for id in ["index", "shortcuts", "export", "troubleshooting"] {
            XCTAssertNotNil(HelpContent.topic(id), id)
        }
    }

    /// Every [link](help:topic#anchor) goes to a real topic and heading.
    func testEveryLinkLeadsSomewhere() throws {
        let linkPattern = try NSRegularExpression(pattern: #"\]\(help:([a-z-]+)(?:#([a-z-]+))?\)"#)
        var checked = 0

        for topic in HelpContent.topics {
            for text in Self.texts(of: topic) {
                let range = NSRange(text.startIndex..., in: text)
                for match in linkPattern.matches(in: text, range: range) {
                    let id = String(text[Range(match.range(at: 1), in: text)!])
                    let target = try XCTUnwrap(HelpContent.topic(id), "\(topic.id) links to missing topic \(id)")
                    if let anchorRange = Range(match.range(at: 2), in: text) {
                        let anchor = String(text[anchorRange])
                        XCTAssertTrue(Self.anchors(of: target).contains(anchor),
                                      "\(topic.id) links to missing heading \(id)#\(anchor)")
                    }
                    checked += 1
                }
            }
        }
        XCTAssertGreaterThan(checked, 0)
    }

    func testSearchRanksTheSpecificTopicFirst() {
        XCTAssertEqual(HelpContent.search("move markers").first?.id, "markers")
        XCTAssertEqual(HelpContent.search("crop").first?.id, "crop")
        XCTAssertEqual(HelpContent.search("keyboard shortcuts").first?.id, "shortcuts")
        XCTAssertEqual(HelpContent.search("cancel export").first?.id, "export")
    }

    func testSearchFindsWordsInTheirOtherForms() {
        XCTAssertTrue(HelpContent.search("trimming").contains { $0.id == "trimming" })
        XCTAssertTrue(HelpContent.search("skim").contains { $0.id == "timeline" })
        XCTAssertTrue(HelpContent.search("saved").contains { $0.id == "trimming" })
    }

    func testSearchEdgeCases() {
        XCTAssertEqual(HelpContent.search("").count, HelpContent.topics.count)
        XCTAssertTrue(HelpContent.search("zzqqxx").isEmpty)
        XCTAssertEqual(HelpContent.search("?!").count, HelpContent.topics.count, "No words: show everything")
        XCTAssertEqual(HelpContent.search("EXPORT").first?.id, "export", "Case doesn't matter")
    }

    func testSearchIgnoresLinkTargetsAndFormatting() {
        XCTAssertEqual(HelpContent.plainText("See [File formats](help:export#formats) and `⌘O` **now**"),
                       "See File formats and ⌘O now")
    }

    func testStems() {
        XCTAssertEqual(HelpContent.stem("trimming"), "trim")
        XCTAssertEqual(HelpContent.stem("markers"), "marker")
        XCTAssertEqual(HelpContent.stem("move"), HelpContent.stem("moving"))
    }

    // MARK: Helpers

    private static func texts(of topic: HelpTopic) -> [String] {
        topic.blocks.flatMap { block -> [String] in
            switch block {
            case .heading(let text, _), .question(let text), .paragraph(let text), .note(let text), .warning(let text):
                return [text]
            case .bullets(let items), .steps(let items):
                return items
            case .table(let rows, _):
                return rows.flatMap { $0 }
            case .topicList:
                return []
            }
        }
    }

    private static func anchors(of topic: HelpTopic) -> Set<String> {
        Set(topic.blocks.compactMap { block in
            if case .heading(_, let anchor) = block { return anchor }
            return nil
        })
    }
}
