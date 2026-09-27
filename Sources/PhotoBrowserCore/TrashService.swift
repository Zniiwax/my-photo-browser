import Foundation

/// 一次“移到废纸篓”的结果。
public struct TrashResult: Sendable {
    /// 原始位置。
    public let originalURL: URL
    /// 在废纸篓里的最终位置；撤销就靠它挪回原处。
    /// 文件本来就不存在时也是 nil（视为已删除，但没有可恢复的内容）。
    public let trashedURL: URL?
    /// 失败原因；成功时为 nil。
    public let error: String?

    /// 与 `MediaItem.id` 一致（文件路径）。
    public var id: String { originalURL.path }

    public var succeeded: Bool { error == nil }

    /// 是否可以撤销（拿得到废纸篓里的位置）。
    public var canRestore: Bool { succeeded && trashedURL != nil }

    public init(originalURL: URL, trashedURL: URL?, error: String?) {
        self.originalURL = originalURL
        self.trashedURL = trashedURL
        self.error = error
    }
}

/// 把文件移到废纸篓。
///
/// 只做“移到废纸篓”，永远不做不可恢复的删除：用户可以在 Finder 里自己找回来。
/// 实际动作通过 `operation` 注入，测试时可以指向临时目录，避免污染真实的废纸篓。
public struct TrashService: Sendable {

    /// 返回文件在废纸篓里的最终位置（系统可能因为重名而改名）。
    public typealias Operation = @Sendable (URL) throws -> URL?

    /// 系统实现：走 `FileManager.trashItem`，与 Finder 拖到废纸篓等价。
    public static let systemOperation: Operation = { url in
        var resulting: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &resulting)
        return resulting as URL?
    }

    public static let `default` = TrashService(operation: systemOperation)

    private let operation: Operation

    public init(operation: @escaping Operation) {
        self.operation = operation
    }

    /// 逐个移入废纸篓。单个文件失败不影响其他文件。
    public func moveToTrash(urls: [URL]) -> [TrashResult] {
        urls.map { url in
            do {
                let trashed = try operation(url)
                return TrashResult(originalURL: url, trashedURL: trashed, error: nil)
            } catch {
                // 文件已经不在了：当成删除成功处理，避免列表里留下“幽灵条目”。
                if Self.isMissingFileError(error) {
                    return TrashResult(originalURL: url, trashedURL: nil, error: nil)
                }
                return TrashResult(
                    originalURL: url,
                    trashedURL: nil,
                    error: (error as NSError).localizedDescription)
            }
        }
    }

    static func isMissingFileError(_ error: Error) -> Bool {
        let nsError = error as NSError
        guard nsError.domain == NSCocoaErrorDomain else { return false }
        return nsError.code == NSFileNoSuchFileError
            || nsError.code == NSFileReadNoSuchFileError
    }
}
