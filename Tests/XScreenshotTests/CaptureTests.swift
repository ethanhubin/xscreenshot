import AppKit
import Testing
@testable import XScreenshot

@Test
@MainActor
func cropAndMarkupShareRetinaCoordinates() throws {
    let width = 80
    let height = 60
    var pixels: [UInt8] = []
    for y in 0..<height {
        for x in 0..<width {
            pixels += [UInt8(x), UInt8(y), 0, 255]
        }
    }
    let provider = try #require(CGDataProvider(data: Data(pixels) as CFData))
    let colorSpace = try #require(CGColorSpace(name: CGColorSpace.sRGB))
    let image = try #require(CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                     bytesPerRow: width * 4, space: colorSpace,
                                     bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                     provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
    let snapshot = DisplaySnapshot(image: image, size: CGSize(width: 40, height: 30))
    let region = CGRect(x: 8, y: 5, width: 22, height: 18)
    let line = Markup(tool: .line, color: .red, points: [CGPoint(x: 4, y: 8), CGPoint(x: 18, y: 8)])

    let crop = NSBitmapImageRep(cgImage: try snapshot.export(region: region, markup: []))
    let editor = SelectionView(snapshot: snapshot, selectedRegion: region, markup: [line])
    let toolbar = try #require(editor.subviews.compactMap { $0 as? EditorToolbar }.first)
    var exportedImage: CGImage?
    editor.onSave = { rect, markup in exportedImage = try? snapshot.export(region: rect, markup: markup) }
    toolbar.onSave?()
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
    defer { try? FileManager.default.removeItem(at: url) }
    try ScreenCapture.writePNG(try #require(exportedImage), to: url)
    let data = try Data(contentsOf: url)
    #expect(Array(data.prefix(8)) == [137, 80, 78, 71, 13, 10, 26, 10])
    let marked = try #require(NSBitmapImageRep(data: data))
    #expect(marked.pixelsWide == 44)
    #expect(marked.pixelsHigh == 36)
    let corner = try #require(crop.colorAt(x: 0, y: 0))
    #expect(abs(corner.redComponent * 255 - 16) < 1)
    #expect(abs(corner.greenComponent * 255 - 10) < 1)
    #expect(try #require(marked.colorAt(x: 1, y: 6)).redComponent > 0.95)
    #expect(try #require(marked.colorAt(x: 8, y: 6)).redComponent > 0.95)
    #expect(try #require(marked.colorAt(x: 8, y: 29)).redComponent < 0.2)

    let preview = SelectionPreview(snapshot: snapshot)
    preview.updateRegion(region, showHandles: false)
    #expect(resolutionText(in: preview) == "\(marked.pixelsWide) × \(marked.pixelsHigh)")
    let resized = CGRect(x: 8.25, y: 5.25, width: 12, height: 10)
    preview.updateRegion(resized, showHandles: true)
    let resizedImage = try snapshot.export(region: resized, markup: [])
    #expect(resolutionText(in: preview) == "\(resizedImage.width) × \(resizedImage.height)")
    preview.updateRegion(.zero, showHandles: false)
    #expect(preview.resolutionFrame.isNull)

    let text = Markup(tool: .text, color: .white, points: [CGPoint(x: 10, y: 5)], text: "X")
    let labelled = NSBitmapImageRep(cgImage: try snapshot.export(region: region, markup: [text]))
    var hasWhiteGlyph = false
    for y in 0..<labelled.pixelsHigh {
        for x in 0..<labelled.pixelsWide {
            if (labelled.colorAt(x: x, y: y)?.blueComponent ?? 0) > 0.9 { hasWhiteGlyph = true }
        }
    }
    #expect(hasWhiteGlyph)
}

@Test
func movingAndResizingKeepTheRegionInsideTheDisplay() {
    let bounds = CGRect(x: 0, y: 0, width: 500, height: 300)
    let region = CGRect(x: 20, y: 30, width: 200, height: 100)
    #expect(region.moved(from: .zero, to: CGPoint(x: 700, y: -80), within: bounds) ==
            CGRect(x: 300, y: 0, width: 200, height: 100))

    let topLeft = ResizeHandle(x: 0, y: 0)
    #expect(topLeft.resize(region, from: CGPoint(x: 20, y: 30), to: CGPoint(x: 600, y: -20), within: bounds) ==
            CGRect(x: 218, y: 0, width: 2, height: 130))

    let rightEdge = ResizeHandle(x: 1, y: 0.5)
    #expect(rightEdge.resize(region, from: CGPoint(x: 220, y: 80), to: CGPoint(x: 340, y: 350), within: bounds) ==
            CGRect(x: 20, y: 30, width: 320, height: 100))
}

@Test
func shortcutSurvivesSavingAndFallsBackWhenMissing() throws {
    let shortcut = Shortcut(keyCode: 12, modifiers: 4352, key: "Q")
    let data = try JSONEncoder().encode(shortcut)
    #expect(Shortcut.restored(from: data) == shortcut)
    #expect(Shortcut.restored(from: nil) == .standard)
    #expect(Shortcut.restored(from: Data([0])) == .standard)
    #expect(Shortcut.standard.displayName == "⌃⇧4")
}

@Test
func windowRegionsKeepFrontToBackOrderInDisplayCoordinates() {
    let display = CGRect(x: -400, y: 120, width: 400, height: 300)
    let front = CGRect(x: -310, y: 170, width: 240, height: 100)
    let back = CGRect(x: -450, y: 100, width: 600, height: 250)
    let normal = CGWindowLevelForKey(.normalWindow)
    let floating = CGWindowLevelForKey(.floatingWindow)

    func window(_ frame: CGRect, layer: Int32, owner: pid_t = 10, alpha: Double = 1) -> [String: Any] {
        [kCGWindowBounds as String: ["X": frame.minX, "Y": frame.minY, "Width": frame.width, "Height": frame.height],
         kCGWindowOwnerPID as String: owner, kCGWindowLayer as String: layer, kCGWindowAlpha as String: alpha]
    }

    let windows = [window(front, layer: normal, owner: 99), window(display, layer: floating),
                   window(front, layer: normal, alpha: 0), window(front, layer: CGWindowLevelForKey(.dockWindow)),
                   window(front, layer: floating), window(back, layer: normal),
                   window(CGRect(x: 10, y: 20, width: 40, height: 40), layer: normal)]
    #expect(WindowSelection.targets(from: windows, on: display, excluding: 99) == [
        .init(frame: front, region: CGRect(x: 90, y: 50, width: 240, height: 100)),
        .init(frame: back, region: CGRect(x: 0, y: 0, width: 400, height: 230))
    ])
}

