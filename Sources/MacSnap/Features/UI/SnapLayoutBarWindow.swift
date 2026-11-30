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

    /// Displays the compact, subtle pill (Pill Mode) at the top of the screen.
    public func presentPill(on screen: NSScreen, animated: Bool = true) {
        if presentationState == .pill && currentScreen == screen { return }

        let screenChanged = (currentScreen != screen)
        currentScreen = screen
        presentationState = .pill
        barView.presentationState = .pill
        barView.isPortrait = screen.isPortrait

        let visible = screen.visibleFrame
        let pillW: CGFloat = 220.0
        let pillH: CGFloat = 24.0
        let x = visible.origin.x + (visible.width - pillW) / 2.0
        let targetY = visible.origin.y + visible.height - pillH - 4.0
        let targetFrame = CGRect(x: x, y: targetY, width: pillW, height: pillH)

        if self.isVisible && screenChanged {
            // Smooth transition between monitors: repositions at top of new monitor under cursor
            if animated {
                NSAnimationContext.runAnimationGroup({ context in
                    context.duration = 0.16
                    context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    self.animator().setFrame(targetFrame, display: true)
                }, completionHandler: { [weak self] in
                    DispatchQueue.main.async { self?.invalidateShadow() }
                })
            } else {
                self.setFrame(targetFrame, display: true)
                barView.layoutSubtreeIfNeeded()
                self.invalidateShadow()
            }
        } else if !self.isVisible {
            if animated {
                let startY = visible.origin.y + visible.height + 10.0
                self.setFrame(CGRect(x: x, y: startY, width: pillW, height: pillH), display: true)
                barView.layoutSubtreeIfNeeded()
                self.alphaValue = 0.0
                self.orderFrontRegardless()

                NSAnimationContext.runAnimationGroup({ context in
                    context.duration = 0.18
                    context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    self.animator().setFrame(targetFrame, display: true)
                    self.animator().alphaValue = 1.0
                }, completionHandler: { [weak self] in
                    DispatchQueue.main.async { self?.invalidateShadow() }
                })
            } else {
                self.setFrame(targetFrame, display: true)
                barView.layoutSubtreeIfNeeded()
                self.alphaValue = 1.0
                self.orderFrontRegardless()
                self.invalidateShadow()
            }
        } else {
            self.setFrame(targetFrame, display: true)
            barView.layoutSubtreeIfNeeded()
            self.alphaValue = 1.0
            self.invalidateShadow()
        }
    }

    /// Smoothly expands from the pill into the full layout bar upon detecting hover.
    public func expand(animated: Bool = true) {
        guard presentationState == .pill, let screen = currentScreen else { return }
        presentationState = .expanded
        barView.presentationState = .expanded

        let isPortrait = screen.isPortrait
        let visible = screen.visibleFrame
        let maxAllowedWidth = isPortrait ? 500.0 : 680.0
        let barWidth: CGFloat = min(visible.width - 32, maxAllowedWidth)
        let barHeight: CGFloat = 94.0

        let x = visible.origin.x + (visible.width - barWidth) / 2.0
        let targetY = visible.origin.y + visible.height - barHeight - 8.0
        let targetFrame = CGRect(x: x, y: targetY, width: barWidth, height: barHeight)

        if animated {
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.20
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                self.animator().setFrame(targetFrame, display: true)
            }, completionHandler: { [weak self] in
                DispatchQueue.main.async { self?.invalidateShadow() }
            })
        } else {
            self.setFrame(targetFrame, display: true)
            barView.layoutSubtreeIfNeeded()
            self.invalidateShadow()
        }
    }

    /// Smoothly collapses the layout bar back into compact pill mode.
    public func collapseToPill(animated: Bool = true) {
        guard presentationState == .expanded, let screen = currentScreen else { return }
        presentationState = .pill
        barView.presentationState = .pill
        barView.resetHover()

        let visible = screen.visibleFrame
        let pillW: CGFloat = 220.0
        let pillH: CGFloat = 24.0
        let x = visible.origin.x + (visible.width - pillW) / 2.0
        let targetY = visible.origin.y + visible.height - pillH - 4.0
        let targetFrame = CGRect(x: x, y: targetY, width: pillW, height: pillH)

        if animated {
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.18
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                self.animator().setFrame(targetFrame, display: true)
            }, completionHandler: { [weak self] in
                DispatchQueue.main.async { self?.invalidateShadow() }
            })
        } else {
            self.setFrame(targetFrame, display: true)
            barView.layoutSubtreeIfNeeded()
            self.invalidateShadow()
        }
    }

    /// Directly displays in expanded mode (maintained for backwards compatibility and tests).
    public func present(on screen: NSScreen, animated: Bool = true) {
        if presentationState == .expanded && currentScreen == screen { return }
        currentScreen = screen
        presentationState = .expanded
        barView.presentationState = .expanded
        barView.isPortrait = screen.isPortrait

        let isPortrait = screen.isPortrait
        let visible = screen.visibleFrame
        let maxAllowedWidth = isPortrait ? 500.0 : 680.0
        let barWidth: CGFloat = min(visible.width - 32, maxAllowedWidth)
        let barHeight: CGFloat = 94.0

        let x = visible.origin.x + (visible.width - barWidth) / 2.0
        let targetY = visible.origin.y + visible.height - barHeight - 8.0
        let targetFrame = CGRect(x: x, y: targetY, width: barWidth, height: barHeight)

        if !self.isVisible {
            if animated {
                let startY = visible.origin.y + visible.height + 20.0
                self.setFrame(CGRect(x: x, y: startY, width: barWidth, height: barHeight), display: true)
                barView.layoutSubtreeIfNeeded()
                self.alphaValue = 0.0
                self.orderFrontRegardless()

                NSAnimationContext.runAnimationGroup({ context in
                    context.duration = 0.20
                    context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    self.animator().setFrame(targetFrame, display: true)
                    self.animator().alphaValue = 1.0
                }, completionHandler: { [weak self] in
                    DispatchQueue.main.async { self?.invalidateShadow() }
                })
            } else {
                self.setFrame(targetFrame, display: true)
                barView.layoutSubtreeIfNeeded()
                self.alphaValue = 1.0
                self.orderFrontRegardless()
                self.invalidateShadow()
            }
        } else {
            if animated {
                NSAnimationContext.runAnimationGroup({ context in
                    context.duration = 0.20
                    context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    self.animator().setFrame(targetFrame, display: true)
                }, completionHandler: { [weak self] in
                    DispatchQueue.main.async { self?.invalidateShadow() }
                })
            } else {
                self.setFrame(targetFrame, display: true)
                barView.layoutSubtreeIfNeeded()
                self.invalidateShadow()
            }
        }
    }

    /// Dismisses the bar or pill with smooth animation.
    public func dismiss(animated: Bool = true) {
        guard presentationState != .hidden else { return }
        presentationState = .hidden
        currentScreen = nil
        barView.resetHover()

        if animated {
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

/// View providing translucent layout card drawing in Apple Glass UI style.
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
            let cr: CGFloat = (presentationState == .pill) ? 12.0 : 16.0
            layer?.cornerRadius = cr
            visualEffectView.layer?.cornerRadius = cr
            rebuildSlots()
            canvasView.needsDisplay = true
        }
    }

    var isPortrait: Bool = false {
        didSet {
            guard isPortrait != oldValue else { return }
            rebuildSlots()
            canvasView.needsDisplay = true
        }
    }

    private let visualEffectView = NSVisualEffectView()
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
        wantsLayer = true
        layer?.cornerRadius = 16
        layer?.masksToBounds = true

        visualEffectView.material = .popover
        visualEffectView.blendingMode = .behindWindow
        visualEffectView.state = .active
        visualEffectView.wantsLayer = true
        visualEffectView.layer?.cornerRadius = 16
        visualEffectView.layer?.masksToBounds = true
        visualEffectView.alphaValue = 0.85
        addSubview(visualEffectView)

        canvasView.onDraw = { [weak self] rect in
            self?.drawCanvas(in: rect)
        }
        addSubview(canvasView)
    }

    override func layout() {
        super.layout()
        visualEffectView.frame = bounds
        canvasView.frame = bounds
        let cr: CGFloat = (presentationState == .pill) ? 12.0 : 16.0
        layer?.cornerRadius = cr
        visualEffectView.layer?.cornerRadius = cr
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

    func drawCanvas(in dirtyRect: NSRect) {
        let isDark = (effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)

        if presentationState == .pill {
            // COMPACT PILL MODE: Premium Apple Glass design at top of screen with high translucency
            let bgPath = NSBezierPath(roundedRect: bounds, xRadius: 12, yRadius: 12)

            // Translucent background with depth (refined Apple Glass)
            let containerTint = isDark
                ? NSColor(white: 0.12, alpha: 0.35)
                : NSColor(white: 1.0, alpha: 0.45)
            containerTint.setFill()
            bgPath.fill()

            // High-definition thin outer border
            let containerRim = isDark
                ? NSColor(white: 1.0, alpha: 0.22)
                : NSColor(white: 0.0, alpha: 0.12)
            containerRim.setStroke()
            bgPath.lineWidth = 1.0
            bgPath.stroke()

            // Top specular highlight line simulating light reflection on beveled glass
            let topHighlightPath = NSBezierPath()
            let highlightY = bounds.maxY - 1.5
            topHighlightPath.move(to: CGPoint(x: bounds.minX + 16, y: highlightY))
            topHighlightPath.line(to: CGPoint(x: bounds.maxX - 16, y: highlightY))
            let highlightColor = isDark
                ? NSColor(white: 1.0, alpha: 0.35)
                : NSColor(white: 1.0, alpha: 0.70)
            highlightColor.setStroke()
            topHighlightPath.lineWidth = 1.0
            topHighlightPath.stroke()

            // VECTOR SNAP LAYOUTS GLYPH AT PILL CENTER:
            // Draws a geometric emblem consisting of mini screen division panes
            // and a subtle downward chevron indicating the bar expands on cursor hover
            let iconW: CGFloat = 24.0
            let iconH: CGFloat = 12.0
            let gap: CGFloat = 7.0
            let chevronW: CGFloat = 7.0
            let totalContentW = iconW + gap + chevronW
            let startX = bounds.midX - (totalContentW / 2.0)
            let iconY = bounds.midY - (iconH / 2.0)

            // Window layout thumbnail (two side-by-side panes)
            let paneW: CGFloat = (iconW - 2.5) / 2.0
            let leftPaneRect = CGRect(x: startX, y: iconY, width: paneW, height: iconH)
            let rightPaneRect = CGRect(x: startX + paneW + 2.5, y: iconY, width: paneW, height: iconH)

            let tileFill = isDark
                ? NSColor(white: 1.0, alpha: 0.10)
                : NSColor(white: 0.0, alpha: 0.05)
            let tileStroke = isDark
                ? NSColor(white: 1.0, alpha: 0.50)
                : NSColor(white: 0.18, alpha: 0.40)

            let leftPath = NSBezierPath(roundedRect: leftPaneRect, xRadius: 2.0, yRadius: 2.0)
            tileFill.setFill()
            leftPath.fill()
            tileStroke.setStroke()
            leftPath.lineWidth = 1.0
            leftPath.stroke()

            let rightPath = NSBezierPath(roundedRect: rightPaneRect, xRadius: 2.0, yRadius: 2.0)
            tileFill.setFill()
            rightPath.fill()
            tileStroke.setStroke()
            rightPath.lineWidth = 1.0
            rightPath.stroke()

            // Subtle Expansion Indicator Chevron (⌵)
            let chevronStartX = startX + iconW + gap
            let chevronMidY = bounds.midY
            let chevronPath = NSBezierPath()
            chevronPath.move(to: CGPoint(x: chevronStartX, y: chevronMidY + 2.2))
            chevronPath.line(to: CGPoint(x: chevronStartX + (chevronW / 2.0), y: chevronMidY - 2.2))
            chevronPath.line(to: CGPoint(x: chevronStartX + chevronW, y: chevronMidY + 2.2))
            chevronPath.lineCapStyle = .round
            chevronPath.lineJoinStyle = .round
            let chevronColor = isDark
                ? NSColor(white: 1.0, alpha: 0.50)
                : NSColor(white: 0.20, alpha: 0.40)
            chevronColor.setStroke()
            chevronPath.lineWidth = 1.4
            chevronPath.stroke()

            return
        }

        // EXPANDED MODE: Complete menu with spaced cards and high translucency
        if slots.isEmpty { rebuildSlots() }

        // 1. Apple Glass translucent outer container
        let bgPath = NSBezierPath(roundedRect: bounds, xRadius: 16, yRadius: 16)
        let containerTint = isDark
            ? NSColor(white: 0.12, alpha: 0.25)
            : NSColor(white: 1.0, alpha: 0.38)
        containerTint.setFill()
        bgPath.fill()

        let containerRim = isDark
            ? NSColor(white: 1.0, alpha: 0.22)
            : NSColor(white: 0.0, alpha: 0.12)
        containerRim.setStroke()
        bgPath.lineWidth = 1.0
        bgPath.stroke()

        // 2. Draw each CARD (bounded screen thumbnail with subtle background and rim)
        for card in cards where card.rect.insetBy(dx: -2.0, dy: -2.0).intersects(dirtyRect) {
            let cardPath = NSBezierPath(roundedRect: card.rect, xRadius: 8, yRadius: 8)
            let cardTint = isDark
                ? NSColor(white: 1.0, alpha: 0.04)
                : NSColor(white: 0.0, alpha: 0.03)
            cardTint.setFill()
            cardPath.fill()

            let cardRim = isDark
                ? NSColor(white: 1.0, alpha: 0.14)
                : NSColor(white: 0.0, alpha: 0.08)
            cardRim.setStroke()
            cardPath.lineWidth = 1.0
            cardPath.stroke()
        }

        // 3. Draw each geometric SLOT without text clutter
        for slot in slots where slot.rect.insetBy(dx: -2.0, dy: -2.0).intersects(dirtyRect) {
            let isHovered = (slot.id == hoveredSlotID)
            let slotPath = NSBezierPath(roundedRect: slot.rect, xRadius: 5, yRadius: 5)

            if isHovered {
                // Hover state: Illuminated light grey translucent glass (Apple Glass)
                let hoverFill = isDark
                    ? NSColor(white: 1.0, alpha: 0.32)
                    : NSColor(white: 0.88, alpha: 0.45)
                hoverFill.setFill()
                slotPath.fill()

                // High-contrast specular border
                let hoverStroke = isDark
                    ? NSColor.white
                    : NSColor(white: 0.10, alpha: 0.90)
                hoverStroke.setStroke()
                slotPath.lineWidth = 2.0
                slotPath.stroke()

                // Inner specular glow
                let innerSlotRect = slot.rect.insetBy(dx: 1.0, dy: 1.0)
                if innerSlotRect.width > 0 && innerSlotRect.height > 0 {
                    let innerSlotPath = NSBezierPath(roundedRect: innerSlotRect, xRadius: 4, yRadius: 4)
                    let innerGlow = isDark
                        ? NSColor(white: 1.0, alpha: 0.25)
                        : NSColor(white: 1.0, alpha: 0.55)
                    innerGlow.setStroke()
                    innerSlotPath.lineWidth = 0.8
                    innerSlotPath.stroke()
                }
            } else {
                // Normal state: Soft neutral inner plate
                let normalFill = isDark
                    ? NSColor(white: 1.0, alpha: 0.05)
                    : NSColor(white: 0.0, alpha: 0.03)
                normalFill.setFill()
                slotPath.fill()

                let normalStroke = isDark
                    ? NSColor(white: 1.0, alpha: 0.16)
                    : NSColor(white: 0.0, alpha: 0.10)
                normalStroke.setStroke()
                slotPath.lineWidth = 1.0
                slotPath.stroke()
            }
        }
    }
}

/// Canvas overlay for drawing cards over NSVisualEffectView without layer occlusion.
final class SnapBarCanvasView: NSView {
    var onDraw: ((NSRect) -> Void)?

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        onDraw?(dirtyRect)
    }
}
