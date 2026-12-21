import SwiftUI
import AppKit

struct SettingsView: View {
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var memory = AgentMemory.shared
    @ObservedObject private var skills = AgentSkills.shared
    @ObservedObject private var mcp = AgentMCP.shared
    /// 哪些 MCP 服务的工具清单是展开的。默认都收着
    @State private var mcpToolsExpanded: Set<UUID> = []
    /// 哪些主 Skill 的子技能是展开的。默认都收着
    @State private var expandedSkills: Set<String> = []
    /// 哪些 MCP 服务正在改地址。平时收着，点铅笔才展开
    @State private var mcpEditing: Set<UUID> = []
    @State private var skillImportError: String?
    @EnvironmentObject var project: ProjectState
    @State private var modelStates: [WhisperTranscriber.ModelSize: ModelState] = [:]
    /// 打开时定位到哪个标签。外部通过 .showSettings 通知的 object 传下标
    /// （比如字幕校对弹窗跳「AI 生成」），没传就还是第一个
    @State private var selectedTab = SettingsView.pendingTab
    /// 通知只能带 object，这里做个中转：发通知前先写它，SettingsView 起来时读
    nonisolated(unsafe) static var pendingTab = 0
    var dismiss: () -> Void

    enum ModelState {
        case notDownloaded, downloaded, downloading(Double), failed(String)
    }

    @State private var sceneDetectState: ModelState = .notDownloaded
    @State private var demucsState: ModelState = .notDownloaded
    @State private var aceStepState: ModelState = .notDownloaded
    @State private var biRefNetStates: [BiRefNetModel: ModelState] = [:]
    @State private var clarityModelStates: [ClarityModel: ModelState] = [:]
    @State private var clarityProStates: [ClarityProModel: ModelState] = [:]
    /// 系统超分模型的状态。它不归我们下载/存放，只能查状态和请求系统去下
    @State private var appleSRState: ModelState = .notDownloaded
    // 分离产物占用，进设置页和每次清理后刷新
    @State private var separatedFiles: [URL] = []
    @State private var separatedBytes: Int64 = 0
    @State private var cleanHint: String? = nil
    // 左边分成两组，「设置」和「智能体」都是**分组标题**，不是可点的条目
    private let tabs = ["通用", "视频", "图片", "音频", "字幕", "模型"]
    /// 素材分类按钮排几行（2 = 两行，1 = 一行）
    @AppStorage("library.categoryRows") private var libraryCategoryRows = 2
    private let agentTabs = ["通用", "Skills", "MCP"]
    private let agentIcons = ["agent", "elementLibrary", "relink"]
    /// 智能体那组在 selectedTab 里的起始下标
    private var agentTabBase: Int { tabs.count }
    /// 每个标签配的图标，全是现成的那套 SVG，不另画
    private let tabIcons = ["settings", "video", "image", "audio", "subtitle", "aiTools"]
    /// 「AI 生成」在 tabs 里的位置。别处要跳过来，写死下标容易随改动失效
    static let aiTabIndex = 5

