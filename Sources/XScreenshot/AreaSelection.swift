import AppKit

struct SelectedScreenshot {
    let snapshot: DisplaySnapshot
    let region: CGRect
    let markup: [Markup]
    let screenRect: CGRect

    func positioned(at frame: CGRect, in viewport: CGRect) -> SelectedScreenshot {
        let dx = frame.minX - viewport.minX - region.minX
        let dy = viewport.maxY - frame.maxY - region.minY
        let snapshot = DisplaySnapshot(image: self.snapshot.image, size: viewport.size,
                                       imageFrame: self.snapshot.imageBounds.offsetBy(dx: dx, dy: dy))
        return SelectedScreenshot(snapshot: snapshot, region: region.offsetBy(dx: dx, dy: dy),
                                  markup: markup.map { $0.offsetBy(dx: dx, dy: dy) }, screenRect: frame)
    }

    @MainActor
    func export() throws -> CGImage {
        try snapshot.export(region: region, markup: markup)
    }
}

@MainActor
final class AreaSelection {
    enum Action {
        case copy, pin, savePNG
    }

    private var panels: [SelectionPanel] = []
    private weak var hoverSource: SelectionPanel?
    private var onCancel: (() -> Void)?

    var isActive: Bool { !panels.isEmpty }

    static func displaySizes() -> [CGDirectDisplayID: CGSize] {
        var sizes: [CGDirectDisplayID: CGSize] = [:]
        for screen in NSScreen.screens {
            if let id = screen.captureDisplayID { sizes[id] = screen.frame.size }
        }
        return sizes
    }

    func begin(snapshots: [CGDirectDisplayID: DisplaySnapshot],
               onFailure: @escaping (Error) -> Void,
               onComplete: @escaping (SelectedScreenshot, Action) -> Bool) {
        let displays = NSScreen.screens.compactMap { screen -> (NSScreen, ScreenCapture.CapturedDisplay)? in
            guard let id = screen.captureDisplayID, let snapshot = snapshots[id] else { return nil }
            return (screen, ScreenCapture.CapturedDisplay(frame: CGDisplayBounds(id), snapshot: snapshot))
        }
        let captures = displays.map { $0.1 }
        for (screen, display) in displays {
            let panel = SelectionPanel(frame: screen.frame)

            let view = SelectionView(snapshot: display.snapshot)
            connect(view, to: display.snapshot, on: panel, onComplete: onComplete)
            view.onRegionSelected = { [weak self, weak panel] in
                self?.lockOtherPanels(than: panel)
            }
            view.onWindowHovered = { [weak self, weak panel] frame in
                guard let self, let panel, frame != nil || hoverSource === panel else { return }
                hoverSource = frame == nil ? nil : panel
                for other in panels {
                    (other.contentView as? SelectionView)?.mirrorWindow(other === panel ? nil : frame)
                }
            }
            view.onWindowSelected = { [weak self, weak panel] target in
                guard let self, let panel else { return false }
                do {
                    guard let snapshot = try ScreenCapture.stitchedWindow(target.frame, from: captures, on: display)
                    else { return false }
                    let editor = SelectionView(snapshot: snapshot, selectedRegion: snapshot.imageBounds)
                    connect(editor, to: snapshot, on: panel, onComplete: onComplete)
                    lockOtherPanels(than: panel)
                    panel.contentView = editor
                    panel.makeFirstResponder(editor)
                    editor.updatePointer(at: editor.convert(panel.mouseLocationOutsideOfEventStream, from: nil))
                    return true
                } catch {
                    cancel()
                    onFailure(error)
                    return true
                }
            }
            panel.contentView = view
            panel.makeFirstResponder(view)
            panels.append(panel)
            panel.orderFrontRegardless()
        }

        let pointer = NSEvent.mouseLocation
        let panel = panels.first { $0.frame.contains(pointer) } ?? panels.first
        panel?.makeKeyAndOrderFront(nil)
        if let panel, let view = panel.contentView as? SelectionView {
            view.updatePointer(at: view.convert(panel.convertPoint(fromScreen: pointer), from: nil))
        }
    }

    func edit(_ screenshot: SelectedScreenshot, at pinFrame: CGRect, on pinScreen: NSScreen?,
              onCancel: @escaping () -> Void,
              onComplete: @escaping (SelectedScreenshot, Action) -> Bool) -> Bool {
        guard !isActive, let screen = pinScreen ?? NSScreen.main else { return false }
        let visible = screen.visibleFrame
        let viewport = visible.union(pinFrame.insetBy(dx: -6, dy: -6))
        let toolbarBounds = CGRect(x: visible.minX - viewport.minX, y: viewport.maxY - visible.maxY,
                                   width: visible.width, height: visible.height)
        let screenshot = screenshot.positioned(at: pinFrame, in: viewport)
        self.onCancel = onCancel
        let panel = SelectionPanel(frame: viewport, editingPin: true)
        let view = SelectionView(snapshot: screenshot.snapshot, selectedRegion: screenshot.region,
                                 markup: screenshot.markup, pinnedToolbarBounds: toolbarBounds)
        connect(view, to: screenshot.snapshot, on: panel, onComplete: onComplete)
        panel.contentView = view
        panel.makeFirstResponder(view)
        panels.append(panel)
        panel.makeKeyAndOrderFront(nil)
        view.updatePointer(at: view.convert(panel.mouseLocationOutsideOfEventStream, from: nil))
        return true
    }

    func cancel() {
        let restore = onCancel
        dismiss()
        restore?()
    }

    private func dismiss() {
        for panel in panels {
            (panel.contentView as? SelectionView)?.stopDragUpdates()
            panel.orderOut(nil)
        }
        panels.removeAll()
        hoverSource = nil
        onCancel = nil
    }

    private func lockOtherPanels(than panel: SelectionPanel?) {
        for other in panels where other !== panel {
            other.allowsEditing = false
            (other.contentView as? SelectionView)?.allowsEditing = false
        }
    }

    private func connect(_ view: SelectionView, to snapshot: DisplaySnapshot, on panel: SelectionPanel,
                         onComplete: @escaping (SelectedScreenshot, Action) -> Bool) {
        view.onCancel = { [weak self] in self?.cancel() }
        let complete: (CGRect, [Markup], Action) -> Void = { [weak self, weak view, weak panel] region, markup, action in
            guard let self, let view, let panel else { return }
            let frame = panel.convertToScreen(view.convert(region, to: nil))
            let screenshot = SelectedScreenshot(snapshot: snapshot, region: region, markup: markup,
                                                screenRect: frame)
            for overlay in panels { overlay.orderOut(nil) }
            let finished = onComplete(screenshot, action)
            guard panels.contains(panel) else { return }
            if finished {
                dismiss()
            } else {
                for overlay in panels { overlay.orderFrontRegardless() }
                panel.makeKeyAndOrderFront(nil)
                panel.makeFirstResponder(view)
            }
        }
        view.onConfirm = { region, markup in complete(region, markup, .copy) }
        view.onSave = { region, markup in complete(region, markup, .savePNG) }
        view.onPin = { region, markup in complete(region, markup, .pin) }
    }
}

private extension NSScreen {
    var captureDisplayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
}

private final class SelectionPanel: NSPanel {
    var allowsEditing = true
    override var canBecomeKey: Bool { allowsEditing }

    init(frame: CGRect, editingPin: Bool = false) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        setFrame(frame, display: false)
        level = editingPin ? .floating : .screenSaver
        backgroundColor = editingPin ? .clear : .black
        isOpaque = !editingPin
        hasShadow = false
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = false
        acceptsMouseMovedEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}
