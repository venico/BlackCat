// v7.1.0 起新建项目 / 时间线默认只有一条视频轨、一条字幕轨，
// 音频 / 图片 / 文字 / 图形轨在加第一个素材时才建。
// 不少老测试是按 v5.0.0「六种类型各一条空轨」写的，直接往 xxxTracks[0] 里塞片段 ——
// 测的不是默认轨道本身，这里先把那四条空轨补齐，测试前提保持不变。
@testable import VideoEditorLib

extension ProjectState {
    @discardableResult
    func withLegacyEmptyTracks() -> ProjectState {
        if audioTracks.isEmpty { audioTracks = [Track(label: "音频")] }
        if imageTracks.isEmpty { imageTracks = [Track(label: "图片")] }
        if textTracks.isEmpty { textTracks = [Track(label: "文字")] }
        if shapeTracks.isEmpty { shapeTracks = [Track(label: "图形")] }
        seedDefaultTrackOrder()
        return self
    }
}
