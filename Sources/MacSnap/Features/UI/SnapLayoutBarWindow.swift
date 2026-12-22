import Cocoa
import QuartzCore

/// Visual presentation states of the floating layout bar (Windows 11 Snap Flyout style).
public enum BarPresentationState: Equatable, Sendable {
    case hidden
    case pill
    case expanded
}

/// Floating layout bar (Windows 11 Snap Bar style) that unfurls
/// at the top of the screen when the user drags a window:
/// 1. Appears first as a compact, subtle pill (Pill Mode).
/// 2. Expands smoothly upon mouse hover, revealing layout cards.
@MainActor
public final class SnapLayoutBarWindow: NSPanel {
    private let barView = SnapLayoutBarView()
    public private(set) var presentationState: BarPresentationState = .hidden
    public private(set) var currentScreen: NSScreen?

    public init() {
        super.init(
            contentRect: .zero,
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )

        self.isOpaque = false
        self.backgroundColor = .clear
        // Higher level than PreviewOverlayWindow to ensure the layout bar is never obscured
        self.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 25)
        self.hasShadow = true
        self.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]

        self.contentView = barView
    }

    public func presentPill(on screen: NSScreen, animated: Bool = true) {
        show(.pill, on: screen, animated: animated)
    }

    public func expand(animated: Bool = true) {
        guard presentationState == .pill, let screen = currentScreen else { return }
        show(.expanded, on: screen, animated: animated)
    }

    public func collapseToPill(animated: Bool = true) {
        guard presentationState == .expanded, let screen = currentScreen else { return }
        show(.pill, on: screen, animated: animated)
    }

    public func present(on screen: NSScreen, animated: Bool = true) {
        show(.expanded, on: screen, animated: animated)
    }

    private func show(_ state: BarPresentationState, on screen: NSScreen, animated: Bool) {
        guard presentationState != state || currentScreen != screen else { return }
        currentScreen = screen
        presentationState = state
        barView.resetHover()
        barView.isPortrait = screen.isPortrait
        barView.presentationState = state

        let visible = screen.visibleFrame
        let compact = state == .pill
        let width: CGFloat = compact ? 220 : min(visible.width - 32, screen.isPortrait ? 500 : 680)
        let height: CGFloat = compact ? 24 : 94
        let target = CGRect(x: visible.midX - width / 2, y: visible.maxY - height - (compact ? 4 : 8),
                            width: width, height: height)

        guard animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            setFrame(target, display: true)
            barView.layoutSubtreeIfNeeded()
            alphaValue = 1
            if !isVisible { orderFrontRegardless() }
            invalidateShadow()
            return
        }

        if !isVisible {
            var start = target
            start.origin.y = visible.maxY + (compact ? 10 : 20)
            setFrame(start, display: true)
            barView.layoutSubtreeIfNeeded()
            alphaValue = 0
            orderFrontRegardless()
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = compact ? 0.18 : 0.20
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            self.animator().setFrame(target, display: true)
            // A new gesture may interrupt a dismissal while the panel is still visible.
            self.animator().alphaValue = 1
        }, completionHandler: { [weak self] in
            DispatchQueue.main.async { self?.invalidateShadow() }
        })
    }

    /// Dismisses the bar or pill with smooth animation.
    public func dismiss(animated: Bool = true) {
        guard presentationState != .hidden else { return }
        presentationState = .hidden
        currentScreen = nil
        barView.resetHover()

        if animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.15
                self.animator().alphaValue = 0.0
            }, completionHandler: { [weak self] in
                DispatchQueue.main.async {
                    guard let self = self, self.presentationState == .hidden else { return }
                    self.orderOut(nil)
                    self.barView.presentationState = .hidden
                }
            })
        } else {
            self.alphaValue = 0.0
            self.orderOut(nil)
            self.barView.presentationState = .hidden
        }
    }

    /// Orientation of layout cards.
    public var isPortrait: Bool {
        get { barView.isPortrait }
        set { barView.isPortrait = newValue }
    }

    /// Returns the ID of the slot currently under the cursor.
    public var currentlyHoveredSlotID: Int? {
        barView.currentlyHoveredSlotID
    }

    /// Returns the total number of configured slots in the modal.
    public var totalSlotsCount: Int {
        barView.totalSlotsCount
    }

    /// Returns the rect of a specific slot by index (in local view coordinates).
    public func slotRect(at index: Int) -> CGRect? {
        barView.slotRect(at: index)
    }

    /// Updates which slot is under the cursor and returns the corresponding `SnapZone`, if any.
    /// If currently in pill mode and cursor hovers over the pill, automatically expands.
    public func checkHover(at globalPoint: CGPoint) -> SnapZone? {
        guard presentationState != .hidden else { return nil }

        if presentationState == .pill {
            let hitArea = self.frame.insetBy(dx: -30, dy: -20)
            if hitArea.contains(globalPoint) {
                expand()
            }
            return nil
        }

        let windowPoint = self.convertPoint(fromScreen: globalPoint)
        let localPoint = self.contentView?.convert(windowPoint, from: nil) ?? .zero
        let zone = barView.updateHover(at: localPoint)
        return zone
    }
}