    var body: some View {
        // 左边一列标签、右边设置项。**竖着排才装得下越来越多的分类** ——
        // 原来横着一排胶囊，加到第七八个就挤成一团了
        HStack(spacing: 0) {
            sidebar
            // 跟主界面预览区/属性区之间那条一致：1pt 宽、白 10%
            Rectangle()
                .fill(Color.white.opacity(0.10))
                .frame(width: 1)
            VStack(spacing: 0) {
                HStack(spacing: 4) {
                    Text(selectedTab >= agentTabBase
                         ? agentTabs[min(selectedTab - agentTabBase, agentTabs.count - 1)]
                         : tabs[min(selectedTab, tabs.count - 1)])
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(Color.labelPrimary)
                    // Skills / MCP 的添加入口就跟在标题后头，跟时间轴那个 + 同一个图标
                    if selectedTab == agentTabBase + 1, !skills.skills.isEmpty {
                        addPlusButton("新增Skills") { importSkill() }
                    } else if selectedTab == agentTabBase + 2, !mcp.servers.isEmpty {
                        addPlusButton("新增MCP服务") { mcp.add() }
                    }
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(Color.labelSecondary)
                            .frame(width: 26, height: 26)
                            .background(Color.white.opacity(0.08))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 24)
                .padding(.top, 20)
                .padding(.bottom, 8)

                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        switch selectedTab {
                        case 0: saveTab
                        case 1: sceneDetectTab
                        case 2: imageTab
                        case 3: audioTab
                        case 4: subtitleTab
                        case 5: aiVideoTab
                        case 6: agentGeneralTab
                        case 7: skillsTab
                        case 8: mcpTab
                        default: EmptyView()
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.bottom, 20)
                }
            }
        }
        .frame(width: 720, height: 540)
        .background(Color.black.opacity(0.30))
        .floatingPanelMaterial()
        .onAppear { refreshModelStates(); refreshSceneDetectState(); refreshDemucsState(); refreshAceStepState(); refreshSeparated(); refreshBiRefNetStates(); refreshClarityModelStates(); refreshClarityProStates() }
    }

    /// 标签图标。有几个只长在时间轴那套注册表里，两边都找一下
    private func settingsTabIcon(_ name: String, size: CGFloat) -> NSImage {
        // 两套注册表各管一半，先查侧边栏那套，没有的退到时间轴那套
        if SidebarSVGIcon.svgs[name] != nil { return SidebarSVGIcon.load(name, size: size) }
        return TimelineSVGIcon.load(name, size: size)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            groupTitle("设置").padding(.top, 22)
            ForEach(0..<tabs.count, id: \.self) { i in
                navRow(title: tabs[i], icon: tabIcons[i],
                       selected: selectedTab == i) { selectedTab = i }
            }

            groupTitle("智能体").padding(.top, 14)
            ForEach(0..<agentTabs.count, id: \.self) { j in
                navRow(title: agentTabs[j], icon: agentIcons[j],
                       selected: selectedTab == agentTabBase + j) {
                    selectedTab = agentTabBase + j
                }
            }
            Spacer()
        }
        .frame(width: 168)
    }

    /// 分组标题。跟条目不是一回事 —— 它不可点，只用来分块
    private func groupTitle(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .foregroundColor(Color.labelSecondary)
            .padding(.horizontal, 14)
            .padding(.bottom, 6)
    }

    private func navRow(title: String, icon: String,
                        selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(nsImage: settingsTabIcon(icon, size: 13))
                    .renderingMode(.template)
                    .foregroundColor(selected ? Color.labelPrimary : Color.labelSecondary)
                    .frame(width: 15)
                Text(title)
                    .font(.system(size: 12, weight: selected ? .medium : .regular))
                    .foregroundColor(selected ? Color.labelPrimary : Color.labelSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 6)
                .fill(selected ? Color.white.opacity(0.12) : Color.clear))
            .contentShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 8)
    }

    /// 标签页内的一级标题，用来分块
    // MARK: - 统一的组件卡片
    //
    // 需要下载模型/组件的功能共用这一套。取向：**卡片上只出现功能名，不露组件名
    // 和路径**——用户要判断的是"这个功能我要不要装"，不是"PySceneDetect 是什么"。
    // 组件名和体积挪进标题后的 ⓘ 气泡，想深究的人 hover 就能看到；存储位置从可
    // 编辑的路径框降级成一个文件夹按钮，点开直接进 Finder，不再让用户自定义。
    //
    // 右侧状态是一个按钮：已下载 → 悬停变「卸载」→ 卸载后变「下载」。
    //
    // - Parameters:
    //   - title: 功能名，卡片上唯一的标题
    //   - detail: 功能描述，说清干什么，不提实现
    //   - infoText: ⓘ 气泡内容，组件名 + 体积
    //   - selection: 传入时左侧多一个单选标记（去除背景那种要在几档里挑一个用的场景）
    private func componentCard(title: String,
                               detail: String,
                               infoText: String,
                               folder: URL,
                               state: ModelState,
                               selection: (isSelected: Bool, onSelect: () -> Void)? = nil,
                               onDownload: @escaping () -> Void,
                               onUninstall: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            if let sel = selection {
                Button {
                    if case .downloaded = state { sel.onSelect() }   // 没装好的不让选
                } label: {
                    Image(systemName: sel.isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 13))
                        .foregroundColor(sel.isSelected ? Color.accent : Color.labelSecondary.opacity(0.4))
                }
                .buttonStyle(.plain)
            }

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Color.labelPrimary)
                    InfoBadge(text: infoText)
                }
                Text(detail)
                    .font(.system(size: 10))
                    .foregroundColor(Color.labelSecondary.opacity(0.6))
            }

            Spacer()

            switch state {
            case .downloaded:
                // 装好了才给开文件夹——没装时点进去是空目录
                Button { NSWorkspace.shared.open(folder) } label: {
                    // 用项目自己的 SVG 图标，跟「通用」里那两个路径行保持一致，
                    // 不混用 SF Symbol
                    Image(nsImage: SidebarSVGIcon.load("folder"))
                        .renderingMode(.template)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 14, height: 14)
                        .foregroundColor(Color.labelSecondary)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .help("在访达中显示")

                InstalledBadge(onUninstall: onUninstall)

            case .notDownloaded:
                Button(action: onDownload) {
                    Text("下载")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(Color.accent)
                        .padding(.horizontal, 10).frame(height: 24)
                        .background(Color.accent.opacity(0.15))
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)

            case .downloading(let pct):
                HStack(spacing: 6) {
                    ProgressView(value: pct).frame(width: 50).tint(Color.accent)
                    Text("\(Int(pct * 100))%")
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundColor(Color.labelSecondary)
                        .frame(width: 28)
                }

            case .failed(let msg):
                HStack(spacing: 6) {
                    Text(msg)
                        .font(.system(size: 9))
                        .foregroundColor(.red.opacity(0.8))
                        .lineLimit(1).frame(maxWidth: 80)
                    Button(action: onDownload) {
                        Text("重试")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundColor(Color.accent)
                            .padding(.horizontal, 8).frame(height: 24)
                            .background(Color.accent.opacity(0.15))
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Color.white.opacity(0.04))
        .cornerRadius(7)
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13, weight: .semibold))
            .foregroundColor(Color.labelPrimary)
    }

    // MARK: - 保存位置

    private var saveTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            pathRow(label: "项目保存位置", path: settings.projectSaveDir, placeholder: AppSettings.defaultSaveDir.path) { url in
                settings.projectSaveDir = url
            }
            pathRow(label: "导出保存位置", path: settings.exportSaveDir, placeholder: AppSettings.defaultSaveDir.path) { url in
                settings.exportSaveDir = url
            }

            SSection(title: "自动保存") {
                HStack(spacing: 8) {
                    ForEach(AppSettings.autoSaveOptions, id: \.value) { opt in
                        Button {
                            settings.autoSaveInterval = opt.value
                        } label: {
                            Text(opt.label)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(settings.autoSaveInterval == opt.value ? .black : Color.labelPrimary)
                                .frame(maxWidth: .infinity, minHeight: 32)
                                .background(settings.autoSaveInterval == opt.value ? Color.accent : Color.white.opacity(0.08))
                                .cornerRadius(7)
                        }
                        .buttonStyle(.plain)
                    }
                }
                if settings.autoSaveInterval == 0 {
                    Text("关闭后需手动保存（⌘S）")
                        .font(.system(size: 10))
                        .foregroundColor(Color.accent.opacity(0.8))
                }
            }

            // 素材栏顶上「视频 / 音频 / … / 调节」那块分类按钮排几行
            SSection(title: "素材分类按钮") {
                HStack(spacing: 8) {
                    ForEach([(2, "两行"), (1, "一行")], id: \.0) { opt in
                        Button {
                            libraryCategoryRows = opt.0
                        } label: {
                            Text(opt.1)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(libraryCategoryRows == opt.0 ? .black : Color.labelPrimary)
                                .frame(width: 72, height: 28)
                                .background(libraryCategoryRows == opt.0 ? Color.accent : Color.white.opacity(0.08))
                                .cornerRadius(7)
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                }
            }
        }
    }

    // MARK: - 图片

    private var imageTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("去除背景")

            Text("抠图方式")
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(Color.labelSecondary)

            BGEnginePicker(selection: Binding(
                get: { settings.bgRemovalEngine },
                set: { settings.bgRemovalEngine = $0 }
            ))

            if settings.bgRemovalEngine.needsDownload {
                VStack(spacing: 4) {
                    ForEach(BiRefNetModel.allCases) { model in
                        componentCard(
                            title: model.featureName,
                            detail: model.featureDetail,
                            infoText: model.infoText,
                            folder: BiRefNetModel.supportDir,
                            state: biRefNetStates[model] ?? .notDownloaded,
                            selection: (isSelected: settings.biRefNetModel == model,
                                        onSelect: { settings.biRefNetModel = model }),
                            onDownload: { downloadBiRefNet(model) },
                            onUninstall: { deleteBiRefNet(model) }
                        )
                    }
                }
            }

        }
    }

    private func refreshBiRefNetStates() {
        for m in BiRefNetModel.allCases {
            if case .downloading = biRefNetStates[m] { continue }
            biRefNetStates[m] = m.isDownloaded ? .downloaded : .notDownloaded
        }
    }

    private func downloadBiRefNet(_ model: BiRefNetModel) {
        biRefNetStates[model] = .downloading(0)
        Task {
            do {
                try await model.download { pct in
                    DispatchQueue.main.async { biRefNetStates[model] = .downloading(pct) }
                }
                await MainActor.run {
                    biRefNetStates[model] = .downloaded
                    settings.biRefNetModel = model
                }
            } catch {
                await MainActor.run { biRefNetStates[model] = .failed(error.localizedDescription) }
            }
        }
    }

    private func deleteBiRefNet(_ model: BiRefNetModel) {
        try? model.delete()
        refreshBiRefNetStates()
    }

    // MARK: - 音频

    private var audioTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("生成配乐")

            componentCard(
                title: "配乐生成组件",
                detail: "按一句描述生成配乐，可以是纯音乐，也可以带人声歌词",
                infoText: "使用 ACE-Step 1.5（本地运行），约 4.4 GB",
                folder: MusicGenerator.supportDir,
                state: aceStepState,
                onDownload: { downloadAceStepModel() },
                onUninstall: {
                    try? MusicGenerator.uninstallModel()
                    refreshAceStepState()
                }
            )

            if !MusicGenerator.binariesReady {
                Text("未检测到配乐生成程序 ace-lm / ace-synth，功能暂不可用。")
                    .font(.system(size: 10))
                    .foregroundColor(.orange.opacity(0.8))
            }

            sectionTitle("分离音轨")

            componentCard(
                title: "音轨分离组件",
                detail: "把混音拆成人声、鼓、贝斯、吉他、钢琴等独立音轨",
                infoText: "使用 Demucs v4（6 轨），约 55 MB",
                folder: AudioSeparator.supportDir,
                state: demucsState,
                onDownload: { downloadDemucsModel() },
                onUninstall: {
                    try? AudioSeparator.uninstallModel()
                    refreshDemucsState()
                }
            )

            if !AudioSeparator.demucsReady {
                Text("未检测到分离组件 demucs.cpp.main，功能暂不可用。")
                    .font(.system(size: 10))
                    .foregroundColor(.orange.opacity(0.8))
            }

            Text("生成哪些音轨")
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(Color.labelSecondary)

            VStack(spacing: 4) {
                ForEach(AudioSeparator.Stem.allCases, id: \.rawValue) { stem in
                    stemRow(stem)
                }
            }


            Text("分离产物")
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(Color.labelSecondary)

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(separatedFiles.isEmpty
                         ? "暂无分离产物"
                         : "\(separatedFiles.count) 个文件 · \(formatBytes(separatedBytes))")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Color.labelPrimary)
                    Text(cleanHint ?? "分离出的音频只增不删，清理时会保留当前项目正在使用的文件")
                        .font(.system(size: 10))
                        .foregroundColor(cleanHint == nil ? Color.labelSecondary : Color.accent.opacity(0.9))
                }

                Spacer()

                Button {
                    NSWorkspace.shared.open(AudioSeparator.separatedDir)
                } label: {
                    Text("打开目录")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(Color.labelPrimary)
                        .padding(.horizontal, 8).frame(height: 24)
                        .background(Color.white.opacity(0.08))
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(separatedFiles.isEmpty)
                .opacity(separatedFiles.isEmpty ? 0.4 : 1)

                Button { cleanSeparated() } label: {
                    Text("清理")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(Color.accent)
                        .padding(.horizontal, 10).frame(height: 24)
                        .background(Color.accent.opacity(0.15))
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(separatedFiles.isEmpty)
                .opacity(separatedFiles.isEmpty ? 0.4 : 1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Color.white.opacity(0.04))
            .cornerRadius(7)
        }
    }

    private func formatBytes(_ n: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: n, countStyle: .file)
    }

    private func refreshSeparated() {
        separatedFiles = AudioSeparator.separatedFiles()
        separatedBytes = AudioSeparator.totalSize(of: separatedFiles)
        // 清理结果只对本次操作有效，重开设置页不该看到上次的残留提示
        cleanHint = nil
    }

    /// 当前项目引用到的文件路径。复合片段递归展平后一起收集——宁可漏删也不能误删
    private func usedFilePaths() -> Set<String> {
        var paths = Set<String>()
        func add(_ url: URL?) {
            if let url { paths.insert(url.standardizedFileURL.path) }
        }
        for asset in project.mediaAssets { add(asset.url) }
        for track in project.audioTracks { for clip in track.clips { add(clip.url) } }
        for track in project.videoTracks { for clip in track.clips { add(clip.url) } }
        for track in project.compoundTracks {
            for compound in track.clips {
                let flat = compound.flattened()
                for sub in flat.audioTracks { for clip in sub.clips { add(clip.url) } }
                for sub in flat.videoTracks { for clip in sub.clips { add(clip.url) } }
            }
        }
        return paths
    }

    private func cleanSeparated() {
        refreshSeparated()
        let used = usedFilePaths()
        let removable = separatedFiles.filter { !used.contains($0.standardizedFileURL.path) }
        guard !removable.isEmpty else {
            cleanHint = "\(separatedFiles.count) 个文件都在当前项目中使用，没有可清理的"
            return
        }

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "清理分离产物"
        alert.informativeText = """
        将把 \(removable.count) 个文件（\(formatBytes(AudioSeparator.totalSize(of: removable)))）移到废纸篓。

        当前项目正在使用的文件会保留，但其他项目引用的文件不在检查范围内。文件在废纸篓里可以还原。
        """
        alert.addButton(withTitle: "移到废纸篓")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        let result = AudioSeparator.trashFiles(removable)
        refreshSeparated()
        cleanHint = result.failed == 0
            ? "已把 \(result.moved) 个文件移到废纸篓"
            : "已移出 \(result.moved) 个，\(result.failed) 个失败（详见控制台）"
    }

    private func stemRow(_ stem: AudioSeparator.Stem) -> some View {
        let isOn = settings.separateKeepStems.contains(stem.rawValue)
        return Button {
            var keep = settings.separateKeepStems
            if let idx = keep.firstIndex(of: stem.rawValue) {
                // 至少保留一轨，否则输出会是全静音
                if keep.count > 1 { keep.remove(at: idx) }
            } else {
                keep.append(stem.rawValue)
            }
            settings.separateKeepStems = keep
        } label: {
            HStack(spacing: 10) {
                Image(systemName: isOn ? "checkmark.square.fill" : "square")
                    .font(.system(size: 13))
                    .foregroundColor(isOn ? Color.accent : Color.labelSecondary.opacity(0.5))

                VStack(alignment: .leading, spacing: 1) {
                    Text(stem.displayName)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Color.labelPrimary)
                    Text(stem.hint)
                        .font(.system(size: 10))
                        .foregroundColor(Color.labelSecondary.opacity(0.6))
                        .lineLimit(1)
                }
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Color.white.opacity(isOn ? 0.06 : 0.02))
            .cornerRadius(7)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func refreshAceStepState() {
        if case .downloading = aceStepState { return }
        aceStepState = MusicGenerator.modelReady ? .downloaded : .notDownloaded
    }

    private func downloadAceStepModel() {
        aceStepState = .downloading(0)
        Task {
            do {
                try await MusicGenerator.downloadModel { pct in
                    DispatchQueue.main.async { aceStepState = .downloading(pct) }
                }
                await MainActor.run { aceStepState = .downloaded }
            } catch {
                await MainActor.run { aceStepState = .failed(error.localizedDescription) }
            }
        }
    }

    private func refreshDemucsState() {
        if case .downloading = demucsState { return }
        demucsState = AudioSeparator.modelReady ? .downloaded : .notDownloaded
    }

    private func downloadDemucsModel() {
        demucsState = .downloading(0)
        Task {
            do {
                try await AudioSeparator.downloadModel { pct in
                    DispatchQueue.main.async { demucsState = .downloading(pct) }
                }
                await MainActor.run { demucsState = .downloaded }
            } catch {
                await MainActor.run { demucsState = .failed(error.localizedDescription) }
            }
        }
    }

    // MARK: - 字幕

    private var subtitleTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            translateSection

            sectionTitle("语音识别字幕")

            whisperSection

            sectionTitle("字幕转语音")

            ttsSection
        }
    }

    /// 字幕转语音。跟上面的语音识别正好反过来：一个语音变字幕，一个字幕变语音
    private var ttsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("语音合成模型")
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(Color.labelSecondary)

            TTSProviderPicker(selection: Binding(
                get: { settings.effectiveTTSProvider },
                set: { settings.ttsProvider = $0 }
            ))

            Button {
                settings.ttsAutoFit.toggle()
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: settings.ttsAutoFit ? "checkmark.square.fill" : "square")
                        .font(.system(size: 13))
                        .foregroundColor(settings.ttsAutoFit ? Color.accent : Color.labelSecondary.opacity(0.5))
                    VStack(alignment: .leading, spacing: 1) {
                        Text("自动对齐字幕时长")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(Color.labelPrimary)
                        Text("生成后把超长的压到字幕长度，变速不变调")
                            .font(.system(size: 10))
                            .foregroundColor(Color.labelSecondary.opacity(0.6))
                    }
                    Spacer()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Color.white.opacity(settings.ttsAutoFit ? 0.06 : 0.02))
                .cornerRadius(7)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)


            Text("模型设置可在AI设置里进行设置")
                .font(.system(size: 10))
                .foregroundColor(Color.labelSecondary.opacity(0.6))
        }
    }

    private var whisperSection: some View {
        let displayDir = settings.whisperModelDir ?? WhisperTranscriber.supportDir
        return VStack(alignment: .leading, spacing: 12) {
            VStack(spacing: 4) {
                ForEach(WhisperTranscriber.ModelSize.allCases, id: \.rawValue) { model in
                    componentCard(
                        title: model.featureName,
                        detail: model.featureDetail,
                        infoText: model.infoText,
                        folder: displayDir,
                        state: modelStates[model] ?? .notDownloaded,
                        // 不给复选框了 —— **用哪个模型在「语音识别字幕」弹窗里选**，
                        // 这里只管下载和卸载
                        onDownload: { downloadModel(model) },
                        onUninstall: { deleteWhisperModel(model) }
                    )
                }
            }
        }
    }

    private var translateSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("字幕翻译")

            SSection(title: "翻译引擎") {
                IPicker(selection: Binding(
                    get: { settings.translateProvider.displayName },
                    set: { name in
                        if let p = AppSettings.TranslateProvider.allCases.first(where: { $0.displayName == name }) {
                            settings.translateProvider = p
                        }
                    }
                ), options: AppSettings.TranslateProvider.allCases.map { ($0.displayName, $0.displayName) }, height: 32)

                if settings.translateProvider == .google {
                    Text("免费，无需配置")
                        .font(.system(size: 10))
                        .foregroundColor(Color.labelSecondary.opacity(0.6))
                }

                if settings.translateProvider == .apple {
                    // 版本门槛必须跟 Translator.translateApple 里的 #available 一致。
                    // TranslationSession 类本身是 macOS 15，但我们用的
                    // init(installedSource:target:) 初始化器标的是 macOS 26 —— 这里写 15
                    // 会让 15~25 的用户看到"可用"，点翻译却静默返回原文、不报任何错
                    if #available(macOS 26, *) {
                        Text("使用系统内置翻译，无需 API Key（需先在系统设置中下载语言包）")
                            .font(.system(size: 10))
                            .foregroundColor(Color.labelSecondary.opacity(0.6))
                    } else {
                        Text("Apple 翻译需要 macOS 26 或更高版本")
                            .font(.system(size: 10))
                            .foregroundColor(.orange.opacity(0.8))
                    }
                }

                if settings.translateProvider.needsAPIKey {
                    apiKeyField(
                        label: settings.translateProvider.keyLabel,
                        placeholder: settings.translateProvider.keyPlaceholder,
                        text: translateKeyBinding
                    )
                }

                if settings.translateProvider.needsSecretKey {
                    apiKeyField(
                        label: settings.translateProvider.secretLabel,
                        placeholder: settings.translateProvider.secretPlaceholder,
                        text: translateSecretBinding
                    )
                }
            }
        }
    }

    // MARK: - 视频

    private var sceneDetectTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("智能分割")

            componentCard(
                title: "智能分割组件",
                detail: "基于内容分析的智能场景切割",
                infoText: "使用 PySceneDetect 组件（含 Python 运行时），\(SceneDetector.componentSize)",
                folder: SceneDetector.supportDir,
                state: sceneDetectState,
                onDownload: { downloadSceneDetect() },
                onUninstall: {
                    try? SceneDetector.uninstall()
                    refreshSceneDetectState()
                }
            )

            sectionTitle("清晰度提升")

            Text("超分引擎")
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(Color.labelSecondary)

            ClarityEnginePicker(selection: Binding(
                get: { settings.clarityEngine },
                set: { settings.clarityEngine = $0 }
            ))

            Text(settings.clarityEngine.hint)
                .font(.system(size: 10))
                .foregroundColor(Color.labelSecondary.opacity(0.6))
                .fixedSize(horizontal: false, vertical: true)

            if settings.clarityEngine.isCloud {
                // 云端引擎没有本地模型可下载，要的是一把 Key。费用走用户自己的账号
                apiKeyField(
                    label: "fal.ai API Key",
                    placeholder: "在 fal.ai/dashboard/keys 创建",
                    text: Binding(
                        get: { settings.falAPIKey },
                        set: { settings.falAPIKey = $0 }
                    )
                )
            } else if settings.clarityEngine.usesProModel {
                // 高质量本地模型：一个倍数一张卡片。Real-CUGAN 有 2 倍和 4 倍
                // 两套权重，各自独立下载——只用 4 倍的人不该被迫连 2 倍一起下
                ForEach([2, 4], id: \.self) { s in
                    if let pro = settings.clarityEngine.proModel(scale: s), pro.scale == s {
                        componentCard(
                            title: pro.displayName,
                            detail: pro.detail,
                            infoText: pro.infoText,
                            folder: ClarityProModel.supportDir,
                            state: clarityProStates[pro] ?? .notDownloaded,
                            onDownload: { downloadClarityProModel(pro) },
                            onUninstall: {
                                try? pro.delete()
                                refreshClarityProStates()
                            }
                        )
                    }
                }
            } else if settings.clarityEngine == .system {
                // 系统超分只有 4 倍这一档，模型也由系统管
                componentCard(
                    title: "4 倍提升",
                    detail: "把低清素材放大到 4 倍分辨率，画质更好、逐帧更稳",
                    infoText: "使用系统自带的视频超分模型（VideoToolbox），由系统下载和更新",
                    folder: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0],
                    state: appleSRState,
                    onDownload: { downloadAppleSRModel() },
                    onUninstall: { /* 系统模型由系统管理，应用侧不做卸载 */ }
                )
            } else {
                ForEach(ClarityModel.allCases) { model in
                    componentCard(
                        title: model == .x2 ? "2 倍提升" : "4 倍提升",
                        detail: model == .x2 ? "把低清素材放大到 2 倍分辨率" : "把低清素材放大到 4 倍分辨率",
                        infoText: "使用 FSRCNN 超分辨率模型，约 20 KB",
                        folder: ClarityModel.supportDir,
                        state: clarityModelStates[model] ?? .notDownloaded,
                        onDownload: { downloadClarityModel(model) },
                        onUninstall: {
                            try? model.delete()
                            refreshClarityModelStates()
                        }
                    )
                }
            }

            sectionTitle("AI 剪辑")

            SSection(title: "") {
                IPicker(selection: Binding(
                    get: { settings.llmProvider.displayName },
                    set: { name in
                        if let p = AppSettings.LLMProvider.allCases.first(where: { $0.displayName == name }) {
                            settings.llmProvider = p
                        }
                    }
                ), options: AppSettings.LLMProvider.allCases.map { ($0.displayName, $0.displayName) }, height: 32)

                // Key 和接口地址跟「AI 设置」是同一份，那边填就行，这里不再重复一遍
                Text("模型设置可在AI设置里进行设置")
                    .font(.system(size: 10))
                    .foregroundColor(Color.labelSecondary.opacity(0.6))
            }
        }
    }

    private func refreshSceneDetectState() {
        if case .downloading = sceneDetectState { return }
        sceneDetectState = SceneDetector.isInstalled ? .downloaded : .notDownloaded
    }

    private func downloadSceneDetect() {
        sceneDetectState = .downloading(0)
        Task {
            do {
                try await SceneDetector.download { pct in
                    DispatchQueue.main.async { sceneDetectState = .downloading(pct) }
                }
                await MainActor.run { sceneDetectState = .downloaded }
            } catch {
                await MainActor.run { sceneDetectState = .failed(error.localizedDescription) }
            }
        }
    }

    private func refreshAppleSRState() {
        if case .downloading = appleSRState { return }
        if #available(macOS 26.0, *) {
            appleSRState = AppleSuperResolution.modelReady() ? .downloaded : .notDownloaded
        } else {
            appleSRState = .notDownloaded
        }
    }

    /// 请求系统下载超分模型。系统不给进度，只能等它回调，所以进度条固定在一个
    /// 位置转——比停在 0% 让人以为卡死好
    private func downloadAppleSRModel() {
        guard #available(macOS 26.0, *) else { return }
        appleSRState = .downloading(0.5)
        AppleSuperResolution.downloadModel { err in
            DispatchQueue.main.async {
                if let e = err {
                    appleSRState = .failed(e.localizedDescription)
                } else {
                    refreshAppleSRState()
                }
            }
        }
    }

    private func refreshClarityModelStates() {
        for model in ClarityModel.allCases {
            if case .downloading = clarityModelStates[model] { continue }
            clarityModelStates[model] = model.isDownloaded ? .downloaded : .notDownloaded
        }
    }

    private func downloadClarityModel(_ model: ClarityModel) {
        clarityModelStates[model] = .downloading(0)
        Task {
            do {
                try await model.download { pct in
                    DispatchQueue.main.async { clarityModelStates[model] = .downloading(pct) }
                }
                await MainActor.run { clarityModelStates[model] = .downloaded }
            } catch {
                await MainActor.run { clarityModelStates[model] = .failed(error.localizedDescription) }
            }
        }
    }

    private func refreshClarityProStates() {
        for model in ClarityProModel.allCases {
            if case .downloading = clarityProStates[model] { continue }
            clarityProStates[model] = model.isDownloaded ? .downloaded : .notDownloaded
        }
    }

    private func downloadClarityProModel(_ model: ClarityProModel) {
        clarityProStates[model] = .downloading(0)
        Task {
            do {
                try await model.download { pct in
                    DispatchQueue.main.async { clarityProStates[model] = .downloading(pct) }
                }
                await MainActor.run { clarityProStates[model] = .downloaded }
            } catch {
                await MainActor.run { clarityProStates[model] = .failed(error.localizedDescription) }
            }
        }
    }

    // MARK: - AI 生成

    // MARK: - Agent

    // MARK: - Skills

    @ViewBuilder
    private var skillsTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            if skills.skills.isEmpty {
                // 一个都没有的时候不摆说明和列表，直接给缺省页
                emptyState(
                    icon: "elementLibrary",
                    text: "还没有 Skill。一个 Skill 是一个文件夹，里面放一份 SKILL.md 说明它该怎么做事，可以带脚本和素材。",
                    primary: ("导入", { importSkill() }),
                    secondary: ("打开 Skills 文件夹",
                                { NSWorkspace.shared.open(AgentSkills.rootURL) }))
            } else {
                Text("一个 Skill 是一个文件夹，里面一份 SKILL.md 说明该怎么做事。")
                    .font(.system(size: 10))
                    .foregroundColor(Color.labelSecondary.opacity(0.6))
                if let err = skillImportError {
                    Text(err)
                        .font(.system(size: 10))
                        .foregroundColor(Color(hex: "#FF9230"))
                }
                ForEach(skillGroups) { g in
                    VStack(spacing: 6) {
                        skillCard(g.parent, childCount: g.children.count,
                                  expanded: expandedSkills.contains(g.id)) {
                            if expandedSkills.contains(g.id) { expandedSkills.remove(g.id) }
                            else { expandedSkills.insert(g.id) }
                        }
                        if expandedSkills.contains(g.id) {
                            ForEach(g.children) { c in
                                skillCard(c)
                                    // 往里缩一截，一眼看出是谁的下属
                                    .padding(.leading, 18)
                            }
                        }
                    }
                }
            }
        }
        .onAppear { skills.reload() }
    }

    /// 空状态：一个图标 + 一行说明 + 两个按钮，居中摆
    private func emptyState(icon: String, text: String,
                            primary: (String, () -> Void),
                            secondary: (String, () -> Void)) -> some View {
        VStack(spacing: 10) {
            Image(nsImage: settingsTabIcon(icon, size: 34))
                .renderingMode(.template)
                .foregroundColor(Color.labelSecondary.opacity(0.28))
            Text(text)
                .font(.system(size: 10))
                .foregroundColor(Color.labelSecondary.opacity(0.6))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 300)
            HStack(spacing: 8) {
                smallActionButton(primary.0, action: primary.1)
                Button(action: secondary.1) {
                    Text(secondary.0)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(Color.labelSecondary)
                        .padding(.horizontal, 10).frame(height: 24)
                        .background(Color.white.opacity(0.08))
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 40)
    }

    /// 标题旁边那个 +。用时间轴那张 SVG，跟主界面加轨道是同一个图标
    private func addPlusButton(_ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(nsImage: TimelineSVGIcon.load("add"))
                .renderingMode(.template)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 16, height: 16)
                .foregroundColor(Color.labelSecondary)
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private func smallActionButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10, weight: .medium))
                .foregroundColor(Color.accent)
                .padding(.horizontal, 10).frame(height: 24)
                .background(Color.accent.opacity(0.15))
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    /// 一主多子的一组。caveman 是主，caveman-commit 这些是子
    private struct SkillGroup: Identifiable {
        let parent: AgentSkill
        let children: [AgentSkill]
        var id: String { parent.folderURL.lastPathComponent }
    }

    /// **按来源仓库分组**：一个仓库来的算一组。
    /// 主卡片优先挑名字跟仓库同名的那个（caveman 仓库里的 caveman）；
    /// 没有同名的就拿组里头一个当主。没有来源记录的（手动拖进来的）各算一组
    private var skillGroups: [SkillGroup] {
        let all = skills.skills
        var order: [String] = []          // 保持出现顺序，列表不会跳来跳去
        var buckets: [String: [AgentSkill]] = [:]

        for s in all {
            // 没有来源的用自己的路径当键，等于自成一组
            // Agent 自己存的也各算一组：它们 .source 都写 agent，不拆开的话会被当成同一个仓库并成一组
            let key = (s.source.isEmpty || s.source == AgentSkills.agentSource)
                ? "local:" + s.folderURL.path : s.source
            if buckets[key] == nil { order.append(key) }
            buckets[key, default: []].append(s)
        }

        return order.compactMap { key in
            guard var group = buckets[key] else { return nil }
            // 仓库地址最后一段就是仓库名，caveman.git → caveman
            let repoName = key
                .replacingOccurrences(of: ".git", with: "")
                .split(separator: "/").last.map(String.init) ?? ""
            let headIdx = group.firstIndex { $0.folderURL.lastPathComponent == repoName } ?? 0
            let head = group.remove(at: headIdx)
            return SkillGroup(parent: head,
                              children: group.sorted {
                                  $0.folderURL.lastPathComponent < $1.folderURL.lastPathComponent
                              })
        }
    }

    private func skillCard(_ sk: AgentSkill,
                           childCount: Int = 0,
                           expanded: Bool = false,
                           onToggleChildren: (() -> Void)? = nil) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(sk.name)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Color.labelPrimary)
                    if sk.hasScripts {
                        // 带脚本要标出来：装别人的 Skill 等于跑别人的代码
                        InfoBadge(text: "这个 Skill 带可执行脚本，运行前会先让你确认命令内容")
                    }
                    if childCount > 0, let onToggleChildren {
                        Button(action: onToggleChildren) {
                            HStack(spacing: 3) {
                                Text("\(childCount) 项")
                                    .font(.system(size: 9, weight: .medium))
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 7, weight: .bold))
                                    .rotationEffect(.degrees(expanded ? 90 : 0))
                            }
                            .foregroundColor(Color.accent.opacity(0.9))
                            .padding(.horizontal, 6)
                            .frame(height: 16)
                            .background(Color.accent.opacity(0.12))
                            .clipShape(Capsule())
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(expanded ? "收起子技能" : "展开子技能")
                    }
                    // 作者和更新时间跟标题同一排，卡片就只占两行
                    Text(skillSubtitle(sk))
                        .font(.system(size: 10))
                        .foregroundColor(Color.labelSecondary.opacity(0.5))
                        .lineLimit(1)
                }
                // 只露中文那一行，英文和被截掉的部分在 hover 气泡里。
                // 气泡就挂在**这一行文字**上并给它铺满宽度的命中区 ——
                // 挂在外层 VStack 上会盖住标题行那个展开按钮，点不动
                let lines = skillDescLines(sk)
                if !lines.zh.isEmpty {
                    Text(lines.zh)
                        .font(.system(size: 10))
                        .foregroundColor(Color.labelSecondary.opacity(0.6))
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .help(sk.description)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Spacer(minLength: 4)

            Button { NSWorkspace.shared.open(sk.folderURL) } label: {
                Image(nsImage: SidebarSVGIcon.load("folder"))
                    .renderingMode(.template)
                    .resizable().aspectRatio(contentMode: .fit)
                    .frame(width: 14, height: 14)
                    .foregroundColor(Color.labelSecondary)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .help("在访达中显示")

            Toggle("", isOn: Binding(get: { sk.isEnabled },
                                     set: { skills.setEnabled($0, for: sk) }))
                .settingsSwitch()

            // 跟组件卡片同一个控件：静止显示「已安装」，悬停变「卸载」并转红
            InstalledBadge(label: "已安装", onUninstall: { skills.delete(sk) })
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.05)))
    }

    /// 副标题里塞作者、更新时间和描述 —— 一行说清这是谁的、多新、干什么
    /// 描述拆成中英两行，跟聊天框 ＋ 菜单里用的是同一套约定
    private func skillDescLines(_ sk: AgentSkill) -> (zh: String, en: String) {
        let parts = sk.description
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard let first = parts.first else { return ("", "") }
        return (first, parts.count > 1 ? parts[1] : "")
    }

    /// 只放元信息，描述另起两行 —— 挤在一行里描述基本看不见
    private func skillSubtitle(_ sk: AgentSkill) -> String {
        var parts: [String] = [sk.author]
        if sk.updatedAt > .distantPast {
            let f = DateFormatter()
            f.dateFormat = "yy/M/d"
            parts.append("更新于 " + f.string(from: sk.updatedAt))
        }
        return parts.joined(separator: " · ")
    }

    private func importSkill() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.message = "选一个含 SKILL.md 的文件夹"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        skillImportError = skills.install(from: url)
    }

    // MARK: - MCP

    @ViewBuilder
    private var mcpTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            if mcp.servers.isEmpty {
                emptyState(
                    icon: "relink",
                    text: "还没有 MCP 服务。接进来之后，Agent 就能用外部工具 —— 本地进程填可执行命令，远程填完整 URL。",
                    primary: ("添加", { mcp.add() }),
                    secondary: ("什么是 MCP", {
                        if let u = URL(string: "https://modelcontextprotocol.io") {
                            NSWorkspace.shared.open(u)
                        }
                    }))
            } else {
                HStack {
                    Text("接外部工具。本地进程填可执行命令，远程填完整 URL。")
                        .font(.system(size: 10))
                        .foregroundColor(Color.labelSecondary.opacity(0.6))
                    Spacer()
                    Button("全部重连") { Task { await mcp.connectAll() } }
                        .buttonStyle(.plain)
                        .font(.system(size: 10))
                        .foregroundColor(Color.accent)
                }
                ForEach($mcp.servers) { $srv in
                    let editing = mcpEditing.contains(srv.id)
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                // 第一行：名字 + 铅笔 + 连接状态
                                HStack(spacing: 6) {
                                    TextField("名字", text: $srv.name)
                                        .textFieldStyle(.plain)
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundColor(Color.labelPrimary)
                                        .fixedSize()
                                    // 状态跟折叠箭头连在一起：点状态那一行就能展开工具清单
                                    mcpStatusLine(srv)
                                    Spacer(minLength: 0)
                                }
                                // 第二行：一句中文说明，鼠标停上去中英都给
                                if !srv.descZh.isEmpty {
                                    Text(srv.descZh)
                                        .font(.system(size: 10))
                                        .foregroundColor(Color.labelSecondary.opacity(0.6))
                                        .lineLimit(1)
                                        .help(srv.descEn.isEmpty ? srv.descZh
                                                                 : srv.descZh + "\n" + srv.descEn)
                                }
                            }
                            Spacer()
                            Button {
                                if editing { mcpEditing.remove(srv.id) }
                                else { mcpEditing.insert(srv.id) }
                            } label: {
                                Image(nsImage: SidebarSVGIcon.load("newChat", size: 13))
                                    .renderingMode(.template)
                                    .foregroundColor(editing ? Color.accent
                                                             : Color.labelSecondary.opacity(0.8))
                                    .frame(width: 24, height: 24)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help(editing ? "收起设置" : "改地址和连接方式")

                            Toggle("", isOn: $srv.isEnabled)
                                .settingsSwitch()
                            mcpConnectButton(srv)
                            InstalledBadge(label: "已添加", onUninstall: { mcp.remove(srv.id) })
                        }

                        // 地址和连接方式平时收着，点铅笔才露出来
                        if editing {
                            MCPTransportPicker(selection: $srv.transport)

                            // 跟设置里其它输入框同一副长相：深底、7 圆角、32 高
                            TextField(srv.transport == .stdio
                                      ? "npx -y @modelcontextprotocol/server-memory"
                                      : "https://example.com/mcp",
                                      text: $srv.command)
                                .textFieldStyle(.plain)
                                .font(.system(size: 12))
                                .foregroundColor(Color.labelPrimary)
                                .padding(.horizontal, 10)
                                .frame(height: 32)
                                .background(Color.white.opacity(0.06))
                                .cornerRadius(7)

                            // 远程服务多半要带令牌，直接给个口子，省得让人去猜
                            if srv.transport == .http {
                                TextField("Authorization（可留空，例：Bearer sk-xxx）",
                                          text: Binding(
                                            get: { srv.headers["Authorization"] ?? "" },
                                            set: { v in
                                                if v.isEmpty { srv.headers.removeValue(forKey: "Authorization") }
                                                else { srv.headers["Authorization"] = v }
                                            }))
                                    .textFieldStyle(.plain)
                                    .font(.system(size: 12))
                                    .foregroundColor(Color.labelPrimary)
                                    .padding(.horizontal, 10)
                                    .frame(height: 32)
                                    .background(Color.white.opacity(0.06))
                                    .cornerRadius(7)
                            }
                        }

                        mcpToolList(srv)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.05)))
                }
            }
        }
        // 打开这一页时连一次，让人一眼看到通没通
        .task { await mcp.ensureConnected() }
    }

    /// 状态那一行：一个色点 + 一句话
    @ViewBuilder
    private func mcpStatusLine(_ srv: MCPServerConfig) -> some View {
        let st = mcp.status[srv.id] ?? .idle
        let count = (mcp.tools[srv.id] ?? []).count
        let open = mcpToolsExpanded.contains(srv.id)
        let (color, text): (Color, String) = {
            switch st {
            case .idle:            return (Color.labelSecondary.opacity(0.4), "未连接")
            case .connecting:      return (Color(hex: "#E8A54B"), "连接中…")
            case .ready(let n):    return (Color(hex: "#5DB85D"), "已连接 · \(n) 个工具")
            case .failed(let m):   return (Color(hex: "#FF6B6B"), "连不上：" + m)
            }
        }()
        Button {
            guard count > 0 else { return }
            if open { mcpToolsExpanded.remove(srv.id) } else { mcpToolsExpanded.insert(srv.id) }
        } label: {
            HStack(spacing: 4) {
                Circle().fill(color).frame(width: 5, height: 5)
                Text(text)
                    .font(.system(size: 10))
                    .foregroundColor(color)
                    .lineLimit(1)
                if count > 0 {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 7, weight: .bold))
                        .foregroundColor(color.opacity(0.8))
                        .rotationEffect(.degrees(open ? 90 : 0))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(count == 0)
        .help(count > 0 ? (open ? "收起工具清单" : "看看有哪些工具") : text)
    }

    /// 连接按钮。跟右边「已添加」同一副长相，宽度也一样，两个挨着才齐
    private func mcpConnectButton(_ srv: MCPServerConfig) -> some View {
        let busy = mcp.status[srv.id] == .connecting
        return Button { Task { await mcp.connect(srv.id) } } label: {
            Text(busy ? "连接中" : "连接")
                .font(.system(size: 10, weight: .medium))
                .foregroundColor(Color.accent.opacity(busy ? 0.5 : 0.9))
                .frame(width: 52, height: 24)
                .background(Color.accent.opacity(0.12))
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(busy)
        .help("重新连一次这个服务")
    }

    /// 对方给出的工具清单。默认收起 —— 一个服务动辄十几二十个工具，
    /// 全摊开的话设置页要滚半天
    @ViewBuilder
    private func mcpToolList(_ srv: MCPServerConfig) -> some View {
        let list = mcp.tools[srv.id] ?? []
        if !list.isEmpty {
            // 展不展开由状态那一行的箭头管，这里只负责列
            if mcpToolsExpanded.contains(srv.id) {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(list) { t in
                        HStack(alignment: .top, spacing: 5) {
                            Text("·").foregroundColor(Color.labelSecondary.opacity(0.5))
                            VStack(alignment: .leading, spacing: 1) {
                                Text(t.name)
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundColor(Color.labelPrimary.opacity(0.85))
                                if !t.description.isEmpty {
                                    Text(t.description)
                                        .font(.system(size: 9))
                                        .foregroundColor(Color.labelSecondary.opacity(0.6))
                                        .lineLimit(2)
                                }
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 2)
            }
        }
    }

    private var agentGeneralTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                sectionTitle("聊天界面")
                // 跟属性区一个长相。ICapsuleSlider 自带胶囊底，不再套外层卡片，
                // 不然是卡片里再嵌一层底色。rounded() 是因为它是连续滑块，
                // 没有 step，不收一下字号会变成 13.7 这种
                ICapsuleSlider(label: "正文字号", value: Binding(
                    get: { settings.chatFontSize },
                    set: { settings.chatFontSize = $0.rounded() }
                ), range: 11...20, unit: "pt", labelWidth: 48)
                Text("你发的话、AI 的回答、输入框都跟着这个字号走。")
                    .font(.system(size: 10))
                    .foregroundColor(Color.labelSecondary.opacity(0.6))

                sectionTitle("执行")
                ICapsuleSlider(label: "步数上限", value: Binding(
                    get: { settings.agentMaxSteps },
                    set: { settings.agentMaxSteps = $0.rounded() }
                ), range: 10...300, unit: "步", labelWidth: 48)
                Text("一轮里最多让它调多少次工具，到顶就停下来报「步数用完了」。调大能干更长的活，代价是绕起圈来也更费 token。")
                    .font(.system(size: 10))
                    .foregroundColor(Color.labelSecondary.opacity(0.6))

                sectionTitle("记忆")
                // 跟 Skill / MCP 一个长相的卡片
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("记住你的习惯")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(Color.labelPrimary)
                        Text("关掉之后它不再读也不再写记忆，下面这些条目会留着但不生效。")
                            .font(.system(size: 10))
                            .foregroundColor(Color.labelSecondary.opacity(0.6))
                            .lineLimit(1)
                    }
                    Spacer()
                    Button { NSWorkspace.shared.open(AgentMemory.folderURL) } label: {
                        Image(nsImage: SidebarSVGIcon.load("folder"))
                            .renderingMode(.template)
                            .resizable().aspectRatio(contentMode: .fit)
                            .frame(width: 14, height: 14)
                            .foregroundColor(Color.labelSecondary)
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("在访达中打开记忆文件所在的文件夹")

                    Toggle("", isOn: Binding(get: { settings.agentMemoryEnabled },
                                             set: { settings.agentMemoryEnabled = $0 }))
                        .settingsSwitch()
                }
                .padding(.horizontal, 12).padding(.vertical, 10)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.05)))

                memoryList(title: "长期习惯（所有项目通用）",
                           entries: memory.global, isGlobal: true)
                memoryList(title: "本项目的设定",
                           entries: memory.project, isGlobal: false)
            }
        }
    }

    @ViewBuilder
    private func memoryList(title: String, entries: [MemoryEntry], isGlobal: Bool) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(Color.labelSecondary)
                Spacer()
                if !entries.isEmpty {
                    Button("全部清除") { memory.clear(isGlobal: isGlobal) }
                        .buttonStyle(.plain)
                        .font(.system(size: 10))
                        .foregroundColor(Color.labelSecondary.opacity(0.6))
                }
            }
            if entries.isEmpty {
                Text(isGlobal ? "还没记下什么。你说「以后字幕都用 XX」这类话时它会自己记。"
                              : "这个项目还没有专属设定。")
                    .font(.system(size: 10))
                    .foregroundColor(Color.labelSecondary.opacity(0.6))
            } else {
                ForEach(entries) { e in
                    HStack(spacing: 6) {
                        // 直接可编辑：记错了要能改，不能只有删掉重来一条路
                        TextField("", text: Binding(
                            get: { e.text },
                            set: { memory.update(id: e.id, text: $0, isGlobal: isGlobal) }))
                            .textFieldStyle(.plain)
                            .font(.system(size: 11))
                            .foregroundColor(Color.labelPrimary)
                        Button { memory.remove(id: e.id, isGlobal: isGlobal) } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 8, weight: .semibold))
                                .foregroundColor(Color.labelSecondary)
                                .frame(width: 16, height: 16)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 5).fill(Color.white.opacity(0.05)))
                }
            }
        }
    }

    private var aiVideoTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("生成模型")

            SSection(title: "") {
                AIProviderPicker(selection: Binding(
                    get: { settings.aiProvider },
                    set: { settings.aiProvider = $0 }
                ))
            }

            if let provider = AIVideoService.Provider(rawValue: settings.aiProvider) {
                if provider == .aceStep {
                    // 本地模型没有 Key 可填，只说清楚去哪下载、现在装没装
                    Text(MusicGenerator.isReady
                         ? "在本机运行，不需要 API Key。模型已安装，可以直接生成配乐。"
                         : "在本机运行，不需要 API Key。需要先到 设置 → 音频 → 生成配乐 下载模型（约 4.4 GB）。")
                        .font(.system(size: 11))
                        .foregroundColor(MusicGenerator.isReady ? Color.labelSecondary : .orange.opacity(0.85))
                        .fixedSize(horizontal: false, vertical: true)
                } else if provider == .minimaxTTS {
                    apiKeyField(
                        label: "API Key",
                        placeholder: "输入 MiniMax API Key",
                        text: Binding(
                            get: { settings.providerAPIKey(for: provider.rawValue) },
                            set: { settings.setProviderAPIKey($0, for: provider.rawValue) }
                        )
                    )
                    ttsSpeedSlider
                    endpointField(
                        label: "接口地址（选填）",
                        placeholder: "国内留空；海外账号填 https://api.minimax.io",
                        text: Binding(
                            get: { settings.providerBaseURL(for: provider.rawValue) },
                            set: { settings.setProviderBaseURL($0, for: provider.rawValue) }
                        )
                    )

                        .font(.system(size: 10))
                        .foregroundColor(Color.labelSecondary.opacity(0.6))
                } else if provider == .nanobanana2 {
                    apiKeyField(
                        label: "API Key",
                        placeholder: "输入 Google AI API Key",
                        text: Binding(
                            get: { settings.providerAPIKey(for: provider.rawValue) },
                            set: { settings.setProviderAPIKey($0, for: provider.rawValue) }
                        )
                    )
                    // 两个型号是两个模型名，聊天框那排的子模型下拉切的就是用哪一栏
                    endpointField(
                        label: "Nanobanana 2 接入点 / 模型名",
                        placeholder: "gemini-3.1-flash-image",
                        text: Binding(get: { settings.nanobananaEndpoint }, set: { settings.nanobananaEndpoint = $0 })
                    )
                    endpointField(
                        label: "Nanobanana Pro 接入点 / 模型名",
                        placeholder: "gemini-3-pro-image",
                        text: Binding(get: { settings.nanobananaProEndpoint }, set: { settings.nanobananaProEndpoint = $0 })
                    )
                    Text("留空用括号里的默认名；走中转站时填它给的模型名")
                        .font(.system(size: 10))
                        .foregroundColor(Color.labelSecondary.opacity(0.6))
                } else if provider == .seedream {
                    apiKeyField(
                        label: "API Key",
                        placeholder: "输入火山方舟 API Key",
                        text: Binding(get: { settings.seedanceApiKey }, set: { settings.seedanceApiKey = $0 })
                    )
                    endpointField(
                        label: "接入点 ID（可留空）",
                        placeholder: "留空就用上面选的模型",
                        text: Binding(get: { settings.seedreamEndpoint }, set: { settings.seedreamEndpoint = $0 })
                    )
                    Text("与 Seedance 共用火山方舟 API Key。接入点 ID 可以不填 —— "
                         + "不填就用聊天框下拉里选的那个模型；自己在「接入点管理」里建过 ep-xxxxx 才需要填。"
                         + "5.0 Pro 一次只能出 1 张，要一次多张就在聊天框把模型切到 5.0 Lite")
                        .font(.system(size: 10))
                        .foregroundColor(Color.labelSecondary.opacity(0.6))
                } else if provider == .seedance || provider == .seedance15 {
                    apiKeyField(
                        label: "API Key",
                        placeholder: "输入火山方舟 API Key",
                        text: Binding(get: { settings.seedanceApiKey }, set: { settings.seedanceApiKey = $0 })
                    )
                    if provider == .seedance {
                        // 2.0 和 2.5 在火山方舟是两个模型，各自要建接入点，
                        // 聊天框那排的子模型下拉切的就是用哪一个
                        endpointField(
                            label: "Seedance 2.0 接入点 ID",
                            placeholder: "ep-xxxxx...",
                            text: Binding(get: { settings.seedanceEndpoint }, set: { settings.seedanceEndpoint = $0 })
                        )
                        endpointField(
                            label: "Seedance 2.5 接入点 ID",
                            placeholder: "留空用 doubao-seedance-2-5-260628",
                            text: Binding(get: { settings.seedance25Endpoint }, set: { settings.seedance25Endpoint = $0 })
                        )
                    } else {
                        endpointField(
                            label: "接入点 ID",
                            placeholder: "ep-xxxxx...",
                            text: Binding(get: { settings.seedance15Endpoint }, set: { settings.seedance15Endpoint = $0 })
                        )
                    }
                    Text("在火山方舟「接入点管理」中为每个模型创建接入点，填入对应 ID")
                        .font(.system(size: 10))
                        .foregroundColor(Color.labelSecondary.opacity(0.6))
                } else if provider == .kling {
                    apiKeyField(
                        label: "API Key",
                        placeholder: "适用于所有模型，推荐填这个",
                        text: Binding(
                            get: { settings.providerAPIKey(for: provider.rawValue) },
                            set: { settings.setProviderAPIKey($0, for: provider.rawValue) }
                        )
                    )
                    apiKeyField(
                        label: "Access Key",
                        placeholder: "输入 Access Key",
                        text: Binding(get: { settings.aiAccessKey }, set: { settings.aiAccessKey = $0 })
                    )
                    apiKeyField(
                        label: "Secret Key",
                        placeholder: "输入 Secret Key",
                        text: Binding(get: { settings.aiSecretKey }, set: { settings.aiSecretKey = $0 })
                    )
                    endpointField(
                        label: "接口地址（选填）",
                        placeholder: "https://api.klingai.com",
                        text: Binding(
                            get: { settings.providerBaseURL(for: provider.rawValue) },
                            set: { settings.setProviderBaseURL($0, for: provider.rawValue) }
                        )
                    )
                    Text("Access Key / Secret Key 只对旧版 API 有效，新模型请用上面的 API Key；"
                         + "接口地址留空走官方。子模型的 model_name 只核实到 kling-v3，"
                         + "Turbo / Omni 是按命名规律推的")
                        .font(.system(size: 10))
                        .foregroundColor(Color.labelSecondary.opacity(0.6))
                        .fixedSize(horizontal: false, vertical: true)
                } else if provider == .runway {
                    apiKeyField(
                        label: "API Key",
                        placeholder: "输入 Runway API Key",
                        text: Binding(get: { settings.aiAccessKey }, set: { settings.aiAccessKey = $0 })
                    )
                } else if provider == .fishAudio {
                    apiKeyField(
                        label: "API Key",
                        placeholder: "输入 Fish Audio API Key",
                        text: Binding(
                            get: { settings.providerAPIKey(for: provider.rawValue) },
                            set: { settings.setProviderAPIKey($0, for: provider.rawValue) }
                        )
                    )
                    fishVoiceSection
                    ttsSpeedSlider
                } else {
                    apiKeyField(
                        label: "API Key",
                        placeholder: "输入 \(provider.displayName) API Key",
                        text: Binding(
                            get: { settings.providerAPIKey(for: provider.rawValue) },
                            set: { settings.setProviderAPIKey($0, for: provider.rawValue) }
                        )
                    )
                    // Grok 的图片/视频也常走中转，一并放开接口地址
                    if provider.category == .text || provider == .grokImage
                        || provider == .grokVideo || provider == .gptImage2 || provider == .minimax {
                        endpointField(
                            label: "接口地址（选填）",
                            placeholder: defaultEndpointHint(provider),
                            text: Binding(
                                get: { settings.providerBaseURL(for: provider.rawValue) },
                                set: { settings.setProviderBaseURL($0, for: provider.rawValue) }
                            )
                        )
                        Text("接口地址留空用官方，用第三方中转时填它的完整地址；"
                             + "Apikey和接口地址与「视频分析」共用，在任一处填写，另一处自动生效")
                            .font(.system(size: 10))
                            .foregroundColor(Color.labelSecondary.opacity(0.6))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            sectionTitle("联网搜索引擎")

            SSection(title: "") {
                SearchEnginePicker(selection: Binding(
                    get: { settings.searchEngine },
                    set: { settings.searchEngine = $0 }
                ))

                if settings.searchEngine == .brave {
                    apiKeyField(
                        label: "Brave Search Key",
                        placeholder: "输入 Brave Search API Key",
                        text: Binding(get: { settings.braveSearchKey }, set: { settings.braveSearchKey = $0 })
                    )
                } else {
                    apiKeyField(
                        label: "Tavily API Key",
                        placeholder: "tvly-...",
                        text: Binding(get: { settings.tavilySearchKey }, set: { settings.tavilySearchKey = $0 })
                    )
                }

                Text("配置后文字模型支持联网搜索")
                    .font(.system(size: 10))
                    .foregroundColor(Color.labelSecondary.opacity(0.6))
            }

        }
    }

    /// 语速。原来在「字幕」页的字幕转语音那栏，挪到这边跟音色放一起；
    /// 存的还是同一个 ttsSpeed，两处都生效
    private var ttsSpeedSlider: some View {
        VStack(alignment: .leading, spacing: 4) {
            ICapsuleSlider(label: "语速", value: Binding(
                get: { settings.ttsSpeed },
                set: { settings.ttsSpeed = $0 }
            ), range: 0.5...2.0, decimals: 2, unit: "x", labelWidth: 28)
            Text("生成的语音常比字幕长，调到 1.1~1.3 可缓解，剩下的交给「自动对齐字幕时长」")
                .font(.system(size: 10))
                .foregroundColor(Color.labelSecondary.opacity(0.6))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Fish Audio 音色模型

    private var fishVoiceSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("音色模型")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(Color.labelSecondary)
                Spacer()
                Button {
                    settings.fishVoices.append(AppSettings.FishVoice())
                } label: {
                    Text("+ 添加")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(Color.accent)
                        .padding(.horizontal, 8).frame(height: 22)
                        .background(Color.accent.opacity(0.15))
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }

            // 「默认音色」作为一个显式选项排在最前。原来它是隐式的——不选任何一行
            // 就等于用默认，得靠"再点一次取消选中"才能回到它，既不好发现也不像
            // 单选该有的样子。现在它就是单选组里的一项，选中它 = 用服务端默认音色。
            defaultVoiceRow

            ForEach($settings.fishVoices) { $voice in
                fishVoiceRow($voice)
            }

        }
    }

    /// 单选组里的「默认音色」项：选中它就是把 fishSelectedVoice 清空。
    /// 结构跟 fishVoiceRow 保持一致（同样是 Button 包圆点、同样没有外层
    /// padding），否则圆点会跟下面几行错开——上一版加了 .padding(.horizontal, 6)
    /// 就往右偏了 6pt
    private var defaultVoiceRow: some View {
        let isOn = settings.fishSelectedVoice.isEmpty
        return HStack(spacing: 6) {
            Button {
                settings.fishSelectedVoice = ""
            } label: {
                Image(systemName: isOn ? "largecircle.fill.circle" : "circle")
                    .font(.system(size: 12))
                    .foregroundColor(isOn ? Color.accent : Color.labelSecondary.opacity(0.5))
            }
            .buttonStyle(.plain)

            Text("默认音色")
                .font(.system(size: 11))
                .foregroundColor(Color.labelPrimary)
            Spacer()
        }
        .frame(height: 24)
    }

    private func fishVoiceRow(_ voice: Binding<AppSettings.FishVoice>) -> some View {
        let vid = voice.wrappedValue.id
        let isOn = settings.fishSelectedVoice == vid.uuidString
        return HStack(spacing: 6) {
            // 单选互斥：点一下就是选中它，不再"点第二次取消"。要回默认音色就点
            // 上面那行「默认音色」——取消选中这个动作在单选组里本来就没有位置
            Button {
                settings.fishSelectedVoice = vid.uuidString
            } label: {
                Image(systemName: isOn ? "largecircle.fill.circle" : "circle")
                    .font(.system(size: 12))
                    .foregroundColor(isOn ? Color.accent : Color.labelSecondary.opacity(0.5))
            }
            .buttonStyle(.plain)

            TextField("模型 ID", text: voice.modelID)
                .textFieldStyle(.plain)
                .font(.system(size: 11))
                .foregroundColor(Color.labelPrimary)
                .padding(.horizontal, 6)
                .frame(height: 24)
                .background(Color.white.opacity(0.06))
                .cornerRadius(5)

            TextField("备注", text: voice.note)
                .textFieldStyle(.plain)
                .font(.system(size: 11))
                .foregroundColor(Color.labelPrimary)
                .padding(.horizontal, 6)
                .frame(width: 96, height: 24)
                .background(Color.white.opacity(0.06))
                .cornerRadius(5)

            Button {
                // 删的正好是选中项时要一并清掉选中，否则会指向已不存在的音色
                if isOn { settings.fishSelectedVoice = "" }
                settings.fishVoices.removeAll { $0.id == vid }
            } label: {
                Image(nsImage: TimelineSVGIcon.load("delete", size: 12))
                    .renderingMode(.template)
                    .foregroundColor(Color.labelSecondary)
                    .frame(width: 20, height: 24)
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - 共用组件

    private func pathRow(label: String, path: URL?, placeholder: String, defaultDir: URL? = nil, onSelect: @escaping (URL?) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(Color.labelSecondary)
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Image(nsImage: SidebarSVGIcon.load("folder"))
                        .renderingMode(.template)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 14, height: 14)
                        .foregroundColor(Color.labelSecondary)
                    Text(path?.path ?? placeholder)
                        .font(.system(size: 11))
                        .foregroundColor(path == nil
                                         ? Color.labelSecondary.opacity(0.5)
                                         : Color.labelPrimary)
                        .lineLimit(1).truncationMode(.middle)
                    Spacer()
                }
                .padding(.horizontal, 10)
                .frame(height: 32)
                .background(Color.white.opacity(0.06))
                .cornerRadius(7)

                Button {
                    let panel = NSOpenPanel()
                    panel.canChooseFiles = false
                    panel.canChooseDirectories = true
                    panel.canCreateDirectories = true
                    panel.prompt = "选择"
                    if let dir = path ?? defaultDir {
                        panel.directoryURL = dir
                    }
                    if panel.runModal() == .OK { onSelect(panel.url) }
                } label: {
                    Text("选择")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(Color.labelPrimary)
                        .padding(.horizontal, 12)
                        .frame(height: 32)
                        .background(Color.white.opacity(0.1))
                        .cornerRadius(7)
                }
                .buttonStyle(.plain)

                if path != nil {
                    Button { onSelect(nil) } label: {
                        Text("重置")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(Color.labelSecondary)
                            .padding(.horizontal, 10)
                            .frame(height: 32)
                            .background(Color.white.opacity(0.06))
                            .cornerRadius(7)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func refreshModelStates() {
        for model in WhisperTranscriber.ModelSize.allCases {
            let url = modelFileURL(model)
            if FileManager.default.fileExists(atPath: url.path) {
                let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
                let size = (attrs?[.size] as? Int) ?? 0
                modelStates[model] = size > model.minFileSize ? .downloaded : .notDownloaded
            } else {
                if case .downloading = modelStates[model] { continue }
                modelStates[model] = .notDownloaded
            }
        }
    }

    private func modelFileURL(_ model: WhisperTranscriber.ModelSize) -> URL {
        let dir = settings.whisperModelDir ?? WhisperTranscriber.supportDir
        return dir.appendingPathComponent(model.fileName)
    }

    /// 卸载识别模型。原本这几个模型只能装不能卸——统一卡片给了卸载入口，这里补上实现
    private func deleteWhisperModel(_ model: WhisperTranscriber.ModelSize) {
        try? FileManager.default.removeItem(at: modelFileURL(model))
        refreshModelStates()
    }

    private func downloadModel(_ model: WhisperTranscriber.ModelSize) {
        modelStates[model] = .downloading(0)
        Task {
            do {
                try await WhisperTranscriber.downloadModel(model) { pct in
                    DispatchQueue.main.async { modelStates[model] = .downloading(pct) }
                }
                await MainActor.run {
                    modelStates[model] = .downloaded
                    settings.selectedWhisperModel = model
                }
            } catch {
                await MainActor.run {
                    modelStates[model] = .failed(error.localizedDescription)
                }
            }
        }
    }

    private var translateKeyBinding: Binding<String> {
        switch settings.translateProvider {
        case .deepL:
            return Binding(get: { settings.deeplAPIKey }, set: { settings.deeplAPIKey = $0 })
        case .youdao:
            return Binding(get: { settings.youdaoAppKey }, set: { settings.youdaoAppKey = $0 })
        case .volcano:
            return Binding(get: { settings.volcanoAccessKeyId }, set: { settings.volcanoAccessKeyId = $0 })
        default:
            return .constant("")
        }
    }

    private var translateSecretBinding: Binding<String> {
        switch settings.translateProvider {
        case .youdao:
            return Binding(get: { settings.youdaoAppSecret }, set: { settings.youdaoAppSecret = $0 })
        case .volcano:
            return Binding(get: { settings.volcanoSecretAccessKey }, set: { settings.volcanoSecretAccessKey = $0 })
        default:
            return .constant("")
        }
    }

    /// 输入框占位符里直接摆出官方地址，用户一看就知道该填什么形状的 URL
    private func defaultEndpointHint(_ provider: AIVideoService.Provider) -> String {
        switch provider {
        case .claude:      return "https://api.anthropic.com/v1/messages"
        case .gpt56:       return "https://api.openai.com/v1/chat/completions"
        case .deepseek_ai: return "https://api.deepseek.com/chat/completions"
        case .qwen:        return "https://dashscope.aliyuncs.com/compatible-mode/v1/chat/completions"
        case .glm:         return "https://open.bigmodel.cn/api/paas/v4/chat/completions"
        case .grok:        return "https://api.x.ai/v1/chat/completions"
        case .kimi:        return "https://api.moonshot.ai/v1/chat/completions"
        case .gptImage2:   return "https://api.openai.com"
        case .minimax:     return "国内留空；海外账号填 https://api.minimax.io"
        default:           return "https://.../v1/chat/completions"
        }
    }

    private func endpointField(label: String, placeholder: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(Color.labelSecondary)
            TextField(placeholder, text: text)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .foregroundColor(Color.labelPrimary)
                .padding(.horizontal, 10)
                .frame(height: 32)
                .background(Color.white.opacity(0.06))
                .cornerRadius(7)
        }
    }

    private func apiKeyField(label: String, placeholder: String, text: Binding<String>) -> some View {
        APIKeyField(label: label, placeholder: placeholder, text: text)
    }
}

/// API Key 输入框。
///
/// 必须用本地 @State 兜一层，不能直接把 SecureField 绑到外部 Binding：
/// 「AI 生成」那批 Key 存在 UserDefaults 里，setter 会调 objectWillChange.send()，
/// 于是每敲一个字符就触发整个 AppSettings 的观察者刷新、输入框被重建，
/// 字打不进去——表现就是「输入框点不动」。@Published 的那些 Key 没这个问题，
/// 所以同一个界面上有的能输有的不能，很容易看岔。
private struct APIKeyField: View {
    let label: String
    let placeholder: String
    let text: Binding<String>
    @State private var draft: String = ""
    @State private var loaded = false
    @State private var revealed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(Color.labelSecondary)
            // 用 AppKit 的 NSSecureTextField，不用 SwiftUI 的 SecureField：
            // 后者在这个面板里会出现「不显示 placeholder 且点不动」，而同一个面板里
            // 另一个同样写法的框却正常（实测换成 TextField 立刻可输入，
            // 说明是 SecureField 自身在这套窗口/宿主配置下的问题，不是绑定写错）
            HStack(spacing: 6) {
                // revealed 变了要换控件类（明文 / 圆点），NSViewRepresentable 不能中途换
                // 实例，靠 .id 强制重建
                SecureKeyField(text: $draft, placeholder: placeholder, revealed: revealed)
                    .id(revealed)
                Button { revealed.toggle() } label: {
                    Image(systemName: revealed ? "eye.slash" : "eye")
                        .font(.system(size: 11))
                        .foregroundColor(Color.labelSecondary)
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(revealed ? "隐藏" : "显示")
            }
                .padding(.horizontal, 10)
                .frame(height: 32)
                .background(Color.white.opacity(0.06))
                .cornerRadius(7)
                .onAppear {
                    guard !loaded else { return }
                    draft = text.wrappedValue
                    loaded = true
                }
                .onChange(of: draft) { _, v in
                    guard loaded, v != text.wrappedValue else { return }
                    text.wrappedValue = v
                }
                // 切换模型时把草稿换成新模型的 Key。
                //
                // 这里不能加 `&& !v.isEmpty`：切到一个没填过 Key 的供应商时新值就是空串，
                // 一屏蔽草稿就留着上一家的 Key 不放，界面上看着像「通义千问自带了
                // DeepSeek 的 Key」。更糟的是此时在框里敲一个字，就把上一家的 Key
                // 真写进这一家的存储了。
                //
                // 之所以非靠这条 onChange 不可：切供应商时 SwiftUI 复用同一个输入框实例，
                // onAppear 不会再走，@State draft 不会自己复位
                .onChange(of: text.wrappedValue) { _, v in
                    if v != draft { draft = v }
                }
        }
    }
}

/// 密码输入框。SwiftUI 的 SecureField 在这个设置面板里不可靠（见 APIKeyField 的说明），
/// 换成 AppKit 原生控件：既有圆点遮罩，也不会出现点不动的情况
private struct SecureKeyField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    /// true = 明文显示（眼睛按钮打开）
    var revealed: Bool = false

    func makeNSView(context: Context) -> NSTextField {
        let f: NSTextField = revealed ? NSTextField() : NSSecureTextField()
        f.isBordered = false
        f.drawsBackground = false          // 背景/圆角交给 SwiftUI 外层
        f.focusRingType = .none
        f.font = .systemFont(ofSize: 12)
        f.textColor = .labelColor          // 窗口锁了 darkAqua，这里就是白色
        f.placeholderString = placeholder
        f.lineBreakMode = .byTruncatingTail
        f.delegate = context.coordinator
        f.stringValue = text
        return f
    }

    func updateNSView(_ v: NSTextField, context: Context) {
        context.coordinator.text = $text
        v.placeholderString = placeholder
        // 只在外部真的换了值时回写，否则会把光标顶到末尾
        if v.stringValue != text { v.stringValue = text }
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var text: Binding<String>
        init(text: Binding<String>) { self.text = text }
        func controlTextDidChange(_ note: Notification) {
            guard let f = note.object as? NSTextField else { return }
            text.wrappedValue = f.stringValue
        }
    }
}

// MARK: - Section

private struct SSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !title.isEmpty {
                Text(title).font(.system(size: 11, weight: .medium))
                    .foregroundColor(Color.labelSecondary).tracking(0.4)
            }
            content
        }
    }
}

