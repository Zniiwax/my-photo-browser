import Foundation

/// 浏览位置与偏好持久化。
///
/// 只记录：最近打开的文件夹、最后查看的照片、瀑布流滚动位置、显示/排序偏好。
/// 不建立自建缩略图缓存，也绝不写入用户的照片目录。
public final class AppPersistence {
    public static let shared = AppPersistence()

    private enum Key {
        static let recentFolderPath = "recentFolderPath"
        static let recentFolderName = "recentFolderName"
        static let recentFolderBookmark = "recentFolderBookmark"
        static let lastViewedItemPath = "lastViewedItemPath"
        static let lastScrollOffset = "lastScrollOffset"
        static let lastScrollItemPath = "lastScrollItemPath"
        static let scrollFolderPath = "scrollFolderPath"
        static let showVideos = "showVideos"
        static let sortMode = "sortMode"
        static let sortOrder = "sortOrder"
        static let showViewerThumbnails = "showViewerThumbnails"
        static let showViewerInfo = "showViewerInfo"
        static let galleryDensity = "galleryDensity"
        static let deletePairedRawJPEG = "deletePairedRawJPEG"
        static let appearance = "appearance"
        static let workspaceRootPaths = "workspaceRootPaths"
        static let selectedRootPath = "selectedRootPath"
        static let showWorkspaceSidebar = "showWorkspaceSidebar"
        static let workspaceExpandedPaths = "workspaceExpandedPaths"
        static let showInspector = "showInspector"
        static let catalogMinimumRating = "catalogMinimumRating"
        static let catalogFlag = "catalogFlag"
        static let catalogIncludeRejected = "catalogIncludeRejected"
        static let aiExpandedPresetGroups = "aiExpandedPresetGroups"
        static let themesExpanded = "themesExpanded"
    }

    public static let windowFrameAutosaveName = "PhotoBrowserMainWindowFrame"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    // MARK: - 最近文件夹

    public var recentFolderPath: String? {
        get { defaults.string(forKey: Key.recentFolderPath) }
        set { defaults.set(newValue, forKey: Key.recentFolderPath) }
    }

    public var recentFolderName: String? {
        get { defaults.string(forKey: Key.recentFolderName) }
        set { defaults.set(newValue, forKey: Key.recentFolderName) }
    }

    public var recentFolderBookmark: Data? {
        get { defaults.data(forKey: Key.recentFolderBookmark) }
        set { defaults.set(newValue, forKey: Key.recentFolderBookmark) }
    }

    /// 记录最近打开的文件夹（同时保存书签与路径，书签失效时用路径兜底）。
    public func store(folder: URL) {
        recentFolderPath = folder.path
        recentFolderName = folder.lastPathComponent

        var bookmark = try? folder.bookmarkData(
            options: [.withSecurityScope],
            includingResourceValuesForKeys: nil,
            relativeTo: nil)
        if bookmark == nil {
            bookmark = try? folder.bookmarkData(
                options: [.minimalBookmark],
                includingResourceValuesForKeys: nil,
                relativeTo: nil)
        }
        recentFolderBookmark = bookmark
    }

    /// 解析最近文件夹；书签不可用时回退到路径，仍然不存在则返回 nil。
    public func resolvedRecentFolder() -> URL? {
        if let data = recentFolderBookmark {
            var stale = false
            if let url = try? URL(
                resolvingBookmarkData: data,
                options: [.withSecurityScope],
                relativeTo: nil,
                bookmarkDataIsStale: &stale) {
                if isUsableFolder(url) { return url }
            }
            if let url = try? URL(
                resolvingBookmarkData: data,
                options: [],
                relativeTo: nil,
                bookmarkDataIsStale: &stale) {
                if isUsableFolder(url) { return url }
            }
        }

        if let path = recentFolderPath {
            let url = URL(fileURLWithPath: path, isDirectory: true)
            if isUsableFolder(url) { return url }
        }
        return nil
    }

    public func clearRecentFolder() {
        recentFolderPath = nil
        recentFolderName = nil
        recentFolderBookmark = nil
        lastViewedItemPath = nil
        lastScrollItemPath = nil
        scrollFolderPath = nil
        lastScrollOffset = 0
    }

    public func isUsableFolder(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
              isDirectory.boolValue else { return false }
        return FileManager.default.isReadableFile(atPath: url.path)
    }

    // MARK: - 浏览位置

    public var lastViewedItemPath: String? {
        get { defaults.string(forKey: Key.lastViewedItemPath) }
        set { defaults.set(newValue, forKey: Key.lastViewedItemPath) }
    }

    public var lastScrollOffset: Double {
        get { defaults.double(forKey: Key.lastScrollOffset) }
        set { defaults.set(newValue, forKey: Key.lastScrollOffset) }
    }

    /// 上次位于瀑布流顶部的照片（路径）。
    public var lastScrollItemPath: String? {
        get { defaults.string(forKey: Key.lastScrollItemPath) }
        set { defaults.set(newValue, forKey: Key.lastScrollItemPath) }
    }

    /// 上面两个位置记录所属的文件夹，避免换文件夹后错误恢复。
    public var scrollFolderPath: String? {
        get { defaults.string(forKey: Key.scrollFolderPath) }
        set { defaults.set(newValue, forKey: Key.scrollFolderPath) }
    }

    // MARK: - 偏好

    public var showVideos: Bool {
        get {
            if defaults.object(forKey: Key.showVideos) == nil { return true }
            return defaults.bool(forKey: Key.showVideos)
        }
        set { defaults.set(newValue, forKey: Key.showVideos) }
    }

    public var sortMode: String {
        get { defaults.string(forKey: Key.sortMode) ?? "fileName" }
        set { defaults.set(newValue, forKey: Key.sortMode) }
    }