@Test
@MainActor
func hoveringAndClickingSelectTheFrontWindowForEditing() throws {
    let front = CGRect(x: 90, y: 60, width: 140, height: 120)
    let back = CGRect(x: 40, y: 40, width: 260, height: 165)
    let (view, toolbar, preview) = try makeWindowSelectionView(windows: [front, back].map { .init(frame: $0, region: $0) })
    let overlap = CGPoint(x: 120, y: 100)
    view.updatePointer(at: overlap)
    #expect(view.cursor(at: overlap) === NSCursor.pointingHand)
    #expect(resolutionText(in: preview) == "140 × 120")
    let hover = try renderPreview(of: view)
    #expect(try #require(hover.colorAt(x: 120, y: 100)).redComponent > 0.95)
    #expect((0.48...0.57).contains(try #require(hover.colorAt(x: 55, y: 100)).redComponent))
    #expect(toolbar.isHidden)

    view.updatePointer(at: CGPoint(x: 55, y: 100))
    #expect(resolutionText(in: preview) == "260 × 165")
    view.updatePointer(at: nil)
    #expect(preview.resolutionFrame.isNull)

    var selected = 0
    var confirmed: CGRect?
    view.onRegionSelected = { selected += 1 }
    view.onConfirm = { region, _ in confirmed = region }
    try clickOrDrag(in: view, from: overlap, to: overlap)
    #expect(selected == 1)
    #expect(!toolbar.isHidden)
    #expect(confirmed == nil)
    toolbar.onConfirm?()
    #expect(confirmed == front)
}

@Test
@MainActor
func draggingFromAHighlightedWindowSelectsACustomRegion() throws {
    let window = CGRect(x: 90, y: 60, width: 140, height: 120)
    let (view, toolbar, preview) = try makeWindowSelectionView(windows: [.init(frame: window, region: window)])
    let start = CGPoint(x: 120, y: 100)
    view.updatePointer(at: start)
    #expect(resolutionText(in: preview) == "140 × 120")

    let blank = CGPoint(x: 60, y: 100)
    try clickOrDrag(in: view, from: blank, to: blank)
    #expect(toolbar.isHidden)
    #expect(preview.resolutionFrame.isNull)
    try clickOrDrag(in: view, from: start, to: CGPoint(x: 160, y: 100))
    #expect(toolbar.isHidden)
    #expect(resolutionText(in: preview) == "140 × 120")

    var confirmed: CGRect?
    view.onConfirm = { region, _ in confirmed = region }
    try clickOrDrag(in: view, from: start, to: CGPoint(x: 280, y: 210))
    #expect(!toolbar.isHidden)
    #expect(resolutionText(in: preview) == "160 × 110")
    toolbar.onConfirm?()
    #expect(confirmed == CGRect(x: 120, y: 100, width: 160, height: 110))
}

@Test
@MainActor
func clickingAMirroredWindowPassesItsWholeFrameToTheEditor() throws {
    let frame = CGRect(x: -100, y: 60, width: 300, height: 120)
    let local = CGRect(x: 0, y: 60, width: 200, height: 120)
    let (receiver, toolbar, preview) = try makeWindowSelectionView(windows: [.init(frame: frame, region: local)])
    receiver.mirrorWindow(frame)
    let highlight = try renderPreview(of: receiver)
    #expect(try #require(highlight.colorAt(x: 100, y: 100)).redComponent > 0.95)
    #expect((0.48...0.57).contains(try #require(highlight.colorAt(x: 230, y: 100)).redComponent))
    #expect(preview.resolutionFrame.isNull)

    var selected: WindowSelection.Target?
    receiver.onWindowSelected = {
        selected = $0
        return true
    }
    let point = CGPoint(x: 100, y: 100)
    try clickOrDrag(in: receiver, from: point, to: point)
    #expect(selected == .init(frame: frame, region: local))
    #expect(toolbar.isHidden)
}