private struct AIProviderPicker: View {
    @Binding var selection: String
    @State private var hov = false

    private var currentLabel: String {
        AIVideoService.Provider(rawValue: selection)?.displayName ?? selection
    }

    var body: some View {
        Button(action: showMenu) {
            HStack(spacing: 6) {
                Text(currentLabel)
                    .font(.system(size: 12))
                    .foregroundColor(Color.labelPrimary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundColor(Color.labelSecondary)
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 32, maxHeight: 32)
            .background(Color.white.opacity(hov ? 0.10 : 0.06))
            .cornerRadius(7)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hov = $0 }
    }

    private func showMenu() {
        let menu = NSMenu()
        menu.minimumWidth = 200
        for cat in AIVideoService.ProviderCategory.allCases {
            let header = NSMenuItem(title: cat.rawValue, action: nil, keyEquivalent: "")
            header.isEnabled = false
            header.attributedTitle = NSAttributedString(string: cat.rawValue, attributes: [
                .font: NSFont.systemFont(ofSize: 11, weight: .medium),
                .foregroundColor: NSColor.secondaryLabelColor
            ])
            menu.addItem(header)
            for provider in AIVideoService.Provider.providers(for: cat) {
                menu.addItem(MenuRowView.item(title: provider.displayName,
                                              checked: provider.rawValue == selection,
                                              width: 200, indent: true) { selection = provider.rawValue })
            }
            menu.addItem(.separator())
        }
        if menu.items.last?.isSeparatorItem == true { menu.removeItem(at: menu.numberOfItems - 1) }
        menu.popUpHere()
    }
}

private struct TTSProviderPicker: View {
    @Binding var selection: AIVideoService.Provider
    @State private var hov = false