/// Hosts the layout diagrams and handles selection in panel coordinates.
final class SnapLayoutBarView: NSView {
    struct LayoutCard {
        let id: Int
        let rect: CGRect
    }

    struct LayoutSlot {
        let id: Int
        let cardId: Int
        let rect: CGRect
        let zone: SnapZone
    }

    var presentationState: BarPresentationState = .hidden {
        didSet {
            guard presentationState != oldValue else { return }
            FloatingControlMaterial.setCornerRadius(presentationState == .pill ? 12 : 20, on: material)
            pillSymbols.isHidden = presentationState != .pill
            rebuildSlots()
            canvasView.needsDisplay = true
        }
    }

    var isPortrait: Bool = false {
        didSet {
            guard isPortrait != oldValue else { return }
            resetHover()
            updatePillIcon()
            rebuildSlots()
            canvasView.needsDisplay = true
        }
    }

    private let pillIcon = NSImageView()
    private let pillSymbols = NSStackView()
    private lazy var material = FloatingControlMaterial.makeView(content: canvasView, cornerRadius: 20)
    private let canvasView = SnapBarCanvasView()
    private var cards: [LayoutCard] = []
    private var slots: [LayoutSlot] = []
    private var hoveredSlotID: Int?
    private var lastLayoutSize: CGSize = .zero
    private var lastLayoutState: BarPresentationState = .hidden
    private var lastLayoutPortrait: Bool = false

    var currentlyHoveredSlotID: Int? {
        hoveredSlotID
    }

    var totalSlotsCount: Int {
        slots.count
    }

    func slotRect(at index: Int) -> CGRect? {
        guard index >= 0 && index < slots.count else { return nil }
        return slots[index].rect
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupGlassBacking()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupGlassBacking()
    }

