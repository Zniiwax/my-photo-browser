import Foundation
import CoreGraphics

/// 一次排版渲染的参数。默认值就是版式规格本身。
///
/// 字段按所属排版分组：最前面一组所有排版共用，后面几组各自只被一个排版读取。
public struct LayoutOptions: Sendable, Equatable {

    /// 画布比例。`auto` 只被内缩单图使用：画布跟照片自己的比例走，留白才四边均匀。
    public enum Ratio: String, CaseIterable, Sendable, Identifiable {
        case auto
        case r3x4 = "3:4"
        case r4x5 = "4:5"
        case r1x1 = "1:1"
        case r16x9 = "16:9"
        case r9x16 = "9:16"

        public var id: String { rawValue }

        /// 固定比例对应的像素画布；`auto` 没有固定值。
        public var pixelSize: CGSize? {
            switch self {
            case .auto: return nil
            case .r3x4: return CGSize(width: 1080, height: 1440)
            case .r4x5: return CGSize(width: 1080, height: 1350)
            case .r1x1: return CGSize(width: 1080, height: 1080)
            case .r16x9: return CGSize(width: 1920, height: 1080)
            case .r9x16: return CGSize(width: 1080, height: 1920)
            }
        }
    }

    /// 散落拼贴的背景。
    public enum Background: String, CaseIterable, Sendable, Identifiable {
        /// 压暗的底图（默认）。
        case photo
        /// 上深下浅的渐变底。
        case gradient

        public var id: String { rawValue }
    }

    /// 横竖混拼的纯色底。黑色延续原来的默认外观。
    public enum PackBackground: String, Sendable {
        case black, white

        public var color: LayoutColor {
            switch self {
            case .black: return .black
            case .white: return .white
            }
        }
    }

    /// 导出尺寸档位。画布是按社交平台封面定的规格（3:4 = 1080×1440 等），
    /// 2x 就是把画布整体放大一倍，给需要更大成品的场合用。
    public enum CanvasScale: Int, CaseIterable, Sendable, Identifiable {
        case x1 = 1
        case x2 = 2
        case x3 = 3
        case x4 = 4

        public var id: Int { rawValue }

        public var multiplier: CGFloat { CGFloat(rawValue) }
    }

    // MARK: 通用

    public var ratio: Ratio = .r3x4
    /// 直接指定画布像素尺寸，覆盖 `ratio`。
    public var canvas: CGSize?
    /// 尺寸档位。会乘到画布尺寸上（包括显式指定的 `canvas`）。
    public var canvasScale: CanvasScale = .x1
    /// 裁切焦点，0.5 = 居中。
    public var focus: CGPoint = CGPoint(x: 0.5, y: 0.5)
    /// 逐张的裁切位置：键是 `PhotoSource.index`（输入照片的下标）。
    ///
    /// 界面上「把这一张往左拖一点」就写在这里 —— `focus` 是整组共用的默认值，
    /// 单独动过的那些用它自己的。同一个下标的照片出现多次（散落拼贴的复用）时一起动，
    /// 因为用户拖的是「这张照片」，不是「这一格」。
    public var focusOverrides: [Int: CGPoint] = [:]
    /// 取色区域（0–1 相对坐标）。nil = 整张。
    public var sampleRegion: CGRect?
    public var saturate: CGFloat = 1
    public var valueScale: CGFloat = 1
    /// 用户指定的色块 / 底色 / 色带颜色，给了就跳过自动取色。
    public var fixedColor: LayoutColor?

    // MARK: 相框

    /// 用哪个相框模板（`FrameTemplate.builtIn` 里的 id）。nil = 用第一个。
    public var frameTemplateID: String?
    /// 这一张的拍摄信息。逐张不同，所以由调用方在生成每一份计划前填好。
    public var frameInfo: FrameInfo?
    /// 留白的缩放倍数（界面上那个「留白」滑杆）。
    public var frameMarginScale: CGFloat = 1
    /// 贴进相框的图片（手写贴纸、签名……）。nil = 不贴。
    public var sticker: LayoutSticker?

    // MARK: 01 色块 + 单图

    /// 上方色块占画布高度的比例。
    public var split: CGFloat = 0.45

    // MARK: 02 内缩单图

    /// 四边留白占画布宽度的比例。
    public var inset: CGFloat = 0.065