    var body: some View {
        Button(action: showMenu) {
            HStack(spacing: 6) {
                Text(selection.displayName)
                    .font(.system(size: 12))
                    .foregroundColor(Color.labelPrimary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundColor(Color.labelSecondary)
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 32, maxHeight: 32)
            .background(Color.white.opacity(hov ? 0.10 : 0.06))
            .cornerRadius(7)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hov = $0 }
    }

    private func showMenu() {
        NSMenu.picker(AppSettings.ttsProviders.map { p in
            (label: p.displayName, checked: p == selection, action: { selection = p })
        }).popUpHere()
    }
}

private struct BGEnginePicker: View {
    @Binding var selection: BackgroundRemover.Engine
    @State private var hov = false

    var body: some View {
        Button(action: showMenu) {
            HStack(spacing: 6) {
                Text(selection.label)
                    .font(.system(size: 12))
                    .foregroundColor(Color.labelPrimary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundColor(Color.labelSecondary)
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 32, maxHeight: 32)
            .background(Color.white.opacity(hov ? 0.10 : 0.06))
            .cornerRadius(7)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hov = $0 }
    }

    private func showMenu() {
        NSMenu.picker(BackgroundRemover.Engine.allCases.map { eng in
            (label: eng.label, checked: eng == selection, action: { selection = eng })
        }).popUpHere()
    }
}

private struct ClarityEnginePicker: View {
    @Binding var selection: AppSettings.ClarityEngine
    @State private var hov = false

