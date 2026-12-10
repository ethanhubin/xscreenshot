import AppKit

@MainActor
final class PinnedScreenshot: NSPanel {
    var onEdit: (() -> Void)?
    var onSave: ((CGImage) -> Void)?
    var onCopy: ((CGImage) -> Void)?
    var onClose: (() -> Void)?

    private(set) var screenshot: SelectedScreenshot
    private var renderedImage: CGImage
    private let imageView = PinnedImageView()

    init(screenshot: SelectedScreenshot, image: CGImage) {
        self.screenshot = screenshot
        renderedImage = image
        super.init(contentRect: screenshot.screenRect, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        level = .floating
        isFloatingPanel = true
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

        imageView.imageScaling = .scaleAxesIndependently
        imageView.setAccessibilityLabel("钉住的截图")
        let menu = NSMenu()
        for (title, action) in [("编辑", #selector(editImage)), ("拷贝", #selector(copyImage)),
                                ("保存为 PNG 图片…", #selector(saveImage)), ("关闭", #selector(closeImage))] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }
        imageView.menu = menu
        contentView = imageView
        showImage()
    }

    func update(screenshot: SelectedScreenshot, image: CGImage) {
        // Keep the top-left corner where the user dragged the pinned image.
        let size = screenshot.screenRect.size
        let updatedFrame = CGRect(x: frame.minX, y: frame.maxY - size.height, width: size.width, height: size.height)
        self.screenshot = screenshot
        renderedImage = image
        setFrame(updatedFrame, display: false)
        showImage()
    }

    private func showImage() {
        imageView.image = NSImage(cgImage: renderedImage, size: frame.size)
    }

    @objc private func saveImage() { onSave?(renderedImage) }
    @objc private func editImage() { onEdit?() }
    @objc private func copyImage() { onCopy?(renderedImage) }

    @objc private func closeImage() {
        close()
        onClose?()
    }
}

private final class PinnedImageView: NSImageView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control), let menu {
            NSMenu.popUpContextMenu(menu, with: event, for: self)
            return
        }
        window?.performDrag(with: event)
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
    }
}
