import Foundation

/// 一个 provider 现在能不能用。
public struct AIProviderAvailability: Hashable, Sendable {
    public let isAvailable: Bool
    /// 不能用的原因。会直接显示给用户，所以写成一句人话。
    public let reason: String?

    public init(isAvailable: Bool, reason: String? = nil) {
        self.isAvailable = isAvailable
        self.reason = reason
    }

    public static let available = AIProviderAvailability(isAvailable: true)

    public static func unavailable(_ reason: String) -> AIProviderAvailability {
        AIProviderAvailability(isAvailable: false, reason: reason)
    }
}

/// 出图层：把「照片 + 提示词」变成一张新图。
///
/// 这是**必需**角色 —— 没有它就没有成品。
///
/// 之所以单独抽一层，是因为 DeepSeek 干不了这件事：它有视觉输入，但没有图像生成、也没有图像编辑。
/// 出图得接 GPT-Image、即梦一类；换谁进来都只实现这个协议，业务代码不动。
public protocol ImageEditingProvider: Sendable {
    /// 界面上显示的名字。
    var displayName: String { get }
    var availability: AIProviderAvailability { get }
    /// 出图，返回编码好的图片数据（PNG / JPEG 由实现决定）。
    ///
    /// `images` 是**完整路径**而不是图像对象：上传前要不要缩放、转格式、读不出来怎么办，
    /// 都是 provider 自己的事，不该让调用方先替它决定。
    func edit(images: [URL], prompt: String) async throws -> Data
}

/// 意图层：把用户的大白话变成精准的编辑提示词。
///
/// 这是**可选**角色，而且随时能被绕开 —— 关掉它，输入框里的文字就原样送给出图层。
/// 这一点是刻意的：别人只配自己那套出图模型时，不该因为我们用了 DS 就被绑上第二份配置。
public protocol PromptRefiningProvider: Sendable {
    var displayName: String { get }
    var availability: AIProviderAvailability { get }
    func refine(images: [URL], instruction: String) async throws -> String
}

/// 还没接模型时的占位实现：永远不可用，永远给出同一句原因。
public struct UnconfiguredImageProvider: ImageEditingProvider {
    public let displayName = "未接入"
    public let availability = AIProviderAvailability.unavailable("还没接入出图模型")

    public init() {}

    public func edit(images: [URL], prompt: String) async throws -> Data {
        throw AIEditError.providerUnavailable(availability.reason ?? "还没接入出图模型")
    }
}

public struct UnconfiguredPromptRefiningProvider: PromptRefiningProvider {
    public let displayName = "未接入"
    public let availability = AIProviderAvailability.unavailable("还没接入意图层模型")

    public init() {}

    public func refine(images: [URL], instruction: String) async throws -> String {
        throw AIEditError.providerUnavailable(availability.reason ?? "还没接入意图层模型")
    }
}

/// 当前这一套 provider。
///
/// 两个角色分开配、各自可以是「没接」：出图层必需，意图层可选。
/// 所以「我自己用经过 DS、别人用直连 GPT」这种组合不需要额外机制，本来就是两个独立的格子。
public struct AIProviderSet: Sendable {
    public let image: any ImageEditingProvider
    public let intent: (any PromptRefiningProvider)?

    public init(image: any ImageEditingProvider, intent: (any PromptRefiningProvider)? = nil) {
        self.image = image
        self.intent = intent
    }

    /// 现在的默认：两个都没接。等拿到权限再往这个位置塞实现。
    public static let unconfigured = AIProviderSet(image: UnconfiguredImageProvider())

    /// 现在能不能出图。
    public var canEditImages: Bool { image.availability.isAvailable }
}

public enum AIEditError: Error, LocalizedError {
    case providerUnavailable(String)
    case emptyPrompt
    case emptyPresetName

    public var errorDescription: String? {
        switch self {
        case .providerUnavailable(let reason): return reason
        case .emptyPrompt: return "提示词是空的。"
        case .emptyPresetName: return "存成玩法得先起个名字。"
        }
    }
}