    var body: some View {
        Button(action: showMenu) {
            HStack(spacing: 6) {
                Text(selection.label)
                    .font(.system(size: 12))
                    .foregroundColor(Color.labelPrimary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundColor(Color.labelSecondary)
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 32, maxHeight: 32)
            .background(Color.white.opacity(hov ? 0.10 : 0.06))
            .cornerRadius(7)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hov = $0 }
    }

    private func showMenu() {
        NSMenu.picker(AppSettings.ClarityEngine.allCases.map { eng in
            (label: eng.label, checked: eng == selection, action: { selection = eng })
        }).popUpHere()
    }
}

/// 连接方式的下拉。样式跟设置里其它几个选择器一致：整行、深底、右边一个箭头
private struct MCPTransportPicker: View {
    @Binding var selection: MCPServerConfig.Transport
    @State private var hov = false

    var body: some View {
        Button(action: showMenu) {
            HStack(spacing: 6) {
                Text(selection.rawValue)
                    .font(.system(size: 12))
                    .foregroundColor(Color.labelPrimary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundColor(Color.labelSecondary)
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 32, maxHeight: 32)
            .background(Color.white.opacity(hov ? 0.10 : 0.06))
            .cornerRadius(7)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hov = $0 }
    }

    private func showMenu() {
        NSMenu.picker(MCPServerConfig.Transport.allCases.map { t in
            (label: t.rawValue, checked: t == selection, action: { selection = t })
        }).popUpHere()
    }
}

private struct SearchEnginePicker: View {
    @Binding var selection: AppSettings.SearchEngine
    @State private var hov = false

