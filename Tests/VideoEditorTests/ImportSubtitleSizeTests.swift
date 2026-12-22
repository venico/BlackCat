import XCTest
@testable import VideoEditorLib

/// 导入字幕文件：英文默认 32，中文 / 双语默认 48，落进自带空轨和新建轨都一样
final class ImportSubtitleSizeTests: XCTestCase {
    private func srt(_ text: String) throws -> MediaAsset {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("size_\(UUID()).srt")
        try "1\n00:00:01,000 --> 00:00:03,000\n\(text)\n".write(to: url, atomically: true, encoding: .utf8)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return MediaAsset(url: url, name: url.lastPathComponent, type: .subtitle)
    }

    @MainActor private func size(_ p: ProjectState, _ text: String) -> CGFloat? {
        p.subtitleTracks.first { $0.clips.contains { $0.text == text } }?.subtitleStyle?.fontSize
    }

    @MainActor func testEnglishThenChinese() throws {
        let p = ProjectState()
        XCTAssertEqual(p.subtitleTracks.count, 1, "前提：新项目自带一条空字幕轨")
        p.addToTimeline(try srt("Hello there"))
        p.addToTimeline(try srt("你好"))
        XCTAssertEqual(size(p, "Hello there"), 32)
        XCTAssertEqual(size(p, "你好"), 48)
    }

    @MainActor func testChineseThenEnglish() throws {
        let p = ProjectState()
        p.addToTimeline(try srt("你好"))
        p.addToTimeline(try srt("Hello there"))
        XCTAssertEqual(size(p, "你好"), 48)
        XCTAssertEqual(size(p, "Hello there"), 32)
    }

    @MainActor func testStaleSizeOnEmptyTrackIsReset() throws {
        let p = ProjectState()
        p.subtitleTracks[0].subtitleStyle?.fontSize = 46   // 旧项目存下的旧默认值
        p.addToTimeline(try srt("Hello there"))
        XCTAssertEqual(size(p, "Hello there"), 32)
    }
}
