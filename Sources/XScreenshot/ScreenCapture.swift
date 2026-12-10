import AppKit
import ScreenCaptureKit

struct DisplaySnapshot {
    let image: CGImage
    let size: CGSize
    var windows: [WindowSelection.Target] = []
    var imageFrame: CGRect?

    var imageBounds: CGRect { imageFrame ?? CGRect(origin: .zero, size: size) }

    var pixelScale: CGSize {
        CGSize(width: CGFloat(image.width) / imageBounds.width, height: CGFloat(image.height) / imageBounds.height)
    }

    func pixelRect(for region: CGRect) -> CGRect {
        let scale = pixelScale
        return region.offsetBy(dx: -imageBounds.minX, dy: -imageBounds.minY)
            .applying(CGAffineTransform(scaleX: scale.width, y: scale.height)).integral
            .intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
    }

    @MainActor
    func export(region: CGRect, markup: [Markup]) throws -> CGImage {
        let pixels = pixelRect(for: region)
        guard !pixels.isEmpty, let cropped = image.cropping(to: pixels) else { throw CaptureError.imageEncodingFailed }
        guard !markup.isEmpty else { return cropped }

        let sourceColorSpace = cropped.colorSpace
        let colorSpace = sourceColorSpace?.model == .rgb ? sourceColorSpace : CGColorSpace(name: CGColorSpace.sRGB)
        guard let colorSpace, let context = CGContext(data: nil, width: cropped.width, height: cropped.height,
                                                      bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace,
                                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw CaptureError.imageEncodingFailed
        }
        context.draw(cropped, in: CGRect(x: 0, y: 0, width: cropped.width, height: cropped.height))
        // Both the preview and annotations use display points measured from the top left.
        context.translateBy(x: -pixels.minX, y: CGFloat(cropped.height) + pixels.minY)
        let scale = pixelScale
        context.scaleBy(x: scale.width, y: -scale.height)
        context.translateBy(x: -imageBounds.minX, y: -imageBounds.minY)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        for annotation in markup { annotation.draw(in: context) }
        guard let result = context.makeImage() else { throw CaptureError.imageEncodingFailed }
        return result
    }
}

enum ScreenCapture {
    struct CapturedDisplay {
        let frame: CGRect
        let snapshot: DisplaySnapshot
    }

    static func snapshots(for sizes: [CGDirectDisplayID: CGSize],
                          includingOwnWindows: Bool) async throws -> [CGDirectDisplayID: DisplaySnapshot] {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let excludedApps = includingOwnWindows ? [] : content.applications.filter {
            $0.processID == ProcessInfo.processInfo.processIdentifier
        }
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        let excludedProcess = includingOwnWindows ? nil : ProcessInfo.processInfo.processIdentifier
        var snapshots: [CGDirectDisplayID: DisplaySnapshot] = [:]
        for display in content.displays {
            guard let size = sizes[display.displayID] else { continue }
            let filter = SCContentFilter(display: display, excludingApplications: excludedApps, exceptingWindows: [])
            let scale = CGFloat(filter.pointPixelScale)
            let configuration = SCStreamConfiguration()
            configuration.width = Int((size.width * scale).rounded())
            configuration.height = Int((size.height * scale).rounded())
            configuration.showsCursor = false
            configuration.captureResolution = .best
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
            let windowsOnDisplay = WindowSelection.targets(from: windows, on: CGDisplayBounds(display.displayID),
                                                           excluding: excludedProcess)
            snapshots[display.displayID] = DisplaySnapshot(image: image, size: size, windows: windowsOnDisplay)
        }
        guard !snapshots.isEmpty else { throw CaptureError.displayUnavailable }
        return snapshots
    }

    static func stitchedWindow(_ frame: CGRect, from displays: [CapturedDisplay],
                               on originatingDisplay: CapturedDisplay) throws -> DisplaySnapshot? {
        let localPart = frame.intersection(originatingDisplay.frame)
        let parts = displays.compactMap { display -> (frame: CGRect, display: CapturedDisplay)? in
            let part = frame.intersection(display.frame)
            return part.isEmpty ? nil : (part, display)
        }
        guard parts.contains(where: { !localPart.contains($0.frame) }) else { return nil }

        let extent = parts.reduce(CGRect.null) { $0.union($1.frame) }
        let scale = parts.reduce(CGFloat.zero) {
            max($0, $1.display.snapshot.pixelScale.width, $1.display.snapshot.pixelScale.height)
        }
        let width = Int(ceil(extent.width * scale))
        let height = Int(ceil(extent.height * scale))
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw CaptureError.imageEncodingFailed
        }
        context.interpolationQuality = .high
        context.clear(CGRect(x: 0, y: 0, width: width, height: height))
        let scaleX = CGFloat(width) / extent.width
        let scaleY = CGFloat(height) / extent.height
        for part in parts {
            let display = part.display
            let local = part.frame.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
            guard let image = display.snapshot.image.cropping(to: display.snapshot.pixelRect(for: local)) else {
                throw CaptureError.imageEncodingFailed
            }
            let left = ((part.frame.minX - extent.minX) * scaleX).rounded()
            let right = ((part.frame.maxX - extent.minX) * scaleX).rounded()
            let bottom = ((extent.maxY - part.frame.maxY) * scaleY).rounded()
            let top = ((extent.maxY - part.frame.minY) * scaleY).rounded()
            context.draw(image, in: CGRect(x: left, y: bottom, width: right - left, height: top - bottom))
        }
        guard let image = context.makeImage() else { throw CaptureError.imageEncodingFailed }
        let canvas = originatingDisplay.snapshot.size
        return DisplaySnapshot(image: image, size: canvas,
                               imageFrame: WindowSelection.previewFrame(for: extent.size, in: canvas))
    }

    @MainActor
    private static func pngData(for image: CGImage) throws -> Data {
        let bitmap = NSBitmapImageRep(cgImage: image)
        guard let data = bitmap.representation(using: .png, properties: [:]) else {
            throw CaptureError.imageEncodingFailed
        }
        return data
    }

    @MainActor
    static func writePNG(_ image: CGImage, to url: URL) throws {
        try pngData(for: image).write(to: url, options: .atomic)
    }

    @MainActor
    static func copyToClipboard(_ image: CGImage) throws {
        let item = NSPasteboardItem()
        guard item.setData(try pngData(for: image), forType: .png) else {
            throw CaptureError.imageEncodingFailed
        }

        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        guard pasteboard.writeObjects([item]) else { throw CaptureError.clipboardWriteFailed }
    }
}

private enum CaptureError: LocalizedError {
    case displayUnavailable
    case imageEncodingFailed
    case clipboardWriteFailed

    var errorDescription: String? {
        switch self {
        case .displayUnavailable: "找不到选区所在的显示器，请重新截图。"
        case .imageEncodingFailed: "无法生成 PNG 图片，请重新截图。"
        case .clipboardWriteFailed: "无法写入剪贴板，请重新截图。"
        }
    }
}