    var body: some View {
        Button(action: showMenu) {
            HStack(spacing: 6) {
                Text(selection.rawValue)
                    .font(.system(size: 12))
                    .foregroundColor(Color.labelPrimary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundColor(Color.labelSecondary)
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 32, maxHeight: 32)
            .background(Color.white.opacity(hov ? 0.10 : 0.06))
            .cornerRadius(7)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hov = $0 }
    }

    private func showMenu() {
        NSMenu.picker(AppSettings.SearchEngine.allCases.map { eng in
            (label: eng.rawValue, checked: eng == selection, action: { selection = eng })
        }).popUpHere()
    }
}


private extension View {
    /// 设置里的开关。长相照抄属性区（橙色、缩到 0.53），但要把缩放空出来的
    /// 布局宽度收掉 —— `scaleEffect` 只缩画面不缩占位，开关画得只有 20 点宽、
    /// 却仍按 38 点占地方，左边就空出十几个点，跟前面那个图标离得老远。
    /// 视频页的组件卡片（图标紧挨着「已下载」）是没有这段空的，对齐它
    func settingsSwitch() -> some View {
        // trailing 对齐：缩放是按右边缘缩的，画面本来就贴在占位区的右侧，
        // 容器也靠右对齐，开关才落得进来（左边多出来的是空的，不挡图标点击）
        inspectorSwitch().frame(width: 22, alignment: .trailing)
    }
}

/// 已下载徽章：静止显示「已下载」，指针移上去变「卸载」并转红。
/// 独立成 View 是因为要有自己的 hover 状态——写在 componentCard 里的话
/// 几张卡片会共用同一个 @State，悬停一张其余全跟着变。
private struct InstalledBadge: View {
    /// 静止时显示什么。模型那边是「已下载」，Skill 是「已安装」
    var label: String = "已下载"
    let onUninstall: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: onUninstall) {
            Text(hovering ? "卸载" : label)
                .font(.system(size: 10, weight: .medium))
                .foregroundColor(hovering ? .red.opacity(0.9) : .green.opacity(0.8))
                .padding(.horizontal, 8)
                .frame(width: 52, height: 24)   // 定宽，免得换词时按钮宽度跳
                .background((hovering ? Color.red : Color.green).opacity(hovering ? 0.15 : 0.1))
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(hovering ? "点击卸载" : "")
    }
}

/// 设置里的「说明」徽标。只认点击 —— 系统 tooltip 有约 1s 延迟、位置也不受控，
/// 划过去还会误触，不如统一走点击弹 popover。
private struct InfoBadge: View {
    let text: String
    @State private var showPopover = false

    var body: some View {
        Button { showPopover.toggle() } label: {
            Image(nsImage: SidebarSVGIcon.load("info", size: 12))
                .renderingMode(.template)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 12, height: 12)
                .foregroundColor(Color.labelSecondary.opacity(showPopover ? 1.0 : 0.7))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .popover(isPresented: $showPopover, arrowEdge: .bottom) {
            Text(text)
                .font(.system(size: 11))
                .foregroundColor(Color.labelPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 260, alignment: .leading)
                .padding(12)
        }
    }
}