@Test
@MainActor
func spanningWindowStitchesMixedScaleDisplaysAndExportsAnnotationsAcrossTheSeam() throws {
    func display(_ frame: CGRect, scale: Int, top: CGColor, bottom: CGColor) throws -> ScreenCapture.CapturedDisplay {
        let width = Int(frame.width) * scale
        let height = Int(frame.height) * scale
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(bottom)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(top)
        context.fill(CGRect(x: 0, y: height / 2, width: width, height: height / 2))
        let snapshot = DisplaySnapshot(image: try #require(context.makeImage()), size: frame.size)
        return ScreenCapture.CapturedDisplay(frame: frame, snapshot: snapshot)
    }

    let blue = CGColor(red: 0, green: 0, blue: 1, alpha: 1)
    let red = CGColor(red: 1, green: 0, blue: 0, alpha: 1)
    let left = try display(CGRect(x: -200, y: 40, width: 200, height: 160), scale: 2, top: red, bottom: blue)
    let right = try display(CGRect(x: 0, y: 0, width: 400, height: 200), scale: 1, top: .black, bottom: .black)
    let frame = CGRect(x: -120, y: 20, width: 320, height: 150)
    let stitched = try #require(try ScreenCapture.stitchedWindow(frame, from: [left, right], on: right))
    let region = stitched.imageBounds
    #expect(region.width < frame.width)
    #expect(stitched.image.width == 640)
    #expect(stitched.image.height == 300)
    #expect(try ScreenCapture.stitchedWindow(right.frame, from: [left, right], on: right) == nil)
    let original = NSBitmapImageRep(cgImage: stitched.image)
    #expect(try #require(original.colorAt(x: 20, y: 20)).alphaComponent < 0.01)
    #expect(try #require(original.colorAt(x: 239, y: 60)).redComponent > 0.95)
    #expect(try #require(original.colorAt(x: 20, y: 260)).blueComponent > 0.95)
    #expect(try #require(original.colorAt(x: 240, y: 60)).redComponent < 0.05)
    #expect(try #require(original.colorAt(x: 240, y: 60)).alphaComponent > 0.99)

    let editor = SelectionView(snapshot: stitched, selectedRegion: region)
    let toolbar = try #require(editor.subviews.compactMap { $0 as? EditorToolbar }.first)
    #expect(!toolbar.isHidden)
    let preview = try #require(editor.subviews.compactMap { $0 as? SelectionPreview }.first)
    #expect(resolutionText(in: preview) == "640 × 300")
    toolbar.onTool?(.line)
    toolbar.onColor?(.white)
    let y = region.midY
    try clickOrDrag(in: editor, from: CGPoint(x: region.minX + region.width / 8, y: y),
                    to: CGPoint(x: region.maxX - region.width / 8, y: y))
    let rendered = try renderPreview(of: editor)
    #expect(try #require(rendered.colorAt(x: Int(region.midX), y: Int(y))).greenComponent > 0.9)
    let aboveLine = Int(region.minY + region.height / 4)
    #expect(try #require(rendered.colorAt(x: Int(region.minX + region.width / 4), y: aboveLine)).redComponent > 0.9)

    var exported: CGImage?
    editor.onConfirm = { selected, markup in exported = try? stitched.export(region: selected, markup: markup) }
    toolbar.onConfirm?()
    let result = NSBitmapImageRep(cgImage: try #require(exported))
    #expect(result.pixelsWide == 640)
    #expect(result.pixelsHigh == 300)
    for x in [100, 239, 240, 500] {
        #expect(try #require(result.colorAt(x: x, y: 150)).greenComponent > 0.95)
    }
}

@Test
@MainActor
func selectionShowsTheEditorBeforeItCanConfirm() throws {
    let context = try #require(CGContext(data: nil, width: 640, height: 460, bitsPerComponent: 8, bytesPerRow: 0,
                                        space: CGColorSpaceCreateDeviceRGB(),
                                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.setFillColor(CGColor.white)
    context.fill(CGRect(x: 0, y: 0, width: 640, height: 460))
    context.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1))
    context.fill(CGRect(x: 25, y: 430, width: 16, height: 16))
    let image = try #require(context.makeImage())
    let snapshot = DisplaySnapshot(image: image, size: CGSize(width: 640, height: 460))
    let view = SelectionView(snapshot: snapshot)
    let toolbar = try #require(view.subviews.compactMap { $0 as? EditorToolbar }.first)
    for tool in EditorTool.allCases {
        #expect(NSImage(systemSymbolName: tool.icon, accessibilityDescription: nil) != nil, "\(tool.icon)")
    }
    var confirmed: CGRect?
    var confirmedMarkup: [Markup] = []
    view.onConfirm = { region, markup in
        confirmed = region
        confirmedMarkup = markup
    }

    func mouse(_ type: NSEvent.EventType, at point: CGPoint) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil), modifierFlags: [],
                                       timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0,
                                       clickCount: 1, pressure: 1))
    }

    view.mouseDown(with: try mouse(.leftMouseDown, at: CGPoint(x: 100, y: 100)))
    view.mouseDragged(with: try mouse(.leftMouseDragged, at: CGPoint(x: 430, y: 225)))
    #expect(toolbar.isHidden)
    #expect(view.cursor(at: CGPoint(x: 430, y: 225)) === NSCursor.crosshair)
    view.mouseUp(with: try mouse(.leftMouseUp, at: CGPoint(x: 430, y: 225)))
    #expect(!toolbar.isHidden)
    #expect(toolbar.frame.minY > 225)
    #expect(confirmed == nil)

    #expect(view.cursor(at: CGPoint(x: 200, y: 150)) === NSCursor.openHand)
    #expect(view.cursor(at: CGPoint(x: 90, y: 90)) === NSCursor.crosshair)
    #expect(view.cursor(at: CGPoint(x: toolbar.frame.midX, y: toolbar.frame.midY)) === NSCursor.arrow)
    if #available(macOS 15.0, *) {
        let handles: [(CGPoint, NSCursor.FrameResizePosition)] = [
            (CGPoint(x: 96, y: 96), .topLeft),
            (CGPoint(x: 265, y: 100), .top),
            (CGPoint(x: 430, y: 100), .topRight),
            (CGPoint(x: 100, y: 162.5), .left),
            (CGPoint(x: 430, y: 162.5), .right),
            (CGPoint(x: 100, y: 225), .bottomLeft),
            (CGPoint(x: 265, y: 225), .bottom),
            (CGPoint(x: 430, y: 225), .bottomRight)
        ]
        for (point, position) in handles {
            let expected = NSCursor.frameResize(position: position, directions: .all)
            #expect(view.cursor(at: point) == expected)
        }
    } else {
        #expect(view.cursor(at: CGPoint(x: 265, y: 100)) === NSCursor.resizeUpDown)
        #expect(view.cursor(at: CGPoint(x: 100, y: 162.5)) === NSCursor.resizeLeftRight)
        let topLeft = view.cursor(at: CGPoint(x: 100, y: 100))
        let topRight = view.cursor(at: CGPoint(x: 430, y: 100))
        #expect(topLeft !== topRight)
        #expect(topLeft === view.cursor(at: CGPoint(x: 430, y: 225)))
        #expect(topRight === view.cursor(at: CGPoint(x: 100, y: 225)))
    }

    view.layoutSubtreeIfNeeded()
    let toolsPanel = try #require(toolbar.subviews.first)
    let palettePanel = try #require(toolbar.subviews.last)
    let tools = try #require(toolsPanel.subviews.first as? NSStackView)
    let palette = try #require(palettePanel.subviews.first as? NSStackView)
    let toolButtons = tools.arrangedSubviews.compactMap { $0 as? NSButton }
    #expect(toolButtons.count == EditorTool.allCases.count + 5)
    let penButton = try #require(toolButtons.first { $0.toolTip?.hasPrefix(EditorTool.pen.title) == true })
    let pencil = try #require(penButton.image)
    #expect(pencil.isTemplate && pencil.size == CGSize(width: 18, height: 18))
    let saveButton = try #require(toolButtons.first { $0.toolTip?.hasPrefix("保存为 PNG") == true })
    #expect(saveButton.keyEquivalent == "s")
    #expect(saveButton.keyEquivalentModifierMask == .command)
    #expect(toolbar.bounds.width == 418)
    #expect(toolbar.bounds.height == toolsPanel.frame.height)
    #expect(palettePanel.isHidden)
    let lineButton = try #require(toolButtons.first { $0.toolTip?.hasPrefix(EditorTool.line.title) == true })
    func hoverEvent(_ type: NSEvent.EventType) throws -> NSEvent {
        try #require(NSEvent.enterExitEvent(with: type, location: .zero, modifierFlags: [], timestamp: 0,
                                           windowNumber: 0, context: nil, eventNumber: 0, trackingNumber: 0,
                                           userData: nil))
    }
    #expect(lineButton.layer?.backgroundColor == nil)
    lineButton.mouseEntered(with: try hoverEvent(.mouseEntered))
    let hover = try #require(lineButton.layer?.backgroundColor)
    #expect((0.01...0.29).contains(hover.alpha))
    #expect((lineButton.layer?.cornerRadius ?? 0) > 0)
    lineButton.mouseExited(with: try hoverEvent(.mouseExited))
    #expect(lineButton.layer?.backgroundColor == nil)

    lineButton.performClick(nil)
    view.layoutSubtreeIfNeeded()
    #expect(!palettePanel.isHidden)
    #expect(toolbar.bounds.height == palettePanel.frame.maxY)
    #expect(palettePanel.frame.minY > toolsPanel.frame.maxY)
    #expect(palette.arrangedSubviews.count == MarkupColor.allCases.count)
    #expect(palette.arrangedSubviews.allSatisfy { $0 is NSButton })
    for (panel, row) in [(toolsPanel, tools), (palettePanel, palette)] {
        #expect(row.convert(row.bounds, to: panel) == panel.bounds.insetBy(dx: 7, dy: 7))
        let frames = row.arrangedSubviews.map { $0.convert($0.bounds, to: toolbar) }
            .sorted { $0.minX < $1.minX }
        #expect(frames.allSatisfy {
            $0.size == CGSize(width: 30, height: 30) && toolbar.bounds.contains($0)
        })
        for (left, right) in zip(frames, frames.dropFirst()) {
            #expect(abs(right.minX - left.maxX - 4) < 0.01)
        }
    }
    let red = try #require(palette.arrangedSubviews.compactMap { $0 as? NSButton }.first)
    #expect(toolbar.hitTest(red.convert(CGPoint(x: red.bounds.midX, y: red.bounds.midY), to: view)) === red)
    let unusedSpace = CGPoint(x: palettePanel.frame.maxX + 10, y: palettePanel.frame.midY)
    #expect(toolbar.hitTest(toolbar.convert(unusedSpace, to: view)) == nil)

    let paletteOutline = try #require(palettePanel.layer?.sublayers?.compactMap { $0 as? CAShapeLayer }.first)
    func expectPalettePointer(at button: NSButton) throws {
        let path = try #require(paletteOutline.path)
        let center = CGPoint(x: button.bounds.midX, y: button.bounds.midY)
        let anchor = button.convert(center, to: palettePanel).x
        let y = palettePanel.bounds.maxY + 3.5
        #expect(path.contains(CGPoint(x: anchor, y: y)))
        #expect(!path.contains(CGPoint(x: anchor + 2, y: y)))
        #expect(toolbar.bounds.contains(palettePanel.frame))
    }
    let linePaletteX = palettePanel.frame.minX
    try expectPalettePointer(at: lineButton)
    let textIndex = try #require(EditorTool.allCases.firstIndex(of: .text))
    let textButton = toolButtons[textIndex]
    textButton.performClick(nil)
    #expect(palettePanel.frame.minX > linePaletteX)
    try expectPalettePointer(at: textButton)

    try #require(toolButtons.first).performClick(nil)
    #expect(palettePanel.isHidden)

    let selectionPreview = try #require(view.subviews.compactMap { $0 as? SelectionPreview }.first)
    #expect(resolutionText(in: selectionPreview) == "330 × 125")
    #expect(selectionPreview.resolutionFrame.minX == 100)
    #expect(selectionPreview.resolutionFrame.maxY < 100)

    let preview = try renderPreview(of: view)
    let shade = try #require(preview.colorAt(x: 20, y: 20))
    let revealed = try #require(preview.colorAt(x: 150, y: 150))
    #expect((0.48...0.57).contains(shade.redComponent))
    #expect(revealed.redComponent > 0.95)
    #expect(try #require(preview.colorAt(x: 28, y: 20)).redComponent < 0.05)
    let edgeColors = (99...101).compactMap { preview.colorAt(x: 180, y: $0) }
    #expect(edgeColors.contains { $0.blueComponent - $0.redComponent > 0.32 })

    toolbar.onConfirm?()
    #expect(confirmed == CGRect(x: 100, y: 100, width: 330, height: 125))

    toolbar.onTool?(.line)
    view.mouseDown(with: try mouse(.leftMouseDown, at: CGPoint(x: 130, y: 140)))
    view.mouseDragged(with: try mouse(.leftMouseDragged, at: CGPoint(x: 300, y: 140)))
    view.mouseUp(with: try mouse(.leftMouseUp, at: CGPoint(x: 300, y: 140)))
    let marked = try renderPreview(of: view)
    #expect(try #require(marked.colorAt(x: 160, y: 140)).greenComponent < 0.3)

    toolbar.onTool?(.select)
    view.mouseDown(with: try mouse(.leftMouseDown, at: CGPoint(x: 220, y: 175)))
    view.mouseDragged(with: try mouse(.leftMouseDragged, at: CGPoint(x: 260, y: 190)))
    let dragging = try renderPreview(of: view)
    #expect(try #require(dragging.colorAt(x: 320, y: 155)).greenComponent < 0.3)
    #expect(try #require(dragging.colorAt(x: 155, y: 140)).greenComponent > 0.95)
    view.mouseUp(with: try mouse(.leftMouseUp, at: CGPoint(x: 320, y: 195)))
    toolbar.onConfirm?()
    #expect(confirmed == CGRect(x: 200, y: 120, width: 330, height: 125))
    #expect(confirmedMarkup.first?.points == [CGPoint(x: 230, y: 160), CGPoint(x: 400, y: 160)])
    let moved = try renderPreview(of: view)
    #expect((0.48...0.57).contains(try #require(moved.colorAt(x: 160, y: 140)).greenComponent))
    #expect(try #require(moved.colorAt(x: 250, y: 160)).greenComponent < 0.3)
    #expect(try #require(moved.colorAt(x: 250, y: 140)).greenComponent > 0.95)
    let exported = NSBitmapImageRep(cgImage: try snapshot.export(region: #require(confirmed), markup: confirmedMarkup))
    #expect(try #require(exported.colorAt(x: 50, y: 40)).greenComponent < 0.3)

    toolbar.onUndo?()
    let restored = try renderPreview(of: view)
    #expect(try #require(restored.colorAt(x: 160, y: 140)).greenComponent < 0.3)
    #expect(try #require(restored.colorAt(x: 250, y: 160)).greenComponent > 0.95)
}

@Test
@MainActor
func pinButtonCompletesTheSelectedRegionWithEditableAnnotations() throws {
    let context = try #require(CGContext(data: nil, width: 400, height: 300, bitsPerComponent: 8, bytesPerRow: 0,
                                        space: CGColorSpaceCreateDeviceRGB(),
                                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    let snapshot = DisplaySnapshot(image: try #require(context.makeImage()), size: CGSize(width: 400, height: 300))
    let region = CGRect(x: 20, y: 40, width: 120, height: 60)
    let annotation = Markup(tool: .line, color: .red, points: [CGPoint(x: 30, y: 70), CGPoint(x: 100, y: 70)])

    func pinButton(in view: SelectionView, title: String) throws -> NSButton {
        let toolbar = try #require(view.subviews.compactMap { $0 as? EditorToolbar }.first)
        let tools = try #require(toolbar.subviews.first?.subviews.first as? NSStackView)
        let button = try #require(tools.arrangedSubviews.compactMap { $0 as? NSButton }.first { $0.toolTip == title })
        #expect(button.image?.isTemplate == true)
        return button
    }

    let view = SelectionView(snapshot: snapshot, selectedRegion: region, markup: [annotation])
    view.onConfirm = { _, _ in Issue.record("钉住按钮触发了拷贝操作") }
    var pinnedRegion: CGRect?
    var pinnedMarkup: [Markup] = []
    view.onPin = {
        pinnedRegion = $0
        pinnedMarkup = $1
    }
    try pinButton(in: view, title: "钉住").performClick(nil)
    #expect(pinnedRegion == region)
    #expect(pinnedMarkup == [annotation])

    let savedRegion = try #require(pinnedRegion)
    let editor = SelectionView(snapshot: snapshot, selectedRegion: savedRegion,
                               markup: pinnedMarkup, pinnedToolbarBounds: view.bounds)
    let point = CGPoint(x: 50, y: 70)
    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
        let event = try #require(NSEvent.mouseEvent(with: type, location: editor.convert(point, to: nil),
                                                  modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                                  eventNumber: 0, clickCount: 1, pressure: 1))
        if type == .leftMouseDown { editor.mouseDown(with: event) } else { editor.mouseUp(with: event) }
    }
    let delete = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                             windowNumber: 0, context: nil, characters: "\u{7F}",
                                             charactersIgnoringModifiers: "\u{7F}", isARepeat: false, keyCode: 51))
    editor.keyDown(with: delete)
    editor.onPin = {
        pinnedRegion = $0
        pinnedMarkup = $1
    }
    try pinButton(in: editor, title: "保存并钉住").performClick(nil)
    #expect(pinnedRegion == region)
    #expect(pinnedMarkup.isEmpty)
}

