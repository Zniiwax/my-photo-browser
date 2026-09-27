// 生成一个用于手动 / 自动验证的照片文件夹。
// 用法：swift Scripts/GenerateFixtures.swift <输出目录>
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import AVFoundation
import CoreVideo

let arguments = CommandLine.arguments
let outputPath = arguments.count > 1 ? arguments[1] : NSTemporaryDirectory() + "PhotoBrowserFixtures"
let root = URL(fileURLWithPath: outputPath, isDirectory: true)

let fileManager = FileManager.default
try? fileManager.createDirectory(at: root, withIntermediateDirectories: true)

func makeImage(width: Int, height: Int, hue: CGFloat) -> CGImage? {
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    guard let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8,
        bytesPerRow: 0, space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    context.setFillColor(red: hue, green: 1 - hue, blue: 0.6, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    context.setFillColor(red: 1, green: 1, blue: 1, alpha: 0.35)
    context.fillEllipse(in: CGRect(x: 0, y: 0, width: CGFloat(width) * 0.4, height: CGFloat(height) * 0.4))
    return context.makeImage()
}

@discardableResult
func writeFile(_ image: CGImage, to url: URL, type: UTType) -> Bool {
    guard let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else {
        return false
    }
    CGImageDestinationAddImage(destination, image, nil)
    return CGImageDestinationFinalize(destination)
}

func makeVideo(at url: URL, width: Int, height: Int, seconds: Double, fps: Int32) -> Bool {
    try? fileManager.removeItem(at: url)
    guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mov) else { return false }
    let settings: [String: Any] = [
        AVVideoCodecKey: AVVideoCodecType.h264,
        AVVideoWidthKey: width,
        AVVideoHeightKey: height
    ]
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
    input.expectsMediaDataInRealTime = false
    let attributes: [String: Any] = [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: width,
        kCVPixelBufferHeightKey as String: height
    ]
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(
        assetWriterInput: input, sourcePixelBufferAttributes: attributes)
    guard writer.canAdd(input) else { return false }
    writer.add(input)
    guard writer.startWriting() else { return false }
    writer.startSession(atSourceTime: .zero)

    let frameCount = Int(seconds * Double(fps))
    let colorSpace = CGColorSpaceCreateDeviceRGB()

    for frame in 0..<frameCount {
        guard let pool = adaptor.pixelBufferPool else { break }
        var pixelBuffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixelBuffer)
        guard let buffer = pixelBuffer else { break }
        CVPixelBufferLockBaseAddress(buffer, [])
        if let context = CGContext(
            data: CVPixelBufferGetBaseAddress(buffer),
            width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) {
            let progress = CGFloat(frame) / CGFloat(max(1, frameCount - 1))
            context.setFillColor(red: 0.1 + progress * 0.6, green: 0.35, blue: 0.8 - progress * 0.4, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.setFillColor(red: 1, green: 1, blue: 1, alpha: 0.9)
            context.fill(CGRect(x: progress * CGFloat(width - 120), y: CGFloat(height) / 2 - 40, width: 120, height: 80))
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        while !input.isReadyForMoreMediaData { usleep(2000) }
        adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: fps))
    }

    input.markAsFinished()
    let semaphore = DispatchSemaphore(value: 0)
    writer.finishWriting { semaphore.signal() }
    semaphore.wait()
    return writer.status == .completed
}

// MARK: - 目录结构

let shootA = root.appendingPathComponent("2024-泉州行", isDirectory: true)
let shootB = root.appendingPathComponent("2024-泉州行/海边日落", isDirectory: true)
let rawFolder = root.appendingPathComponent("Raw", isDirectory: true)
let emptyFolder = root.appendingPathComponent("空文件夹", isDirectory: true)
for folder in [shootA, shootB, rawFolder, emptyFolder] {
    try? fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
}

var created = 0
let aspects: [(Int, Int)] = [
    (1600, 1067), (1067, 1600), (1800, 1200), (1200, 1200),
    (2400, 1200), (1400, 1750), (2200, 1467), (1600, 2400)
]

func photoName(_ index: Int, ext: String) -> String {
    String(format: "IMG_%04d.%@", 1000 + index, ext)
}

for index in 0..<26 {
    let (width, height) = aspects[index % aspects.count]
    guard let image = makeImage(width: width, height: height, hue: CGFloat(index % 9) / 9) else { continue }
    let folder = index % 3 == 0 ? shootB : shootA
    let ext = index % 5 == 0 ? "png" : "jpg"
    let type: UTType = ext == "png" ? .png : .jpeg
    if writeFile(image, to: folder.appendingPathComponent(photoName(index, ext: ext)), type: type) {
        created += 1
    }
}

// HEIC（系统编码器）
for index in 26..<32 {
    let (width, height) = aspects[index % aspects.count]
    guard let image = makeImage(width: width, height: height, hue: CGFloat(index % 9) / 9) else { continue }
    if writeFile(image, to: shootA.appendingPathComponent(photoName(index, ext: "heic")), type: .heic) {
        created += 1
    }
}

// RAW：系统可解码的 DNG 由实拍获得，这里放一个损坏文件用于验证“失败不阻塞”。
try? Data("this-is-not-a-real-raw-file".utf8)
    .write(to: rawFolder.appendingPathComponent("IMG_9001.arw"))

// 视频
let videoOK = makeVideo(
    at: root.appendingPathComponent("VID_0001.mov"),
    width: 1280, height: 720, seconds: 3, fps: 30)
try? Data("broken-video".utf8)
    .write(to: root.appendingPathComponent("VID_0002.mov"))

// 不支持的类型与隐藏文件
try? Data("readme".utf8).write(to: root.appendingPathComponent("说明.txt"))
try? Data("hidden".utf8).write(to: root.appendingPathComponent(".hidden.jpg"))

print("""
已生成测试文件夹：\(root.path)
  照片：\(created) 张（JPG / PNG / HEIC）
  视频：\(videoOK ? "1 个（0001.mov）" : "0 个（生成失败）") + 1 个损坏视频
  RAW：1 个损坏文件（用于验证错误文件不阻塞图库）
  其他：说明.txt（不支持）、.hidden.jpg（隐藏）、空文件夹
""")