    private func setupGlassBacking() {
        addSubview(material)
        canvasView.onDraw = { [weak self] rect in
            self?.drawCanvas(in: rect)
        }

        updatePillIcon()
        pillIcon.symbolConfiguration = .init(pointSize: 14, weight: .medium)
        pillIcon.contentTintColor = .labelColor
        let chevron = NSImageView()
        chevron.image = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: nil)
        chevron.symbolConfiguration = .init(pointSize: 9, weight: .bold)
        chevron.contentTintColor = .secondaryLabelColor
        pillSymbols.spacing = 5
        pillSymbols.addArrangedSubview(pillIcon)
        pillSymbols.addArrangedSubview(chevron)
        pillSymbols.isHidden = true
        pillSymbols.translatesAutoresizingMaskIntoConstraints = false
        canvasView.addSubview(pillSymbols)
        NSLayoutConstraint.activate([
            pillSymbols.centerXAnchor.constraint(equalTo: canvasView.centerXAnchor),
            pillSymbols.centerYAnchor.constraint(equalTo: canvasView.centerYAnchor)
        ])
    }

    private func updatePillIcon() {
        pillIcon.image = NSImage(systemSymbolName: isPortrait ? "rectangle.split.1x2" : "rectangle.split.2x1",
                                 accessibilityDescription: "Window layouts")
    }

    override func layout() {
        super.layout()
        material.frame = bounds
        if bounds.size != lastLayoutSize || presentationState != lastLayoutState || isPortrait != lastLayoutPortrait {
            lastLayoutSize = bounds.size
            lastLayoutState = presentationState
            lastLayoutPortrait = isPortrait
            rebuildSlots()
            canvasView.needsDisplay = true
        }
    }

    func resetHover() {
        guard let oldID = hoveredSlotID else { return }
        hoveredSlotID = nil
        invalidateHoverChange(from: oldID, to: nil)
    }

    func updateHover(at point: CGPoint) -> SnapZone? {
        guard presentationState == .expanded else { return nil }

        for slot in slots {
            if slot.rect.contains(point) {
                if hoveredSlotID != slot.id {
                    let oldID = hoveredSlotID
                    hoveredSlotID = slot.id
                    invalidateHoverChange(from: oldID, to: slot.id)
                }
                return slot.zone
            }
        }

        if let oldID = hoveredSlotID {
            hoveredSlotID = nil
            invalidateHoverChange(from: oldID, to: nil)
        }
        return nil
    }

    private func slotDirtyRect(for slotID: Int?) -> CGRect? {
        guard let slotID else { return nil }
        let slot: LayoutSlot?
        if slotID >= 0 && slotID < slots.count && slots[slotID].id == slotID {
            slot = slots[slotID]
        } else {
            slot = slots.first(where: { $0.id == slotID })
        }
        return slot?.rect.insetBy(dx: -2.0, dy: -2.0)
    }

    private func invalidateHoverChange(from oldID: Int?, to newID: Int?) {
        let oldRect = slotDirtyRect(for: oldID)
        let newRect = slotDirtyRect(for: newID)
        switch (oldRect, newRect) {
        case let (o?, n?):
            canvasView.setNeedsDisplay(o.union(n))
        case let (o?, nil):
            canvasView.setNeedsDisplay(o)
        case let (nil, n?):
            canvasView.setNeedsDisplay(n)
        case (nil, nil):
            break
        }
    }

    func rebuildSlots() {
        cards.removeAll()
        slots.removeAll()
        let b = bounds
        guard b.width > 0 && b.height > 0 else { return }

        // If in pill mode, do not build cards
        guard presentationState == .expanded else { return }

        let cardHeight: CGFloat = 74.0

        if isPortrait {
            buildVerticalSlots(cardHeight: cardHeight, marginH: 16.0, gutter: 16.0)
        } else {
            buildHorizontalSlots(cardHeight: cardHeight, marginH: 16.0, gutter: 14.0)
        }
    }

    // MARK: - Cards for Landscape Screens (16:9 / Ultrawide)
    private func buildHorizontalSlots(cardHeight: CGFloat, marginH: CGFloat, gutter: CGFloat) {
        let cardCount: CGFloat = 6.0
        let availableW = bounds.width - (marginH * 2) - (gutter * (cardCount - 1))
        let cardW = max(20.0, availableW / cardCount)
        let cardH = cardHeight
        let startY = (bounds.height - cardH) / 2.0

        func addCard(index: Int) -> CGRect {
            let cX = marginH + CGFloat(index) * (cardW + gutter)
            let r = CGRect(x: cX, y: startY, width: cardW, height: cardH)
            cards.append(LayoutCard(id: index, rect: r))
            return r
        }

        func addSlot(cardId: Int, rect: CGRect, zone: SnapZone) {
            slots.append(LayoutSlot(id: slots.count, cardId: cardId, rect: rect, zone: zone))
        }

        // 1. Two Columns (50 / 50)
        let c0Rect = addCard(index: 0)
        let c0Inner = c0Rect.insetBy(dx: 4, dy: 4)
        let c0ColW = (c0Inner.width - 2.0) / 2.0
        addSlot(cardId: 0, rect: CGRect(x: c0Inner.minX, y: c0Inner.minY, width: c0ColW, height: c0Inner.height), zone: .leftHalf)
        addSlot(cardId: 0, rect: CGRect(x: c0Inner.minX + c0ColW + 2.0, y: c0Inner.minY, width: c0ColW, height: c0Inner.height), zone: .rightHalf)

        // 2. Three Columns (1/3 / 1/3 / 1/3)
        let c1Rect = addCard(index: 1)
        let c1Inner = c1Rect.insetBy(dx: 4, dy: 4)
        let c1ColW = (c1Inner.width - 4.0) / 3.0
        addSlot(cardId: 1, rect: CGRect(x: c1Inner.minX, y: c1Inner.minY, width: c1ColW, height: c1Inner.height), zone: .leftThird)
        addSlot(cardId: 1, rect: CGRect(x: c1Inner.minX + c1ColW + 2.0, y: c1Inner.minY, width: c1ColW, height: c1Inner.height), zone: .centerThird)
        addSlot(cardId: 1, rect: CGRect(x: c1Inner.minX + (c1ColW * 2) + 4.0, y: c1Inner.minY, width: c1ColW, height: c1Inner.height), zone: .rightThird)

        // 3. Asymmetric (2/3 + 1/3)
        let c2Rect = addCard(index: 2)
        let c2Inner = c2Rect.insetBy(dx: 4, dy: 4)
        let c2TwoThirdsW = (c2Inner.width - 2.0) * (2.0 / 3.0)
        let c2OneThirdW = (c2Inner.width - 2.0) - c2TwoThirdsW
        addSlot(cardId: 2, rect: CGRect(x: c2Inner.minX, y: c2Inner.minY, width: c2TwoThirdsW, height: c2Inner.height), zone: .leftTwoThirds)
        addSlot(cardId: 2, rect: CGRect(x: c2Inner.minX + c2TwoThirdsW + 2.0, y: c2Inner.minY, width: c2OneThirdW, height: c2Inner.height), zone: .rightOneThird)

        // 4. Inverted Asymmetric (1/3 + 2/3)
        let c3Rect = addCard(index: 3)
        let c3Inner = c3Rect.insetBy(dx: 4, dy: 4)
        let c3OneThirdW = (c3Inner.width - 2.0) * (1.0 / 3.0)
        let c3TwoThirdsW = (c3Inner.width - 2.0) - c3OneThirdW
        addSlot(cardId: 3, rect: CGRect(x: c3Inner.minX, y: c3Inner.minY, width: c3OneThirdW, height: c3Inner.height), zone: .leftOneThird)
        addSlot(cardId: 3, rect: CGRect(x: c3Inner.minX + c3OneThirdW + 2.0, y: c3Inner.minY, width: c3TwoThirdsW, height: c3Inner.height), zone: .rightTwoThirds)

        // 5. Four Quarters (2x2)
        let c4Rect = addCard(index: 4)
        let c4Inner = c4Rect.insetBy(dx: 4, dy: 4)
        let qW = (c4Inner.width - 2.0) / 2.0
        let qH = (c4Inner.height - 2.0) / 2.0
        addSlot(cardId: 4, rect: CGRect(x: c4Inner.minX, y: c4Inner.minY + qH + 2.0, width: qW, height: qH), zone: .topLeftQuarter)
        addSlot(cardId: 4, rect: CGRect(x: c4Inner.minX + qW + 2.0, y: c4Inner.minY + qH + 2.0, width: qW, height: qH), zone: .topRightQuarter)
        addSlot(cardId: 4, rect: CGRect(x: c4Inner.minX, y: c4Inner.minY, width: qW, height: qH), zone: .bottomLeftQuarter)
        addSlot(cardId: 4, rect: CGRect(x: c4Inner.minX + qW + 2.0, y: c4Inner.minY, width: qW, height: qH), zone: .bottomRightQuarter)

        // 6. Maximize
        let c5Rect = addCard(index: 5)
        let c5Inner = c5Rect.insetBy(dx: 4, dy: 4)
        addSlot(cardId: 5, rect: c5Inner, zone: .maximize)
    }

    // MARK: - Cards for Portrait Screens
    private func buildVerticalSlots(cardHeight: CGFloat, marginH: CGFloat, gutter: CGFloat) {
        let cardCount: CGFloat = 5.0
        let availableW = bounds.width - (marginH * 2) - (gutter * (cardCount - 1))
        let cardW = max(20.0, availableW / cardCount)
        let cardH = cardHeight
        let startY = (bounds.height - cardH) / 2.0

        func addCard(index: Int) -> CGRect {
            let cX = marginH + CGFloat(index) * (cardW + gutter)
            let r = CGRect(x: cX, y: startY, width: cardW, height: cardH)
            cards.append(LayoutCard(id: index, rect: r))
            return r
        }

        func addSlot(cardId: Int, rect: CGRect, zone: SnapZone) {
            slots.append(LayoutSlot(id: slots.count, cardId: cardId, rect: rect, zone: zone))
        }

        // 1. Vertical Halves (Top / Bottom)
        let c0Rect = addCard(index: 0)
        let c0Inner = c0Rect.insetBy(dx: 4, dy: 4)
        let halfH = (c0Inner.height - 2.0) / 2.0
        addSlot(cardId: 0, rect: CGRect(x: c0Inner.minX, y: c0Inner.minY + halfH + 2.0, width: c0Inner.width, height: halfH), zone: .topHalf)
        addSlot(cardId: 0, rect: CGRect(x: c0Inner.minX, y: c0Inner.minY, width: c0Inner.width, height: halfH), zone: .bottomHalf)

        // 2. Vertical Thirds (Top / Center / Bottom)
        let c1Rect = addCard(index: 1)
        let c1Inner = c1Rect.insetBy(dx: 4, dy: 4)
        let thirdH = (c1Inner.height - 4.0) / 3.0
        addSlot(cardId: 1, rect: CGRect(x: c1Inner.minX, y: c1Inner.minY + (thirdH * 2) + 4.0, width: c1Inner.width, height: thirdH), zone: .topThird)
        addSlot(cardId: 1, rect: CGRect(x: c1Inner.minX + c1Inner.width * 0 + 0, y: c1Inner.minY + thirdH + 2.0, width: c1Inner.width, height: thirdH), zone: .middleThird)
        addSlot(cardId: 1, rect: CGRect(x: c1Inner.minX, y: c1Inner.minY, width: c1Inner.width, height: thirdH), zone: .bottomThird)

        // 3. Two Thirds (2/3 Top + 1/3 Bottom)
        let c2Rect = addCard(index: 2)
        let c2Inner = c2Rect.insetBy(dx: 4, dy: 4)
        let twoThirdsH = (c2Inner.height - 2.0) * (2.0 / 3.0)
        let oneThirdH = (c2Inner.height - 2.0) - twoThirdsH
        addSlot(cardId: 2, rect: CGRect(x: c2Inner.minX, y: c2Inner.minY + oneThirdH + 2.0, width: c2Inner.width, height: twoThirdsH), zone: .topTwoThirds)
        addSlot(cardId: 2, rect: CGRect(x: c2Inner.minX, y: c2Inner.minY, width: c2Inner.width, height: oneThirdH), zone: .bottomThird)

        // 4. Inverted (1/3 Top + 2/3 Bottom)
        let c3Rect = addCard(index: 3)
        let c3Inner = c3Rect.insetBy(dx: 4, dy: 4)
        addSlot(cardId: 3, rect: CGRect(x: c3Inner.minX, y: c3Inner.minY + twoThirdsH + 2.0, width: c3Inner.width, height: oneThirdH), zone: .topThird)
        addSlot(cardId: 3, rect: CGRect(x: c3Inner.minX, y: c3Inner.minY, width: c3Inner.width, height: twoThirdsH), zone: .bottomTwoThirds)

        // 5. Maximize
        let c4Rect = addCard(index: 4)
        let c4Inner = c4Rect.insetBy(dx: 4, dy: 4)
        addSlot(cardId: 4, rect: c4Inner, zone: .maximize)
    }

    private func drawCanvas(in dirtyRect: NSRect) {
        guard presentationState == .expanded else { return }
        let highContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        let ink = NSColor.labelColor
        let accent = NSColor.controlAccentColor

        for card in cards where card.rect.insetBy(dx: -2, dy: -2).intersects(dirtyRect) {
            let outline = NSBezierPath(roundedRect: card.rect, xRadius: 10, yRadius: 10)
            ink.withAlphaComponent(highContrast ? 0.65 : 0.24).setStroke()
            outline.lineWidth = highContrast ? 1.5 : 1
            outline.stroke()
        }

        for slot in slots where slot.rect.insetBy(dx: -2, dy: -2).intersects(dirtyRect) {
            let selected = slot.id == hoveredSlotID
            let path = NSBezierPath(roundedRect: slot.rect, xRadius: 6, yRadius: 6)
            if selected {
                accent.withAlphaComponent(0.85).setFill()
                path.fill()
                // The heavier outline also identifies the target with a graphite accent.
                (highContrast ? ink : accent).setStroke()
                path.lineWidth = 2
                path.stroke()
            } else {
                ink.withAlphaComponent(highContrast ? 0.20 : 0.13).setFill()
                path.fill()
                if highContrast {
                    ink.withAlphaComponent(0.65).setStroke()
                    path.stroke()
                }
            }
        }
    }
}

final class SnapBarCanvasView: NSView {
    var onDraw: ((NSRect) -> Void)?

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        onDraw?(dirtyRect)
    }
}