@Test
@MainActor
func cancelledSaveRestoresTheEditorForAnotherSave() throws {
    let screen = try #require(NSScreen.main)
    let (_, _, snapshot) = try makeAnnotationCapture(tool: .line)
    let region = CGRect(x: 20, y: 30, width: 120, height: 80)
    let frame = CGRect(origin: screen.visibleFrame.origin, size: region.size)
    let line = Markup(tool: .line, color: .red, points: [region.origin, CGPoint(x: 100, y: 80)])
    let screenshot = SelectedScreenshot(snapshot: snapshot, region: region, markup: [line], screenRect: frame)
    let selection = AreaSelection()
    defer { selection.cancel() }
    var attempts: [SelectedScreenshot] = []
    let opened = selection.edit(screenshot, at: frame, on: screen, onCancel: {}) { capture, action in
        #expect(action == .savePNG)
        attempts.append(capture)
        return attempts.count == 2
    }
    try #require(opened)
    let panel = try #require(NSApp.windows.first { $0.isVisible && $0.contentView is SelectionView })
    let view = try #require(panel.contentView as? SelectionView)
    let toolbar = try #require(view.subviews.compactMap { $0 as? EditorToolbar }.first)
    toolbar.onSave?()
    #expect(selection.isActive)
    #expect(panel.isVisible)
    toolbar.onSave?()
    try #require(attempts.count == 2)
    #expect(attempts[0].markup.count == 1)
    #expect(attempts[1].markup == attempts[0].markup)
    #expect(attempts[1].region == attempts[0].region)
    #expect(!selection.isActive)
    #expect(!panel.isVisible)
}

