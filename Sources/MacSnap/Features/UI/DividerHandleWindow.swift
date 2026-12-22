import Cocoa

/// Floating panel that serves as the interactive resize divider between two paired windows.
/// Supports vertical orientation (⬌) for side-by-side windows and horizontal (⬍) for stacked windows on portrait displays.
@MainActor
public final class DividerHandleWindow: NSPanel {
    public var onDividerDragStarted: (() -> Void)?
    public var onDividerDragged: ((CGFloat) -> Void)?
    public var onDividerReleased: (() -> Void)?
    public var validatePair: (() -> Bool)?
    public var onInvalidPairDetected: (() -> Void)?
    public var isOccludedAtPoint: ((CGPoint) -> Bool)?

    private let customView: DividerCustomView

    public init() {
        self.customView = DividerCustomView()
        super.init(
            contentRect: .zero,
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )

        self.isOpaque = false
        self.backgroundColor = .clear
        self.level = .screenSaver
        self.hasShadow = false
        self.acceptsMouseMovedEvents = true
        self.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]

        customView.dividerWindow = self
        self.contentView = customView
    }

    /// Indicates whether the user is actively dragging this divider.
    public var isDragging: Bool {
        customView.isDragging
    }

    public override func orderOut(_ sender: Any?) {
        self.ignoresMouseEvents = true
        customView.alphaValue = 0.0
        customView.isDragging = false
        super.orderOut(sender)
    }

    /// Immediately suppresses visibility and interactions without destroying pairing state.
    public func hideDividerImmediately() {
        self.ignoresMouseEvents = true
        customView.hideImmediately()
    }

    /// Restores mouse event delivery when a paired window becomes active again.
    public func restoreMouseInteraction() {
        self.ignoresMouseEvents = false
    }

    /// Updates the divider based on a `PairedSplit` instance.
    public func update(for pair: PairedSplit) {
        self.ignoresMouseEvents = false
        let orientationChanged = customView.orientation != pair.orientation
        customView.orientation = pair.orientation
        let newFrame = pair.dividerFrame
        if self.frame.size == newFrame.size {
            if self.frame.origin != newFrame.origin {
                self.setFrameOrigin(newFrame.origin)
            }
            if orientationChanged {
                customView.needsDisplay = true
            }
        } else {
            self.setFrame(newFrame, display: true)
            customView.needsDisplay = true
        }
        if !self.isVisible {
            self.orderFrontRegardless()
        }
    }

    /// Legacy method for horizontal compatibility.
    public func updatePosition(dividerX: CGFloat, visibleFrame: CGRect) {
        self.ignoresMouseEvents = false
        let handleWidth: CGFloat = 24.0
        let newFrame = CGRect(
            x: dividerX - (handleWidth / 2.0),
            y: visibleFrame.origin.y,
            width: handleWidth,
            height: visibleFrame.height
        )
        customView.orientation = .horizontal
        if self.frame.size == newFrame.size {
            if self.frame.origin != newFrame.origin {
                self.setFrameOrigin(newFrame.origin)
            }
        } else {
            self.setFrame(newFrame, display: true)
        }
        if !self.isVisible {
            self.orderFrontRegardless()
        }
    }
}

/// View responsible for rendering the separator and capturing mouse drag events.
final class DividerCustomView: NSView {
    weak var dividerWindow: DividerHandleWindow?
    var orientation: SplitOrientation = .horizontal {
        didSet {
            guard orientation != oldValue else { return }
            window?.invalidateCursorRects(for: self)
            needsLayout = true
            needsDisplay = true
        }
    }

    private var isHovered = false
    private let grip = DividerGripView()
    private lazy var handle = FloatingControlMaterial.makeView(content: grip, cornerRadius: 7)
    var isDragging = false {
        didSet {
            guard isDragging != oldValue else { return }
            grip.isDragging = isDragging
            needsDisplay = true
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        alphaValue = 0.0 // Hidden by default to keep the desktop clean
        setupHandle()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        wantsLayer = true
        alphaValue = 0.0
        setupHandle()
    }

    private func setupHandle() {
        addSubview(handle)
        let trackingArea = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        self.addTrackingArea(trackingArea)
    }

    func hideImmediately() {
        isHovered = false
        alphaValue = 0.0
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
    }

    // Allows the first click to be immediately captured only when unoccluded
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        return true
    }

    override var acceptsFirstResponder: Bool {
        return true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard validatePair() else { return nil }
        let screenPoint = window?.convertPoint(toScreen: point) ?? NSEvent.mouseLocation
        if let isOccluded = dividerWindow?.isOccludedAtPoint, isOccluded(screenPoint) {
            return nil
        }
        // The material and grip are decorative. The entire seam owns the drag.
        return super.hitTest(point) == nil ? nil : self
    }

