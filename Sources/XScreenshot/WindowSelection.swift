import CoreGraphics

enum WindowSelection {
    struct Target: Equatable {
        let frame: CGRect
        let region: CGRect
    }

    static func targets(from windows: [[String: Any]], on display: CGRect, excluding process: pid_t?) -> [Target] {
        let normal = CGWindowLevelForKey(.normalWindow)
        let highest = CGWindowLevelForKey(.popUpMenuWindow)
        let systemLevels = [CGWindowLevelForKey(.dockWindow), CGWindowLevelForKey(.mainMenuWindow),
                            CGWindowLevelForKey(.statusWindow)]

        // The on-screen window list is already ordered from front to back.
        return windows.compactMap { window in
            guard let owner = window[kCGWindowOwnerPID as String] as? pid_t, owner != process,
                  let layer = window[kCGWindowLayer as String] as? Int32, (normal...highest).contains(layer),
                  !systemLevels.contains(layer), let alpha = window[kCGWindowAlpha as String] as? Double, alpha > 0,
                  let bounds = window[kCGWindowBounds as String] as? [String: CGFloat],
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { return nil }

            // Full-display layers above normal windows can be desktop effects and other overlays.
            guard layer == normal || !frame.contains(display) else { return nil }
            let visible = frame.intersection(display)
            guard visible.width >= 2, visible.height >= 2 else { return nil }
            return Target(frame: frame, region: visible.offsetBy(dx: -display.minX, dy: -display.minY))
        }
    }

    static func previewFrame(for content: CGSize, in canvas: CGSize) -> CGRect {
        let horizontalMargin = min(32, canvas.width / 8)
        let topMargin = min(35, canvas.height / 10)
        let bottomMargin = min(100, canvas.height / 3)
        let availableWidth = canvas.width - 2 * horizontalMargin
        let availableHeight = canvas.height - topMargin - bottomMargin
        let scale = min(1, availableWidth / content.width, availableHeight / content.height)
        let size = CGSize(width: content.width * scale, height: content.height * scale)
        return CGRect(x: (canvas.width - size.width) / 2, y: topMargin + (availableHeight - size.height) / 2,
                      width: size.width, height: size.height)
    }
}
