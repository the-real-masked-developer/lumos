import CoreImage
import MetalKit
import SwiftUI

/// Viseur : affiche les CIImage du flux en direct via Metal (60 i/s, sans copie CPU).
struct MetalPreviewView: UIViewRepresentable {
    let source: PreviewFrameSource

    func makeCoordinator() -> Coordinator {
        Coordinator(source: source)
    }

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: RenderContext.device)
        view.framebufferOnly = false
        view.colorPixelFormat = .bgra8Unorm
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        view.backgroundColor = .black
        view.isPaused = false
        view.enableSetNeedsDisplay = false
        view.preferredFramesPerSecond = 60
        view.autoResizeDrawable = true
        view.delegate = context.coordinator
        return view
    }

    func updateUIView(_ uiView: MTKView, context: Context) {}

    final class Coordinator: NSObject, MTKViewDelegate {
        let source: PreviewFrameSource
        private var lastGeneration = -1
        private let context = RenderContext.shared

        init(source: PreviewFrameSource) {
            self.source = source
        }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
            lastGeneration = -1
        }

        func draw(in view: MTKView) {
            let frame = source.latest()
            guard let image = frame.image, frame.generation != lastGeneration,
                  let queue = RenderContext.commandQueue,
                  let drawable = view.currentDrawable,
                  let commandBuffer = queue.makeCommandBuffer() else { return }
            lastGeneration = frame.generation

            let size = view.drawableSize
            guard size.width > 0, size.height > 0, image.extent.width > 0, image.extent.height > 0 else { return }
            // Ajustement « aspect fit » centré
            let scale = min(size.width / image.extent.width, size.height / image.extent.height)
            let w = image.extent.width * scale, h = image.extent.height * scale
            let fitted = image
                .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                .transformed(by: CGAffineTransform(translationX: (size.width - w) / 2 - image.extent.minX * scale,
                                                   y: (size.height - h) / 2 - image.extent.minY * scale))
            let bounds = CGRect(origin: .zero, size: size)
            let composed = fitted.composited(over: CIImage(color: .black).cropped(to: bounds))

            let destination = CIRenderDestination(width: Int(size.width), height: Int(size.height),
                                                  pixelFormat: view.colorPixelFormat, commandBuffer: commandBuffer,
                                                  mtlTextureProvider: { drawable.texture })
            destination.colorSpace = RenderContext.sRGB
            do {
                try context.startTask(toRender: composed, to: destination)
            } catch {
                return
            }
            commandBuffer.present(drawable)
            commandBuffer.commit()
        }
    }
}