@Test
@MainActor
func movedPinEditsInPlaceWithTheToolbarInsideItsCurrentDisplay() throws {
    let context = try #require(CGContext(data: nil, width: 1000, height: 800, bitsPerComponent: 8, bytesPerRow: 0,
                                        space: CGColorSpaceCreateDeviceRGB(),
                                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: 1000, height: 800))
    let snapshot = DisplaySnapshot(image: try #require(context.makeImage()), size: CGSize(width: 500, height: 400))
    let region = CGRect(x: 40, y: 30, width: 200, height: 100)
    let line = Markup(tool: .line, color: .red, points: [CGPoint(x: 50, y: 50), CGPoint(x: 100, y: 50)])
    let capture = SelectedScreenshot(snapshot: snapshot, region: region, markup: [line],
                                     screenRect: CGRect(x: 40, y: 270, width: 200, height: 100))
    let destination = CGRect(x: -870, y: 150, width: 820, height: 560)
    let draggedFrame = CGRect(x: -225, y: 165, width: 200, height: 100)
    let viewport = destination.union(draggedFrame)
    let moved = capture.positioned(at: draggedFrame, in: viewport)
    #expect(moved.region == CGRect(x: 645, y: 445, width: 200, height: 100))
    #expect(moved.markup == [line.offsetBy(dx: 605, dy: 415)])
    #expect(moved.snapshot.pixelRect(for: moved.region) == snapshot.pixelRect(for: region))
    let toolbarBounds = CGRect(origin: .zero, size: destination.size)
    let editor = SelectionView(snapshot: moved.snapshot, selectedRegion: moved.region,
                               markup: moved.markup, pinnedToolbarBounds: toolbarBounds)
    let toolbar = try #require(editor.subviews.compactMap { $0 as? EditorToolbar }.first)
    #expect(toolbarBounds.contains(toolbar.frame))
    #expect(toolbar.frame.maxY == moved.region.minY - 10)
    toolbar.onTool?(.line)
    #expect(toolbarBounds.contains(toolbar.frame))
    #expect(toolbar.frame.maxY == moved.region.minY - 10)
    let bitmap = try renderPreview(of: editor)
    #expect(try #require(bitmap.colorAt(x: 600, y: 475)).alphaComponent == 0)
    #expect(try #require(bitmap.colorAt(x: 730, y: 490)).blueComponent > 0.95)
    #expect(try #require(bitmap.colorAt(x: 680, y: 465)).redComponent > 0.8)
}

