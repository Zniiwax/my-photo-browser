import SwiftUI
import PhotoBrowserCore

/// 顶部信息区：文件夹名 + 数量 + “•••”菜单。
struct HeaderBar: View {
    @ObservedObject var state: AppState
    @State private var isHoveringTitle = false
    @FocusState private var searchFocused: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            titleBlock

            if state.hasSelection {
                selectionBar
            }

            Spacer(minLength: 8)

            if !state.roots.isEmpty {
                ratingFilterMenu
            }

            searchField

            if let progress = state.analysisProgress {
                analysisIndicator(progress)
            } else if state.isScanning {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 16, height: 16)
            }

            // 工作区栏的开关。窄窗口下把左栏收起来，网格能多出两列。
            Button {
                withAnimation(.easeInOut(duration: 0.16)) { state.showSidebar.toggle() }
            } label: {
                Image(systemName: "sidebar.leading")
                    .font(DS.Text.iconLarge)
                    .foregroundStyle(state.showSidebar ? Color.primary : Color.secondary)
            }
            .buttonStyle(.plain)
            .help(state.showSidebar ? "收起工作区栏（⌘⌥S）" : "显示工作区栏（⌘⌥S）")

            // 右栏检视器的开关。
            Button {
                withAnimation(.easeInOut(duration: 0.16)) { state.showInspector.toggle() }
            } label: {
                Image(systemName: "sidebar.right")
                    .font(DS.Text.iconLarge)
                    .foregroundStyle(state.showInspector ? Color.primary : Color.secondary)
            }
            .buttonStyle(.plain)
            .help(state.showInspector ? "收起信息栏（⌘⌥I）" : "显示信息栏（⌘⌥I）")

            if !state.roots.isEmpty {
                aiEditButton
            }

            if !state.roots.isEmpty {
                layoutMenu
            }

            // 「整理」常驻在顶栏。
            //
            // 之前这个功能只挂在菜单栏的「文件」菜单里 —— 那是摄影软件的老习惯，
            // 但这个 App 的大部分人根本不会去翻菜单栏，所以入口等于没有。
            // 「把一堆文件放一起 → 点一下分好类」是**主界面上的动作**，就该有个按钮。
            organizeButton

            if !state.roots.isEmpty {
                menu
            }
        }
        .padding(.horizontal, 20)
        .frame(height: 58)
        .background(.bar)
    }

    /// 有选中项时出现：数量 + 分享 + 删除 + 取消。
    private var selectionBar: some View {
        HStack(spacing: 10) {
            Text("已选 \(state.selectionCount) 项")
                .font(DS.Text.primaryEmphasis)
                .monospacedDigit()

            // 挑完片往手机上发：AirDrop 走系统分享面板，iPhone / iPad / Mac 都能收。
            AirDropButton(
                urls: state.orderedSelection.map(\.url),
                title: "AirDrop")

            Button("移到废纸篓") { state.deleteSelection() }
                .buttonStyle(.borderless)
                .font(DS.Text.primary)
                .help("移到废纸篓（⌘⌫）")

            Button("取消") { state.clearSelection() }
                .buttonStyle(.borderless)
                .font(DS.Text.primary)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(DS.Surface.card, in: Capsule())
        .overlay(Capsule().strokeBorder(DS.Surface.hairline))
        .transition(.opacity.combined(with: .scale(scale: 0.96)))
    }

    /// 星级筛选。
    ///
    /// 之前这个功能在「•••」菜单里，功能是有的、但入口太深 ——
    /// 「按星级挑片」是每天都要做的动作，应该一眼能点到。
    /// 筛选生效时图标填实、旁边显示门槛数（`★4`）。
    private var ratingFilterMenu: some View {
        Menu {
            Button("不限星级") { state.filter.minimumRating = 0 }
            Divider()
            ForEach(1...5, id: \.self) { value in
                Button("≥ \(value) 星") { state.filter.minimumRating = value }
            }
        } label: {
            HStack(spacing: 3) {
                Image(systemName: state.filter.minimumRating > 0 ? "star.fill" : "star")
                    .font(DS.Text.icon)
                if state.filter.minimumRating > 0 {
                    Text("\(state.filter.minimumRating)")
                        .font(DS.Text.secondaryNumber)
                        .monospacedDigit()
                }
            }
            .foregroundStyle(state.filter.minimumRating > 0 ? Color.accentColor : Color.secondary)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help(state.filter.minimumRating > 0
              ? "当前只看评分不低于 \(state.filter.minimumRating) 星的照片（点一下改）"
              : "按评分筛选：只看打了几星以上的照片")
    }

    /// 搜索框：中文词走标签映射（日落 / 花 / 月亮），英文直接写标签名，也会匹配文件名。
    private var searchField: some View {
        HStack(spacing: 5) {
            Image(systemName: "magnifyingglass")
                .font(DS.Text.caption)
                .foregroundStyle(.secondary)

            TextField("搜内容：日落 / 花 / 月亮…", text: $state.searchText)
                .textFieldStyle(.plain)
                .font(DS.Text.primary)
                .frame(width: 170)
                .focused($searchFocused)
                // 输入框里按 ⎋：先清空，再退出输入状态（不关窗口、不影响网格）。
                .onExitCommand {
                    if state.isSearching {
                        state.searchText = ""
                    } else {
                        searchFocused = false
                    }
                }

            if state.isSearching {
                if !state.searchLabels.isEmpty {
                    Text(state.searchLabels.prefix(2).joined(separator: "/"))
                        .font(DS.Text.caption)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
                Button {
                    state.searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(DS.Text.caption)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("清除搜索")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(DS.Surface.card, in: RoundedRectangle(cornerRadius: DS.Radius.small))
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.small)
                .strokeBorder(DS.Surface.hairline))
        .onChange(of: state.searchFocusRequest) { _, _ in searchFocused = true }
        .onAppear {
            // 搜索框是顶栏里第一个可聚焦控件，启动时会被系统自动选中 ——
            // 那之后方向键、0–5、P/X 全都进了搜索框，网格看起来像「键盘失灵」。
            // 启动时主动把焦点交还给窗口，用户点进搜索框时才归它。
            DispatchQueue.main.async {
                if NSApp.keyWindow?.firstResponder is NSTextView {
                    NSApp.keyWindow?.makeFirstResponder(nil)
                }
            }
        }
    }

    /// 分析进度：n / 总数 + 一个可点的「停止」。
    private func analysisIndicator(_ progress: (done: Int, total: Int)) -> some View {
        HStack(spacing: 6) {
            ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1)))
                .progressViewStyle(.linear)
                .frame(width: 70)
            Text("\(progress.done)/\(progress.total)")
                .font(DS.Text.captionNumber)
                .foregroundStyle(.secondary)
            Button("停止") { state.cancelAnalysis() }
                .buttonStyle(.link)
                .font(DS.Text.caption)
        }
        .help("正在用本机 Vision 分析照片内容（离线，不联网）")
    }

    /// 常驻的排版入口。没选中照片时置灰 —— 用提示说明怎么开始选。
    private var layoutMenu: some View {
        Button {
            state.isLayoutPickerPresented = true
        } label: {
            Label("排版", systemImage: "square.grid.2x2")
                .font(DS.Text.primary)
        }
        .buttonStyle(.plain)
        .disabled(!state.hasSelection)
        .help(state.hasSelection
              ? "把选中的 \(state.selectionCount) 张排成一张版式图"
              : "先选中照片：单击缩略图就是选中，⌘ 点击加选，⇧ 点击连选")
        .popover(isPresented: $state.isLayoutPickerPresented, arrowEdge: .bottom) {
            LayoutPickerList(availableCount: state.selectionCount) { kind in
                state.isLayoutPickerPresented = false
                state.openLayoutStudio(kind: kind)
            }
        }
    }

    /// AI 编辑。和「排版」并排：都是「选中之后能做什么」，只是出的东西不一样。
    ///
    /// 这里直接进工作台，不像排版那样先弹一层挑排版 —— 玩法列表本来就是工作台右栏的
    /// 主要内容，再在前面加一层选择器属于多一道门。
    private var aiEditButton: some View {
        Button {
            state.openAIStudio()
        } label: {
            Label("AI 编辑", systemImage: "wand.and.stars")
                .font(DS.Text.primary)
        }
        .buttonStyle(.plain)
        .disabled(!state.hasSelection)
        .help(state.hasSelection
              ? "用 AI 改选中的 \(state.selectionCount) 张，逐张处理"
              : "先选中照片：单击缩略图就是选中，⌘ 点击加选，⇧ 点击连选")
    }

    /// 「整理」按钮：按日期 / 类型把一堆散着的文件分类好。
    private var organizeButton: some View {
        Button {
            state.openOrganizer()
        } label: {
            Label("整理", systemImage: "folder.badge.gearshape")
                .font(DS.Text.primary)
        }
        .buttonStyle(.plain)
        .help("把一堆 RAW / HIF / 照片 / 视频按「照片·视频 → 日期 → 类型」分类好（⌘⇧O）")
    }

    /// 标题区：App 名或当前文件夹名 + 数量副标题。
    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                Text(title)
                    .font(DS.Text.title)
                    .lineLimit(1)
                    .truncationMode(.middle)

                if state.folderURL != nil {
                    // 文件夹切换入口：下拉箭头（原生菜单，避免影响标题样式）
                    folderSwitcher
                }
            }
            if let subtitle {
                Text(subtitle)
                    .font(DS.Text.primary)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    private var folderSwitcher: some View {
        Menu {
            folderMenuItems
        } label: {
            Image(systemName: "chevron.down")
                .font(DS.Text.captionEmphasis)
                .foregroundStyle(isHoveringTitle ? Color.primary : Color.secondary)
                .frame(width: 20, height: 20)
                .background(
                    RoundedRectangle(cornerRadius: DS.Radius.small, style: .continuous)
                        .fill(Color.primary.opacity(isHoveringTitle ? 0.10 : 0))
                )
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .onHover { isHoveringTitle = $0 }
        .accessibilityLabel("切换文件夹")
        .help("切换文件夹（⌘O）")
    }

    /// 文件夹级操作：切换 / 定位 / 关闭。
    @ViewBuilder
    private var folderMenuItems: some View {
        Button("打开文件夹…") { state.chooseFolder() }
        Button("在访达中显示") { state.revealInFinder() }
        Divider()
        Button("关闭文件夹") { state.closeFolder() }
    }

    private var title: String {
        guard !state.roots.isEmpty else { return "Photo Browser" }
        // 选到某个文件夹就报它的名字（子目录也一样），否则就是整个工作区。
        if let selectedPath = state.selectedPath {
            return URL(fileURLWithPath: selectedPath).lastPathComponent
        }
        return state.roots.count == 1
            ? (state.roots.first?.name ?? "Photo Browser")
            : "全部素材"
    }

    private var subtitle: String? {
        guard !state.roots.isEmpty else {
            return "把一个照片文件夹拖进来，或按 ⌘O 选择文件夹"
        }
        // 报的是「这个范围里真实有多少」，不是「网格里放了多少」：
        // 「显示视频」关掉时视频不进网格，但它确实在文件夹里，数量得如实说。
        let scope = state.scopeCounts
        let workspace = state.counts
        var parts: [String] = []
        if state.isScanning {
            parts.append("正在读取 · 已发现 \(scope.stillCount) 张照片")
            if scope.video > 0 { parts.append("\(scope.video) 个视频") }
        } else {
            parts.append("\(scope.stillCount) 张照片")
            parts.append(scope.video > 0 && !state.showVideos
                         ? "\(scope.video) 个视频（已隐藏）"
                         : "\(scope.video) 个视频")
            // 筛到某个文件夹时，顺带交代工作区一共多少。
            if state.selectedPath != nil, scope.total != workspace.total {
                parts.append("工作区共 \(workspace.total) 个")
            }
            if state.issueCount > 0 {
                parts.append("\(state.issueCount) 个文件无法读取")
            }
            if state.isSearching {
                parts.append("搜到 \(state.displayItems.count) 张")
            }
            // 主题 / 找相似 / 评分旗标：合并成一句，而且报**筛完之后**的真实张数。
            // 分开写会出现「主题 230 张 · 最像的 40 张」但网格里 0 张这种自相矛盾的读数。
            if let summary = state.filterSummaryText {
                parts.append(summary)
            }
        }
        return parts.joined(separator: " · ")
    }

    private var menu: some View {
        Menu {
            Button("重新扫描") { state.rescan() }
                .disabled(state.isScanning)

            Button("整理文件夹…") { state.openOrganizer() }
                .help("按「照片·视频 → 日期 → 类型」把一堆散着的文件分类好")

            Button("清理孤儿 RAW…") { state.confirmDeleteOrphanRaws() }
                .disabled(state.orphanRawCount == 0)
                .help("RAW 还在、但同组的压缩 RAW 已经删掉的那些文件")

            Divider()

            Button(state.isAnalyzing ? "停止分析" : "分析照片内容（AI 分类）") {
                state.isAnalyzing ? state.cancelAnalysis() : state.analyzeLibrary()
            }
            .disabled(state.allItems.isEmpty)
            .help("""
            用本机 Vision 认一遍照片内容，之后就能按「日落 / 花 / 月亮」搜（离线，不联网）。
            加了新文件夹会自动跑；已经分析过的不重算。
            """)

            if state.isFindingSimilar {
                Button("退出「找相似」") { state.clearSimilar() }
                    .help("网格回到当前文件夹的全部照片")
            }

            Button("找连拍重复…") { state.findBurstDuplicates() }
                .disabled(state.allItems.count < 2)
                .help("""
                按「拍摄时间相邻 + 画面几乎一样」分组，把每组里非首选的标成「淘汰」。
                只打旗标，不删文件 —— 复核完可以自己清掉或移进废纸篓。
                """)

            Button("清除所有「淘汰」标记") { state.clearAllRejectFlags() }
                .help("把全库的「淘汰」标记一次清掉（星级和标签不动）")

            Divider()

            Button("AirDrop 分享\(state.shareSourceDescription)") { state.airDropShare() }
                .disabled(state.shareableItems.isEmpty)
                .help("用 AirDrop 把筛选出来的（或者选中的）文件发到附近的设备")

            Divider()

            Picker("排序", selection: $state.sortMode) {
                ForEach(AppState.SortMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.inline)

            Picker("顺序", selection: $state.sortOrder) {
                ForEach(MediaSortOrder.allCases) { order in
                    Text(order.title).tag(order)
                }
            }
            .pickerStyle(.inline)

            Toggle("显示视频", isOn: $state.showVideos)

            Toggle("RAW / JPEG 成对删除", isOn: $state.deletePairedRawJPEG)
                .help("删除照片时，连同同名的 RAW / JPEG 一起移到废纸篓")

            Divider()

            Picker("最低星级", selection: Binding(
                get: { state.filter.minimumRating },
                set: { state.filter.minimumRating = $0 })) {
                Text("不限").tag(0)
                ForEach(1...5, id: \.self) { value in
                    Text("≥ \(value) 星").tag(value)
                }
            }
            .pickerStyle(.inline)

            Toggle("只看保留", isOn: Binding(
                get: { state.filter.flag == .pick },
                set: { state.filter.flag = $0 ? .pick : nil }))

            Toggle("只看淘汰", isOn: Binding(
                get: { state.filter.flag == .reject },
                set: { state.filter.flag = $0 ? .reject : nil }))

            Toggle("隐藏淘汰", isOn: Binding(
                get: { !state.filter.includeRejected },
                set: { state.filter.includeRejected = !$0 }))

            if state.filter.isActive {
                Button("清除筛选") { state.filter = .none }
            }

            Divider()

            Picker("显示密度", selection: $state.density) {
                ForEach(MasonryDensity.allCases) { density in
                    Text(density.title).tag(density)
                }
            }
            .pickerStyle(.inline)

            Divider()

            Picker("外观", selection: $state.appearance) {
                ForEach(AppearanceMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.inline)
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(DS.Text.iconLarge)
                .foregroundStyle(.secondary)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("更多操作")
    }
}
