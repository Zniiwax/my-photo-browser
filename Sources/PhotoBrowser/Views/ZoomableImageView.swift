import SwiftUI
import PhotoBrowserCore

/// 沉浸式图片：适应窗口 / 100% / 继续放大，放大后可拖动平移。
struct ZoomableImageView: View {
    let item: MediaItem
    @ObservedObject var model: ViewerModel

    @State private var dragOrigin: CGSize?
    @State private var magnifyOrigin: CGFloat?

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color.clear
                stage
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .contentShape(Rectangle())
            .gesture(dragGesture)
            .gesture(magnifyGesture)
            .onAppear { model.updateViewport(geometry.size) }
            .onChange(of: geometry.size) { _, newValue in
                model.updateViewport(newValue)
            }
        }
    }

    @ViewBuilder
    private var stage: some View {
        if let image = model.image {
            Image(decorative: image, scale: 1)
                .resizable()
                .interpolation(model.zoom > 1.02 ? .high : .medium)
                .frame(width: model.displayedSize.width, height: model.displayedSize.height)
                .offset(model.offset)
                .shadow(color: .black.opacity(0.55), radius: 26, y: 6)
        } else if model.loadFailed {
            VStack(spacing: 10) {
                Image(systemName: "photo.badge.exclamationmark")
                    .font(.system(size: 34, weight: .light))
                Text("无法打开这个文件")
                    .font(.system(size: 13))
                Text(item.fileName)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.5))
            }
            .foregroundStyle(.white.opacity(0.78))
        } else {
            ProgressView()
                .controlSize(.small)
                .tint(.white.opacity(0.7))
        }
    }

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { value in
                guard model.canPan else { return }
                let origin = dragOrigin ?? model.offset
                dragOrigin = origin
                model.setOffset(CGSize(
                    width: origin.width + value.translation.width,
                    height: origin.height + value.translation.height))
            }
            .onEnded { _ in dragOrigin = nil }
    }

    private var magnifyGesture: some Gesture {
        MagnifyGesture(minimumScaleDelta: 0.01)
            .onChanged { value in
                let origin = magnifyOrigin ?? model.zoom
                magnifyOrigin = origin
                model.setZoom(origin * value.magnification)
            }
            .onEnded { _ in magnifyOrigin = nil }
    }
}
