import Foundation
import UniformTypeIdentifiers

/// 处理拖拽进来的文件 URL，只接受文件夹。
/// NSItemProvider 自身不是 Sendable，但只在主线程使用，因此用盒子安全地跨任务传递。
struct ItemProviderBox: @unchecked Sendable {
    let provider: NSItemProvider
}

enum DropResolver {
    static func folderURL(from box: ItemProviderBox) async -> URL? {
        await folderURL(from: box.provider)
    }

    static func folderURL(from provider: NSItemProvider) async -> URL? {
        guard provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) else { return nil }
        let url: URL? = await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                continuation.resume(returning: Self.url(from: item))
            }
        }
        guard let url else { return nil }
        return folderURL(from: url)
    }

    static func url(from item: NSSecureCoding?) -> URL? {
        if let url = item as? URL { return url }
        if let nsurl = item as? NSURL { return nsurl as URL }
        if let data = item as? Data { return URL(dataRepresentation: data, relativeTo: nil) }
        if let string = item as? String { return URL(string: string) }
        return nil
    }

    /// 目录本身返回目录；单个文件返回其所在目录。
    static func folderURL(from url: URL) -> URL? {
        let candidate = url.standardizedFileURL
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: candidate.path, isDirectory: &isDirectory) else {
            return nil
        }
        if isDirectory.boolValue { return candidate }
        let parent = candidate.deletingLastPathComponent()
        var parentIsDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: parent.path, isDirectory: &parentIsDirectory),
           parentIsDirectory.boolValue {
            return parent
        }
        return nil
    }
}