@Test
@MainActor
func pinnedScreenshotMenuUsesCurrentImageAndEditsKeepTheDraggedPosition() throws {
    _ = NSApplication.shared
    let context = try #require(CGContext(data: nil, width: 400, height: 400, bitsPerComponent: 8, bytesPerRow: 0,
                                        space: CGColorSpaceCreateDeviceRGB(),
                                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    let snapshot = DisplaySnapshot(image: try #require(context.makeImage()), size: CGSize(width: 200, height: 200))
    let region = CGRect(x: 20, y: 40, width: 90, height: 60)
    let screenshot = SelectedScreenshot(snapshot: snapshot, region: region, markup: [],
                                        screenRect: CGRect(x: 60, y: 80, width: 90, height: 60))
    let pin = PinnedScreenshot(screenshot: screenshot, image: try screenshot.export())
    #expect(pin.frame == screenshot.screenRect)
    #expect(pin.level == .floating)
    #expect(!pin.hidesOnDeactivate)
    let imageView = try #require(pin.contentView as? NSImageView)
    let menu = try #require(imageView.menu)
    #expect(menu.items.map(\.title) == ["编辑", "拷贝", "保存为 PNG 图片…", "关闭"])

    var editing = false
    var savedImage: CGImage?
    var copiedImage: CGImage?
    var closed = false
    pin.onEdit = { editing = true }
    pin.onSave = { savedImage = $0 }
    pin.onCopy = { copiedImage = $0 }
    pin.onClose = { closed = true }
    func choose(_ title: String) throws {
        let item = try #require(menu.item(withTitle: title))
        let action = try #require(item.action)
        #expect(NSApp.sendAction(action, to: item.target, from: item))
    }
    try choose("编辑")
    #expect(editing)
    try choose("拷贝")
    #expect(copiedImage?.width == 180)
    #expect(copiedImage?.height == 120)

    pin.setFrameOrigin(CGPoint(x: 150, y: 160))
    let edited = SelectedScreenshot(snapshot: snapshot, region: CGRect(x: 20, y: 40, width: 80, height: 50),
                                    markup: [], screenRect: CGRect(x: 60, y: 80, width: 96, height: 60))
    pin.update(screenshot: edited, image: try edited.export())
    #expect(pin.frame == CGRect(x: 150, y: 160, width: 96, height: 60))
    try choose("拷贝")
    #expect(copiedImage?.width == 160)
    #expect(copiedImage?.height == 100)
    try choose("保存为 PNG 图片…")
    #expect(savedImage?.width == 160)
    #expect(savedImage?.height == 100)
    try choose("关闭")
    #expect(closed)
}

@Test
@MainActor
func editingOverlappingShapesTargetsTheTopmostStrokeAndKeepsUndoOrder() throws {
    let (view, toolbar, snapshot) = try makeAnnotationCapture(tool: .rectangle)
    let start = CGPoint(x: 48, y: 60)
    let corner = CGPoint(x: 130, y: 115)
    try clickOrDrag(in: view, from: corner, to: start)
    toolbar.onTool?(.arrow)
    toolbar.onColor?(.blue)
    let end = CGPoint(x: 130, y: 60)
    try clickOrDrag(in: view, from: start, to: end)

    var region = CGRect.zero
    var annotations: [Markup] = []
    view.onConfirm = { confirmedRegion, markup in
        region = confirmedRegion
        annotations = markup
    }
    toolbar.onConfirm?()
    let original = annotations
    let originalRegion = region
    #expect(original.map(\.tool) == [.rectangle, .arrow])

    toolbar.onTool?(.select)
    try clickOrDrag(in: view, from: CGPoint(x: 70, y: 60), to: CGPoint(x: 95, y: 95))
    toolbar.onColor?(.green)
    let movedEnd = CGPoint(x: 155, y: 95)
    let resizedEnd = CGPoint(x: 190, y: 130)
    try clickOrDrag(in: view, from: movedEnd, to: resizedEnd)
    toolbar.onConfirm?()
    let edited = try #require(annotations.last)
    let movedStart = CGPoint(x: 73, y: 95)
    #expect(annotations.count == 2)
    #expect(annotations.first == original.first)
    #expect(edited.points == [movedStart, resizedEnd])
    #expect(edited.color == .green)
    #expect(region == originalRegion)

    let preview = try renderPreview(of: view)
    let handle = try #require(preview.colorAt(x: 193, y: 130))
    #expect(min(handle.redComponent, handle.greenComponent, handle.blueComponent) < 0.95)
    let exported = NSBitmapImageRep(cgImage: try snapshot.export(region: region, markup: annotations))
    let exportedPixel = try #require(exported.colorAt(x: 193 - Int(region.minX), y: 130 - Int(region.minY)))
    #expect(min(exportedPixel.redComponent, exportedPixel.greenComponent, exportedPixel.blueComponent) > 0.95)

    view.keyDown(with: try key("\u{7F}", code: 51))
    toolbar.onConfirm?()
    #expect(annotations.count == 1)
    #expect(annotations.first == original.first)
    view.keyDown(with: try key("z", code: 6, modifiers: .command))
    toolbar.onConfirm?()
    #expect(annotations.last == edited)
    toolbar.onUndo?()
    toolbar.onConfirm?()
    #expect(annotations.last?.points == [movedStart, movedEnd])
    toolbar.onUndo?()
    toolbar.onConfirm?()
    #expect(annotations.last?.color == .blue)
    toolbar.onUndo?()
    toolbar.onConfirm?()
    #expect(annotations == original)

    let edge = CGPoint(x: corner.x, y: 95)
    try clickOrDrag(in: view, from: edge, to: edge)
    let resizedCorner = CGPoint(x: 160, y: 135)
    try clickOrDrag(in: view, from: corner, to: resizedCorner)
    toolbar.onConfirm?()
    #expect(annotations.first?.points == [resizedCorner, start])
    toolbar.onUndo?()

    let interior = CGPoint(x: 92, y: 90)
    #expect(view.cursor(at: interior) === NSCursor.arrow)
    try clickOrDrag(in: view, from: interior, to: CGPoint(x: 100, y: 90))
    #expect(toolbar.bounds.height > (toolbar.subviews.first?.frame.height ?? 0))
    toolbar.onConfirm?()
    #expect(region == originalRegion)
    #expect(annotations.first?.points == [CGPoint(x: 138, y: 115), CGPoint(x: 56, y: 60)])
    #expect(annotations.last == original.last)

    let blank = CGPoint(x: 220, y: 160)
    #expect(view.cursor(at: blank) === NSCursor.openHand)
    #expect(view.cursor(at: CGPoint(x: originalRegion.minX - 2, y: blank.y)) === NSCursor.openHand)
    try clickOrDrag(in: view, from: blank, to: CGPoint(x: 240, y: 170))
    toolbar.onConfirm?()
    #expect(region == originalRegion.offsetBy(dx: 20, dy: 10))
    #expect(annotations.first?.points == [CGPoint(x: 158, y: 125), CGPoint(x: 76, y: 70)])
    #expect(annotations.last?.points == [CGPoint(x: 68, y: 70), CGPoint(x: 150, y: 70)])

    toolbar.onUndo?()
    toolbar.onUndo?()
    toolbar.onConfirm?()
    #expect(region == originalRegion)
    #expect(annotations == original)
}

@Test
@MainActor
func hoveringHighlightsOnlyTheHandleUnderThePointer() throws {
    let (view, toolbar, _) = try makeAnnotationCapture(tool: .arrow)
    let start = CGPoint(x: 60, y: 100)
    let end = CGPoint(x: 200, y: 100)
    let midpoint = CGPoint(x: 130, y: 100)
    try clickOrDrag(in: view, from: start, to: end)

    func handleBrightness(_ point: CGPoint) throws -> CGFloat {
        let preview = try renderPreview(of: view)
        let pixel = try #require(preview.colorAt(x: Int(point.x), y: Int(point.y)))
        return min(pixel.redComponent, pixel.greenComponent, pixel.blueComponent)
    }

    view.updatePointer(at: midpoint)
    #expect(view.cursor(at: midpoint) === NSCursor.openHand)
    #expect(try handleBrightness(midpoint) < 0.95)
    #expect(try handleBrightness(start) > 0.95)
    view.updatePointer(at: start)
    #expect(try handleBrightness(start) < 0.95)
    #expect(try handleBrightness(midpoint) > 0.95)

    let mouseDown = try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: view.convert(start, to: nil),
                                                  modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                                  eventNumber: 0, clickCount: 1, pressure: 1))
    let mouseUp = try #require(NSEvent.mouseEvent(with: .leftMouseUp, location: view.convert(start, to: nil),
                                                modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                                eventNumber: 0, clickCount: 1, pressure: 0))
    view.mouseDown(with: mouseDown)
    #expect(view.cursor(at: start) === NSCursor.closedHand)
    view.mouseUp(with: mouseUp)
    #expect(view.cursor(at: start) === NSCursor.openHand)
    view.updatePointer(at: nil)
    #expect(try handleBrightness(start) > 0.95)

    toolbar.onTool?(.select)
    let regionHandle = CGPoint(x: 190, y: 34)
    view.updatePointer(at: regionHandle)
    #expect(view.cursor(at: regionHandle) !== NSCursor.openHand)
    #expect(try handleBrightness(regionHandle) < 0.95)
    view.updatePointer(at: CGPoint(x: 290, y: 160))
    #expect(try handleBrightness(regionHandle) > 0.95)
}

