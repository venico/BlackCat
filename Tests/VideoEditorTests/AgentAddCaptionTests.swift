import XCTest
@testable import VideoEditorLib

/// Agent 加字幕 / 文字时，只能动刚加的那条，不能把别的片段挪走
final class AgentAddCaptionTests: XCTestCase {
    @MainActor private func add(_ tool: String, _ p: ProjectState, _ text: String, _ s: Double, _ e: Double) {
        _ = AgentToolbox.runEditTool(tool, args: ["text": text, "start": s, "end": e], project: p)
    }

    @MainActor func testSubtitleInsertedBetweenKeepsOthers() {
        let p = ProjectState(); p.currentTime = 0
        add("add_subtitle", p, "一路向西", 5, 8)
        add("add_subtitle", p, "月亮升起来", 20, 23)
        p.isSaved = true
        add("add_subtitle", p, "风很大", 10, 13)
        XCTAssertFalse(p.isSaved, "加完字幕要标成未保存，否则自动保存不会存")
        let c = p.subtitleTracks.flatMap(\.clips)
        XCTAssertEqual(c.map(\.text), ["一路向西", "风很大", "月亮升起来"])
        XCTAssertEqual(c.map(\.startTime), [5, 10, 20])
        XCTAssertEqual(c.map(\.endTime), [8, 13, 23])
        XCTAssertEqual(p.subtitleTracks.filter { !$0.clips.isEmpty }.count, 1, "不重叠就该在同一条轨上")
    }

    @MainActor func testOverlappingSubtitleGoesToAnotherTrack() {
        let p = ProjectState(); p.currentTime = 0
        add("add_subtitle", p, "甲", 5, 8)
        add("add_subtitle", p, "乙", 6, 9)
        let used = p.subtitleTracks.filter { !$0.clips.isEmpty }
        XCTAssertEqual(used.count, 2)
        XCTAssertEqual(used.map { $0.clips[0].startTime }, [5, 6])
    }

    @MainActor func testTextInsertedBetweenKeepsOthers() {
        let p = ProjectState(); p.currentTime = 0
        add("add_text", p, "A", 5, 8)
        add("add_text", p, "C", 20, 23)
        _ = AgentToolbox.runEditTool("add_text", args: ["text": "B", "start": 10.0, "end": 13.0, "x": 0.2], project: p)
        let c = p.textTracks.flatMap(\.clips)
        XCTAssertEqual(c.map(\.text), ["A", "B", "C"])
        XCTAssertEqual(c.map(\.startTime), [5, 10, 20])
        XCTAssertEqual(c.map(\.posX), [0.5, 0.2, 0.5])
    }
}
