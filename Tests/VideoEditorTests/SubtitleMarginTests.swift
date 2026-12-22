import XCTest
import CoreImage
@testable import VideoEditorLib

/// 「距下边缘」：共用时一起动，关掉共用后各段调各段的
final class SubtitleMarginTests: XCTestCase {
    /// 中英两轨，各两段：1~3 秒、5~7 秒
    @MainActor private func bilingual() -> ProjectState {
        let p = ProjectState()
        func track(_ a: String, _ b: String) -> Track<SubtitleClip> {
            var t = Track<SubtitleClip>(clips: [SubtitleClip(text: a, startTime: 1, endTime: 3),
                                                SubtitleClip(text: b, startTime: 5, endTime: 7)], label: "字幕")
            t.subtitleStyle = SubtitleStyle()
            return t
        }
        p.subtitleTracks = [track("你好", "再见"), track("Hello", "Bye")]
        p.syncOverlayOrder()
        return p
    }
    @MainActor private func margins(_ p: ProjectState) -> [Double] {
        p.subtitleTracks.flatMap(\.clips).map { p.subtitleMargin(of: $0.id) }
    }

    /// 真画一帧，量字幕最低处离底边多少 %
    @MainActor private func drawnBottom(_ p: ProjectState, at t: Double) throws -> Double {
        let size = CGSize(width: 640, height: 360)
        let info = OverlayRenderer.SubtitleRenderInfo(
            tracks: p.subtitleTracks.map { ($0, $0.subtitleStyle ?? SubtitleStyle()) },
            fontScale: 0.33, bottomMargin: p.subtitleBottomMargin, lineSpacing: 2,
            renderSize: size)
        let img = try XCTUnwrap(OverlayRenderer.renderSubtitleOverlay(atTime: t, info: info))
        var px = [UInt8](repeating: 0, count: 640 * 360 * 4)
        CIContext().render(img, toBitmap: &px, rowBytes: 640 * 4, bounds: CGRect(origin: .zero, size: size),
                           format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        let last = try XCTUnwrap((0..<360).last { y in (0..<640).contains { px[(y * 640 + $0) * 4 + 3] > 150 } })
        return Double(359 - last) / 360 * 100
    }

    @MainActor func testSharedMovesAll() throws {
        let p = bilingual()
        p.setSubtitleMargin(25, of: p.subtitleTracks[0].clips[0].id)
        XCTAssertEqual(margins(p), [25, 25, 25, 25])
        XCTAssertEqual(try drawnBottom(p, at: 2), 25, accuracy: 1)
        XCTAssertEqual(try drawnBottom(p, at: 6), 25, accuracy: 1)
    }

    @MainActor func testUnsharedMovesOnlyThatMoment() throws {
        let p = bilingual()
        p.setSubtitleMarginShared(false)
        XCTAssertEqual(margins(p), [5, 5, 5, 5], "刚关掉时位置不该跳")
        p.isSaved = true
        p.setSubtitleMargin(40, of: p.subtitleTracks[0].clips[0].id)
        XCTAssertFalse(p.isSaved)
        XCTAssertEqual(margins(p), [40, 5, 40, 5], "同一刻的中英一起走，别的时间不动")
        XCTAssertEqual(try drawnBottom(p, at: 2), 40, accuracy: 1)
        XCTAssertEqual(try drawnBottom(p, at: 6), 5, accuracy: 1)
        // 换选英文那条再调，以最后一次为准
        p.setSubtitleMargin(30, of: p.subtitleTracks[1].clips[0].id)
        XCTAssertEqual(margins(p), [30, 5, 30, 5])
    }

    @MainActor func testToggleKeepsPositionsThenMovesTogether() throws {
        let p = bilingual()
        let first = p.subtitleTracks[0].clips[0].id
        p.setSubtitleMarginShared(false)
        p.setSubtitleMargin(40, of: first)
        p.setSubtitleMarginShared(true)
        XCTAssertEqual(margins(p), [40, 5, 40, 5], "开关本身不能动已经调好的位置")
        p.setSubtitleMargin(50, of: first)
        XCTAssertEqual(margins(p), [50, 15, 50, 15], "一起移动同样的距离")
        XCTAssertEqual(try drawnBottom(p, at: 2), 50, accuracy: 1)
        XCTAssertEqual(try drawnBottom(p, at: 6), 15, accuracy: 1)
        // 推到头再拉回来，高低差还在
        let second = p.subtitleTracks[0].clips[1].id
        p.setSubtitleMargin(90, of: second)
        XCTAssertEqual(margins(p), [100, 90, 100, 90])
        p.setSubtitleMargin(15, of: second)
        XCTAssertEqual(margins(p), [50, 15, 50, 15])
    }

    @MainActor func testResetAndUndo() {
        let p = bilingual()
        p.setSubtitleMarginShared(false)
        p.setSubtitleMargin(40, of: p.subtitleTracks[0].clips[0].id)
        p.resetSubtitleMargins()
        XCTAssertEqual(margins(p), [5, 5, 5, 5])
        XCTAssertFalse(p.subtitleMarginShared, "重置不动开关")
        p.undo()
        XCTAssertEqual(margins(p), [40, 5, 40, 5])
    }

    @MainActor func testHundredPercentStaysInFrame() throws {
        let p = bilingual()
        p.setSubtitleMargin(100, of: p.subtitleTracks[0].clips[0].id)
        let bottom = try drawnBottom(p, at: 2)
        XCTAssertGreaterThan(bottom, 70)
        XCTAssertLessThan(bottom, 95, "整组要留在画面里")
    }

    func testOldClipDecodesAndNewValueSurvives() throws {
        var c = SubtitleClip(text: "a", startTime: 0, endTime: 1)
        let old = try JSONEncoder().encode(c)
        XCTAssertFalse(String(data: old, encoding: .utf8)!.contains("bottomMargin"))
        XCTAssertNil(try JSONDecoder().decode(SubtitleClip.self, from: old).bottomMargin)
        c.bottomMargin = 33
        XCTAssertEqual(try JSONDecoder().decode(SubtitleClip.self, from: JSONEncoder().encode(c)).bottomMargin, 33)
    }

    @MainActor func testSplitKeepsMargin() {
        let p = bilingual()
        p.setSubtitleMarginShared(false)
        let id = p.subtitleTracks[0].clips[0].id
        p.setSubtitleMargin(40, of: id)
        p.selectedSubtitleClipID = id
        p.currentTime = 2
        p.splitAtPlayhead()
        XCTAssertEqual(p.subtitleTracks[0].clips.map(\.bottomMargin), [40, 40, nil])
    }
}