@Test
@MainActor
func arrowHandlesEditBothEndpointsAndTheCurveImmediatelyAfterDrawing() throws {
    let (view, toolbar, snapshot) = try makeAnnotationCapture(tool: .arrow)
    let start = CGPoint(x: 60, y: 85)
    let end = CGPoint(x: 240, y: 85)
    let midpoint = CGPoint(x: 150, y: 85)
    let bend = CGPoint(x: 150, y: 145)
    var region = CGRect.zero
    var annotations: [Markup] = []
    view.onConfirm = { confirmedRegion, markup in
        region = confirmedRegion
        annotations = markup
    }

    try clickOrDrag(in: view, from: start, to: end)
    for point in [start, midpoint, end] {
        #expect(view.cursor(at: point) === NSCursor.openHand)
    }
    try clickOrDrag(in: view, from: midpoint, to: bend)
    toolbar.onConfirm?()
    let curved = try #require(annotations.first)
    #expect(annotations.count == 1)
    #expect(curved.points == [start, end])
    #expect(curved.arrowBendPoint == bend)
    #expect(curved.hitTest(bend) == .content)
    #expect(curved.hitTest(midpoint) == nil)
    #expect(view.cursor(at: bend) === NSCursor.openHand)
    let preview = try renderPreview(of: view)
    #expect(try #require(preview.colorAt(x: 105, y: 130)).greenComponent < 0.7)
    #expect(try #require(preview.colorAt(x: 150, y: 85)).greenComponent > 0.95)

    let exported = NSBitmapImageRep(cgImage: try snapshot.export(region: region, markup: annotations))
    let cropX = Int(region.minX)
    let cropY = Int(region.minY)
    #expect(try #require(exported.colorAt(x: 150 - cropX, y: 145 - cropY)).greenComponent < 0.4)
    #expect(try #require(exported.colorAt(x: 239 - cropX, y: 97 - cropY)).greenComponent < 0.4)
    #expect(try #require(exported.colorAt(x: 150 - cropX, y: 148 - cropY)).greenComponent > 0.95)

    let newStart = CGPoint(x: 80, y: 70)
    let newEnd = CGPoint(x: 260, y: 100)
    try clickOrDrag(in: view, from: start, to: newStart)
    try clickOrDrag(in: view, from: end, to: newEnd)
    toolbar.onConfirm?()
    #expect(annotations.first?.points == [newStart, newEnd])
    #expect(annotations.first?.arrowBendPoint == bend)
    #expect(annotations.first?.hitTest(bend) == .content)

    toolbar.onUndo?()
    toolbar.onConfirm?()
    #expect(annotations.first?.points == [newStart, end])
    toolbar.onUndo?()
    toolbar.onConfirm?()
    #expect(annotations == [curved])
    toolbar.onUndo?()
    toolbar.onConfirm?()
    #expect(annotations.first?.arrowBendPoint == nil)
    #expect(view.cursor(at: midpoint) === NSCursor.openHand)

    try clickOrDrag(in: view, from: midpoint, to: bend)
    toolbar.onTool?(.select)
    let grab = CGPoint(x: 105, y: 130)
    try clickOrDrag(in: view, from: grab, to: CGPoint(x: 115, y: 140))
    toolbar.onConfirm?()
    #expect(annotations == [curved.offsetBy(dx: 10, dy: 10)])
    #expect(annotations.first?.arrowBendPoint == CGPoint(x: 160, y: 155))
}

@Test
@MainActor
func closedShapesCanBeSelectedFromTheirInteriorsAndStrokes() {
    let bounds = [CGPoint(x: 20, y: 20), CGPoint(x: 110, y: 110)]
    let rectangle = Markup(tool: .rectangle, color: .red, points: bounds)
    let ellipse = Markup(tool: .ellipse, color: .red, points: bounds)
    #expect(rectangle.hitTest(CGPoint(x: 65, y: 24)) == .content)
    #expect(rectangle.hitTest(CGPoint(x: 65, y: 65)) == .interior)
    #expect(ellipse.hitTest(CGPoint(x: 65, y: 20)) == .content)
    #expect(ellipse.hitTest(CGPoint(x: 65, y: 65)) == .interior)
    #expect(ellipse.hitTest(bounds[0]) == nil)

    let pen = Markup(tool: .pen, color: .red, points: [
        CGPoint(x: 20, y: 30), CGPoint(x: 40, y: 10), CGPoint(x: 60, y: 30)
    ])
    #expect(pen.hitTest(CGPoint(x: 40, y: 9)) == .content)
    #expect(pen.hitTest(CGPoint(x: 40, y: 25)) == nil)

    let arrow = Markup(tool: .arrow, color: .red, points: [CGPoint(x: 20, y: 50), CGPoint(x: 90, y: 50)])
    #expect(arrow.hitTest(CGPoint(x: 77, y: 58)) == .content)
}

@Test
@MainActor
func draggingAMarkToTheCropEdgeKeepsTheStrokeReachable() {
    let bounds = CGRect(x: 10, y: 10, width: 100, height: 80)
    let line = Markup(tool: .line, color: .red, points: [CGPoint(x: 30, y: 50), CGPoint(x: 65, y: 50)])
    let grabPoint = CGPoint(x: 46, y: 55)
    let moved = line.moved(from: grabPoint, to: CGPoint(x: 46, y: -10), within: bounds)
    #expect(moved.drawingBounds.minY == bounds.minY)
    #expect(moved.hitTest(CGPoint(x: 46, y: 12)) == .content)

    let clipped = Markup(tool: .line, color: .red, points: [CGPoint(x: 4, y: 50), CGPoint(x: 65, y: 50)])
    let nudged = clipped.moved(from: grabPoint, to: CGPoint(x: 47, y: 55), within: bounds)
    #expect(nudged.points.first == CGPoint(x: 5, y: 50))
}