    override func resetCursorRects() {
        guard validatePair() else {
            discardCursorRects()
            return
        }
        let mouseLocation = NSEvent.mouseLocation
        if let isOccluded = dividerWindow?.isOccludedAtPoint, isOccluded(mouseLocation) {
            self.discardCursorRects()
            return
        }
        let cursor: NSCursor = (orientation == .horizontal) ? .resizeLeftRight : .resizeUpDown
        self.addCursorRect(bounds, cursor: cursor)
    }

    private func validatePair() -> Bool {
        guard dividerWindow?.validatePair?() != false else {
            dividerWindow?.orderOut(nil)
            dividerWindow?.onInvalidPairDetected?()
            return false
        }
        return true
    }

    override func mouseEntered(with event: NSEvent) {
        guard validatePair() else { return }
        let mouseLocation = NSEvent.mouseLocation
        if let isOccluded = dividerWindow?.isOccludedAtPoint, isOccluded(mouseLocation) {
            self.alphaValue = 0.0
            isHovered = false
            needsDisplay = true
            return
        }

        isHovered = true
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.15
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            self.animator().alphaValue = 1.0
        }
        needsDisplay = true
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        guard validatePair() else { return }
        let mouseLocation = NSEvent.mouseLocation
        let isOccluded = dividerWindow?.isOccludedAtPoint?(mouseLocation) ?? false

        if isOccluded {
            if isHovered || alphaValue > 0.01 {
                isHovered = false
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.15
                    context.timingFunction = CAMediaTimingFunction(name: .easeIn)
                    self.animator().alphaValue = 0.0
                }
                window?.invalidateCursorRects(for: self)
            }
        } else {
            if !isHovered && !isDragging {
                isHovered = true
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.15
                    context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    self.animator().alphaValue = 1.0
                }
                window?.invalidateCursorRects(for: self)
            }
        }
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        if !isDragging {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.20
                context.timingFunction = CAMediaTimingFunction(name: .easeIn)
                self.animator().alphaValue = 0.0
            }
        }
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        isDragging = true
        self.alphaValue = 1.0
        needsDisplay = true
        dividerWindow?.onDividerDragStarted?()
    }

    override func mouseDragged(with event: NSEvent) {
        let mouseLoc = NSEvent.mouseLocation
        let coordinate: CGFloat = (orientation == .horizontal) ? mouseLoc.x : mouseLoc.y
        dividerWindow?.onDividerDragged?(coordinate)
    }

    override func mouseUp(with event: NSEvent) {
        isDragging = false
        let mouseLocation = NSEvent.mouseLocation
        let windowLoc = window?.convertPoint(fromScreen: mouseLocation) ?? .zero
        let localLoc = convert(windowLoc, from: nil)

        if bounds.contains(localLoc) {
            isHovered = true
            self.alphaValue = 1.0
        } else {
            isHovered = false
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.20
                context.timingFunction = CAMediaTimingFunction(name: .easeIn)
                self.animator().alphaValue = 0.0
            }
        }
        needsDisplay = true
        dividerWindow?.onDividerReleased?()
    }

    override func layout() {
        super.layout()
        let size = orientation == .horizontal ? CGSize(width: 14, height: 56) : CGSize(width: 56, height: 14)
        handle.frame = CGRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2,
                              width: size.width, height: size.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard isHovered || isDragging || alphaValue > 0.01 else { return }

        // Leave a gap behind the grip and stop short of the windows' rounded corners.
        let line = NSBezierPath()
        let sideBySide = orientation == .horizontal
        let length = sideBySide ? bounds.height : bounds.width
        guard length > 104 else { return }
        func point(_ offset: CGFloat) -> CGPoint {
            sideBySide ? CGPoint(x: bounds.midX, y: offset) : CGPoint(x: offset, y: bounds.midY)
        }
        line.move(to: point(20))
        line.line(to: point(length / 2 - 32))
        line.move(to: point(length / 2 + 32))
        line.line(to: point(length - 20))
        line.lineWidth = isDragging ? 2 : 1
        line.lineCapStyle = .round
        (isDragging ? NSColor.controlAccentColor : NSColor.secondaryLabelColor).setStroke()
        line.stroke()
    }
}

private final class DividerGripView: NSView {
    var isDragging = false {
        didSet { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let inset = bounds.width < bounds.height ? CGSize(width: 5.5, height: 15) : CGSize(width: 15, height: 5.5)
        let rect = bounds.insetBy(dx: inset.width, dy: inset.height)
        (isDragging ? NSColor.controlAccentColor : NSColor.labelColor).setFill()
        NSBezierPath(roundedRect: rect, xRadius: 1.5, yRadius: 1.5).fill()
    }
}