    // MARK: 03 散落拼贴

    /// 摆放随机种子，换个数换一种摆法。
    public var seed: Int = 7
    /// 小图数量；nil = 用给的全部（2–6）。
    public var tiles: Int?
    public var tileGap: CGFloat = 0.06
    public var margin: CGFloat = 0.045
    /// 逐张小图的位置微调：键是小图下标，值是相对画布的位移（画布宽高的比例）。
    ///
    /// 界面上把某张小图拖到别处就写在这里；没记录的按随机摆法来。
    public var tileOffsets: [Int: CGPoint] = [:]
    /// 逐张小图的倍率：键是小图下标，1 = 原大小。
    ///
    /// 触控板捏合缩放写在这里；缩放的是小图本身，直接影响导出的成品。
    public var tileScales: [Int: CGFloat] = [:]
    /// 逐张小图缩放的锚点：键是小图下标，值是小图内的归一化位置（0–1）。
    ///
    /// 缩放围绕这个点进行 —— 捏哪儿哪儿不动。没记录时用小图中心。
    public var tileAnchors: [Int: CGPoint] = [:]
    /// 底图压暗程度 0–1。
    public var dim: CGFloat = 0.30
    public var background: Background = .photo
    public var gradientTop: LayoutColor = .gradientTop
    public var gradientBottom: LayoutColor = .gradientBottom

    // MARK: 04 三段式

    /// 上小图条占画布高度的比例。
    public var topRatio: CGFloat = 0.22
    /// 中间色块占画布高度的比例。
    public var midRatio: CGFloat = 0.14

    // MARK: 05 胶片条

    public var frames: Int = 3
    /// 条缝占画布高度的比例。
    public var seamRatio: CGFloat = 0.022
    public var seamColor: LayoutColor = .seam

    // MARK: 07 长图拼接

    /// 段与段之间的间距，单位是「以 1080 宽为基准的像素」。
    ///
    /// 实际渲染时按长图宽度等比缩放，所以 1080 宽时这个数就是真实间距。
    public var stitchGap: CGFloat = 0

    // MARK: 08 横竖混拼

    public var packBackground: PackBackground = .black

    /// 图间距，占画布宽度的比例。
    public var packGap: CGFloat = 0.012
    /// 四周留白，占画布宽度的比例。
    public var packPadding: CGFloat = 0.02
    /// true = 按源图像素 1:1 排布（原图尺寸），不缩到社交画幅。
    /// 成品会大得多，但 6K 原图的细节能完整保留。
    public var packNativeSize: Bool = false

    public init() {}

    /// 这一张该用哪个焦点：单独调过就用它的，否则用整组默认值。
    public func focus(forSource index: Int) -> CGPoint {
        focusOverrides[index] ?? focus
    }

    /// 各排版的规格默认值 —— 也就是「用户没提就别改」的那一组。
    public static func defaults(for kind: LayoutKind) -> LayoutOptions {
        var options = LayoutOptions()
        switch kind {
        case .colorBlockSingle:
            options.ratio = .r3x4
        case .insetPhoto:
            // 默认跟照片同比例，留白才是均匀的，且几乎不裁照片。
            options.ratio = .auto
        case .scatterCollage:
            options.ratio = .r3x4
            options.tileGap = 0.06
            options.margin = 0.045
        case .threeBand:
            options.ratio = .r3x4
        case .filmstrip:
            options.ratio = .r3x4
            options.seamRatio = 0.022
        case .stitch:
            // 长图拼接的画布是「几段竖着叠起来」，高度由照片张数决定，不用比例预设。
            options.ratio = .auto
            options.stitchGap = 0
        case .frame:
            // 相框的画布是「照片 + 留白」，跟照片自己的尺寸走，不用比例预设。
            options.ratio = .auto
            options.frameTemplateID = FrameTemplate.builtIn.first?.id
        case .mixedPack:
            // 截图里的默认玩法是方形封面；16:9 横幅在界面上一键切。
            options.ratio = .r1x1
            options.packGap = 0.012
            options.packPadding = 0.02
            options.packNativeSize = false
        }
        return options
    }
}

/// 内缩单图在 `auto` 比例下用的画布长边（对应 Python 版 `LONG_EDGE`）。
public let layoutAutoCanvasLongEdge: CGFloat = 1440