@Test
@MainActor
func scrollingResizesTheBrushCursorAndEachNewStroke() throws {
    let (view, toolbar, snapshot) = try makeAnnotationCapture(tool: .pen)
    let start = CGPoint(x: 60, y: 80)
    let defaultCursor = view.cursor(at: start)
    #expect(defaultCursor !== NSCursor.crosshair)
    try scrollVertically(16, in: view)
    let wideCursor = view.cursor(at: start)
    #expect(wideCursor.image.size.width > defaultCursor.image.size.width)
    #expect(wideCursor.hotSpot == CGPoint(x: wideCursor.image.size.width / 2, y: wideCursor.image.size.height / 2))
    try clickOrDrag(in: view, from: start, to: CGPoint(x: 170, y: start.y))

    try scrollVertically(-100, in: view)
    let fineCursor = view.cursor(at: start)
    #expect(fineCursor.image.size.width < wideCursor.image.size.width)
    try clickOrDrag(in: view, from: CGPoint(x: 60, y: 125), to: CGPoint(x: 170, y: 125))
    toolbar.onTool?(.line)
    #expect(view.cursor(at: start).image.size == defaultCursor.image.size)
    try clickOrDrag(in: view, from: CGPoint(x: 60, y: 170), to: CGPoint(x: 170, y: 170))

    var annotations: [Markup] = []
    var region = CGRect.zero
    view.onConfirm = { rect, markup in
        region = rect
        annotations = markup
    }
    toolbar.onConfirm?()
    #expect(annotations.map(\.lineWidth) == [19, 1, Markup.defaultLineWidth])
    let wideStroke = try #require(annotations.first)
    #expect(wideStroke.hitTest(CGPoint(x: 110, y: 94)) == .content)
    #expect(wideStroke.hitTest(CGPoint(x: 110, y: 98)) == nil)

    let cursorData = try #require(wideCursor.image.tiffRepresentation)
    let ring = try #require(NSBitmapImageRep(data: cursorData))
    let centerX = ring.pixelsWide / 2
    let centerY = ring.pixelsHigh / 2
    let radius = Int(wideStroke.lineWidth / 2 * CGFloat(ring.pixelsWide) / wideCursor.image.size.width)
    #expect(try #require(ring.colorAt(x: centerX, y: centerY)).alphaComponent < 0.1)
    #expect(try #require(ring.colorAt(x: centerX + radius, y: centerY)).alphaComponent > 0.7)

    let preview = try renderPreview(of: view)
    #expect(try #require(preview.colorAt(x: 110, y: 87)).greenComponent < 0.3)
    #expect(try #require(preview.colorAt(x: 110, y: 132)).greenComponent > 0.95)
    let exported = NSBitmapImageRep(cgImage: try snapshot.export(region: region, markup: annotations))
    #expect(try #require(exported.colorAt(x: 110 - Int(region.minX), y: 87 - Int(region.minY))).greenComponent < 0.3)
}

@Test
@MainActor
func scrollingUpdatesEveryShapeToolAndTheStrokeInProgress() throws {
    let (view, toolbar, _) = try makeAnnotationCapture(tool: .line)
    let start = CGPoint(x: 62, y: 92)
    let end = CGPoint(x: 244, y: 148)
    let widths: [(EditorTool, Int32)] = [(.line, 8), (.rectangle, 10), (.ellipse, 12), (.arrow, 14)]
    for (tool, delta) in widths {
        toolbar.onTool?(tool)
        let before = view.cursor(at: start).image.size.width
        try scrollVertically(delta, in: view)
        #expect(view.cursor(at: start).image.size.width > before)
        try clickOrDrag(in: view, from: start, to: end)
    }

    toolbar.onTool?(.rectangle)
    try clickOrDrag(in: view, from: start, to: end)
    toolbar.onTool?(.arrow)
    let arrowTip = CGPoint(x: end.x, y: start.y)
    func mouse(_ type: NSEvent.EventType, at point: CGPoint) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil), modifierFlags: [],
                                       timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0,
                                       clickCount: 1, pressure: 1))
    }
    view.mouseDown(with: try mouse(.leftMouseDown, at: start))
    view.mouseDragged(with: try mouse(.leftMouseDragged, at: arrowTip))
    let preview = try #require(view.subviews.compactMap { $0 as? SelectionPreview }.first)
    let initialArrow = try #require(preview.markupForDisplay?().draft)
    #expect(initialArrow.lineWidth == 17)
    try scrollVertically(2, in: view)
    let thickerArrow = try #require(preview.markupForDisplay?().draft)
    #expect(thickerArrow.lineWidth == 19)
    #expect(thickerArrow.drawingBounds.height - thickerArrow.lineWidth >
            initialArrow.drawingBounds.height - initialArrow.lineWidth)
    view.mouseUp(with: try mouse(.leftMouseUp, at: arrowTip))

    var annotations: [Markup] = []
    view.onConfirm = { _, markup in annotations = markup }
    toolbar.onConfirm?()
    #expect(annotations.map(\.tool) == [.line, .rectangle, .ellipse, .arrow, .rectangle, .arrow])
    #expect(annotations.map(\.lineWidth) == [11, 13, 15, 17, 13, 19])
}

@MainActor
private func scrollVertically(_ delta: Int32, in view: SelectionView) throws {
    let event = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1,
                                     wheel1: delta, wheel2: 0, wheel3: 0))
    view.scrollWheel(with: try #require(NSEvent(cgEvent: event)))
}

@MainActor
private func resolutionText(in preview: SelectionPreview) -> String? {
    let children = preview.layer?.sublayers?.flatMap { $0.sublayers ?? [] } ?? []
    let layer = children.compactMap { $0 as? CATextLayer }.first
    return (layer?.string as? NSAttributedString)?.string
}

@MainActor
private func makeWindowSelectionView(windows: [WindowSelection.Target]) throws -> (SelectionView, EditorToolbar, SelectionPreview) {
    let context = try #require(CGContext(data: nil, width: 380, height: 310, bitsPerComponent: 8, bytesPerRow: 0,
                                        space: CGColorSpaceCreateDeviceRGB(),
                                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.setFillColor(CGColor.white)
    context.fill(CGRect(x: 0, y: 0, width: 380, height: 310))
    let snapshot = DisplaySnapshot(image: try #require(context.makeImage()), size: CGSize(width: 380, height: 310),
                                   windows: windows)
    let view = SelectionView(snapshot: snapshot)
    let toolbar = try #require(view.subviews.compactMap { $0 as? EditorToolbar }.first)
    let preview = try #require(view.subviews.compactMap { $0 as? SelectionPreview }.first)
    return (view, toolbar, preview)
}

@MainActor
private func renderPreview(of view: SelectionView) throws -> NSBitmapImageRep {
    let layer = try #require(view.subviews.compactMap { $0 as? SelectionPreview }.first?.layer)
    let context = try #require(CGContext(data: nil, width: Int(view.bounds.width), height: Int(view.bounds.height),
                                        bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    func display(_ layer: CALayer) {
        layer.displayIfNeeded()
        layer.sublayers?.forEach { display($0) }
    }
    display(layer)
    layer.render(in: context)
    return NSBitmapImageRep(cgImage: try #require(context.makeImage()))
}
