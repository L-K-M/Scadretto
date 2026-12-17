#if DEBUG
import CoreGraphics
import Foundation
import ImageIO
import Metal
import QuartzCore
import UniformTypeIdentifiers

/// Debug builds only: records presented viewport frames as PNG files so motion can be reviewed
/// frame by frame. Set `SCADRETTO_FRAME_CAPTURE_DIR` to an existing directory to enable it.
/// Recording is bounded to 30 frames per second and `limit` frames per launch.
final class ViewportFrameCapture: @unchecked Sendable {
    private let directory: URL
    private let limit: Int
    private let started = CACurrentMediaTime()
    private var count = 0
    private var last: CFTimeInterval = 0

    static func fromEnvironment() -> ViewportFrameCapture? {
        guard let path = ProcessInfo.processInfo.environment["SCADRETTO_FRAME_CAPTURE_DIR"], !path.isEmpty else {
            return nil
        }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue else {
            return nil
        }
        let limit = ProcessInfo.processInfo.environment["SCADRETTO_FRAME_CAPTURE_LIMIT"].flatMap(Int.init) ?? 1_200
        return ViewportFrameCapture(directory: URL(fileURLWithPath: path), limit: limit)
    }

    private init(directory: URL, limit: Int) {
        self.directory = directory
        self.limit = limit
    }

    /// Copies the rendered texture into a shared buffer and writes it once the GPU finishes.
    func encode(into commands: MTLCommandBuffer, texture: MTLTexture) {
        let now = CACurrentMediaTime()
        guard count < limit, now - last >= 1.0 / 30, texture.pixelFormat == .bgra8Unorm,
              let blit = commands.makeBlitCommandEncoder() else { return }
        last = now
        let width = texture.width
        let height = texture.height
        let bytesPerRow = width * 4
        guard let buffer = commands.device.makeBuffer(length: bytesPerRow * height, options: .storageModeShared) else {
            blit.endEncoding()
            return
        }
        blit.copy(from: texture, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                  sourceSize: MTLSize(width: width, height: height, depth: 1), to: buffer, destinationOffset: 0,
                  destinationBytesPerRow: bytesPerRow, destinationBytesPerImage: bytesPerRow * height)
        blit.endEncoding()
        let url = directory.appendingPathComponent(String(format: "frame-%05d-%06dms.png", count,
                                                          Int((now - started) * 1000)))
        count += 1
        // The GPU is done with the buffer once the handler runs; nothing else touches it.
        let pixels = Pixels(buffer: buffer)
        commands.addCompletedHandler { _ in
            Self.write(buffer: pixels.buffer, width: width, height: height, bytesPerRow: bytesPerRow, to: url)
        }
    }

    private struct Pixels: @unchecked Sendable {
        let buffer: MTLBuffer
    }

    private static func write(buffer: MTLBuffer, width: Int, height: Int, bytesPerRow: Int, to url: URL) {
        let data = Data(bytes: buffer.contents(), count: bytesPerRow * height)
        guard let provider = CGDataProvider(data: data as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: bytesPerRow, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue
                                                           | CGImageAlphaInfo.noneSkipFirst.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: false,
                                  intent: .defaultIntent),
              let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { return }
        CGImageDestinationAddImage(destination, image, nil)
        CGImageDestinationFinalize(destination)
    }
}
#endif