    /// 排序顺序（ascending / descending）。
    public var sortOrder: String {
        get { defaults.string(forKey: Key.sortOrder) ?? "ascending" }
        set { defaults.set(newValue, forKey: Key.sortOrder) }
    }

    /// 查看器里是否显示左侧缩略图列表。
    public var showViewerThumbnails: Bool {
        get {
            if defaults.object(forKey: Key.showViewerThumbnails) == nil { return true }
            return defaults.bool(forKey: Key.showViewerThumbnails)
        }
        set { defaults.set(newValue, forKey: Key.showViewerThumbnails) }
    }

    /// 查看器里是否显示右侧信息栏。
    public var showViewerInfo: Bool {
        get {
            if defaults.object(forKey: Key.showViewerInfo) == nil { return true }
            return defaults.bool(forKey: Key.showViewerInfo)
        }
        set { defaults.set(newValue, forKey: Key.showViewerInfo) }
    }

    /// 瀑布流显示密度（compact / standard / large）。
    public var galleryDensity: String {
        get { defaults.string(forKey: Key.galleryDensity) ?? MasonryDensity.standard.rawValue }
        set { defaults.set(newValue, forKey: Key.galleryDensity) }
    }

    /// 删除照片时，是否连同同名的 RAW / JPEG 兄弟文件一起删。默认开启。
    public var deletePairedRawJPEG: Bool {
        get {
            if defaults.object(forKey: Key.deletePairedRawJPEG) == nil { return true }
            return defaults.bool(forKey: Key.deletePairedRawJPEG)
        }
        set { defaults.set(newValue, forKey: Key.deletePairedRawJPEG) }
    }

    /// 全局外观（`system` / `light` / `dark`）。默认跟随系统。
    public var appearanceMode: String {
        get { defaults.string(forKey: Key.appearance) ?? "system" }
        set { defaults.set(newValue, forKey: Key.appearance) }
    }

    /// 工作区里的根文件夹（路径）。工作区是一组文件夹，不是「当前打开的那一个」。
    public var workspaceRootPaths: [String] {
        get { defaults.stringArray(forKey: Key.workspaceRootPaths) ?? [] }
        set { defaults.set(newValue, forKey: Key.workspaceRootPaths) }
    }

    /// 侧栏里上次选中的那个根；nil / 空串 = 全部素材。
    public var selectedRootPath: String? {
        get {
            guard let value = defaults.string(forKey: Key.selectedRootPath),
                  !value.isEmpty else { return nil }
            return value
        }
        set { defaults.set(newValue, forKey: Key.selectedRootPath) }
    }

    /// 左侧工作区栏是否显示。默认显示。
    public var showWorkspaceSidebar: Bool {
        get {
            if defaults.object(forKey: Key.showWorkspaceSidebar) == nil { return true }
            return defaults.bool(forKey: Key.showWorkspaceSidebar)
        }
        set { defaults.set(newValue, forKey: Key.showWorkspaceSidebar) }
    }

    /// 侧栏里展开了哪些文件夹。
    ///
    /// 返回 nil 表示**没存过**（第一次用），调用方自己决定默认展开到什么程度；
    /// 空数组则表示用户把能收的都收起来了，要照做。
    public var workspaceExpandedPaths: [String]? {
        get { defaults.stringArray(forKey: Key.workspaceExpandedPaths) }
        set { defaults.set(newValue, forKey: Key.workspaceExpandedPaths) }
    }

    /// 右侧检视器是否显示。默认显示。
    public var showInspector: Bool {
        get {
            if defaults.object(forKey: Key.showInspector) == nil { return true }
            return defaults.bool(forKey: Key.showInspector)
        }
        set { defaults.set(newValue, forKey: Key.showInspector) }
    }

    // MARK: - 筛选（评分 / 旗标）

    /// 最低星级（0 = 不筛）。
    public var catalogMinimumRating: Int {
        get { defaults.integer(forKey: Key.catalogMinimumRating) }
        set { defaults.set(newValue, forKey: Key.catalogMinimumRating) }
    }

    /// 只看某个旗标（空串 = 不筛）。
    public var catalogFlag: String {
        get { defaults.string(forKey: Key.catalogFlag) ?? "" }
        set { defaults.set(newValue, forKey: Key.catalogFlag) }
    }

    /// 是否把「淘汰」的也算进网格。默认算（没筛的时候不该凭空少一截）。
    public var catalogIncludeRejected: Bool {
        get {
            if defaults.object(forKey: Key.catalogIncludeRejected) == nil { return true }
            return defaults.bool(forKey: Key.catalogIncludeRejected)
        }
        set { defaults.set(newValue, forKey: Key.catalogIncludeRejected) }
    }

    // MARK: - AI 编辑

    /// AI 编辑里展开了哪几组玩法。
    ///
    /// 存分组的名字而不是下标：以后往中间插一组，存下来的选择不会串位。
    /// `nil` 表示用户还没动过 —— 这时候由界面决定默认展开哪一组。
    public var aiExpandedPresetGroups: [String]? {
        get { defaults.stringArray(forKey: Key.aiExpandedPresetGroups) }
        set { defaults.set(newValue, forKey: Key.aiExpandedPresetGroups) }
    }

    // MARK: - 侧栏主题区

    /// 侧栏「主题」那一栏是不是展开的。
    ///
    /// `nil` = 用户还没动过，这时由界面按**有没有数据**决定（有内容就展开）。
    public var themesExpanded: Bool? {
        get {
            guard defaults.object(forKey: Key.themesExpanded) != nil else { return nil }
            return defaults.bool(forKey: Key.themesExpanded)
        }
        set { defaults.set(newValue, forKey: Key.themesExpanded) }
    }
}
