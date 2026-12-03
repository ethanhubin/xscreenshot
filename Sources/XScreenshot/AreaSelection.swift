import AppKit

struct SelectedScreenshot {
    let snapshot: DisplaySnapshot
    let region: CGRect
    let markup: [Markup]
    let displayID: CGDirectDisplayID
    let screenRect: CGRect

    @MainActor
    func export() throws -> CGImage {
        try snapshot.export(region: region, markup: markup)
    }
}

@MainActor
final class AreaSelection {
    enum Action {
        case copy, pin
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
               onComplete: @escaping (SelectedScreenshot, Action) -> Void) {
        let displays = NSScreen.screens.compactMap { screen -> (NSScreen, CGDirectDisplayID, ScreenCapture.CapturedDisplay)? in
            guard let id = screen.captureDisplayID, let snapshot = snapshots[id] else { return nil }
            return (screen, id, ScreenCapture.CapturedDisplay(frame: CGDisplayBounds(id), snapshot: snapshot))
        }
        let captures = displays.map { $0.2 }
        for (screen, id, display) in displays {
            let panel = SelectionPanel(screen: screen)

            let view = SelectionView(snapshot: display.snapshot)
            connect(view, to: display.snapshot, on: panel, displayID: id, onComplete: onComplete)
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
                    connect(editor, to: snapshot, on: panel, displayID: id, onComplete: onComplete)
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

    func edit(_ screenshot: SelectedScreenshot, near fallbackScreen: NSScreen?,
              onCancel: @escaping () -> Void,
              onComplete: @escaping (SelectedScreenshot, Action) -> Void) -> Bool {
        guard !isActive,
              let screen = NSScreen.screens.first(where: { $0.captureDisplayID == screenshot.displayID })
                ?? fallbackScreen ?? NSScreen.main,
              let id = screen.captureDisplayID else { return false }
        self.onCancel = onCancel
        let panel = SelectionPanel(screen: screen)
        let view = SelectionView(snapshot: screenshot.snapshot, selectedRegion: screenshot.region,
                                 markup: screenshot.markup, editingPinnedScreenshot: true)
        connect(view, to: screenshot.snapshot, on: panel, displayID: id, onComplete: onComplete)
        panel.contentView = view
        // Keep the capture's coordinate system if the display size has changed.
        view.setBoundsSize(screenshot.snapshot.size)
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
                         displayID: CGDirectDisplayID,
                         onComplete: @escaping (SelectedScreenshot, Action) -> Void) {
        view.onCancel = { [weak self] in self?.cancel() }
        let complete: (CGRect, [Markup], Action) -> Void = { [weak self, weak view, weak panel] region, markup, action in
            guard let self, let view, let panel else { return }
            let frame = panel.convertToScreen(view.convert(region, to: nil))
            let screenshot = SelectedScreenshot(snapshot: snapshot, region: region, markup: markup,
                                                displayID: displayID, screenRect: frame)
            dismiss()
            onComplete(screenshot, action)
        }
        view.onConfirm = { region, markup in complete(region, markup, .copy) }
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

    init(screen: NSScreen) {
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        setFrame(screen.frame, display: false)
        level = .screenSaver
        backgroundColor = .black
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
