import Cocoa
import CoreGraphics
import os

/// Native event capture and presentation for window dragging.
/// Gesture recognition and snap placement own their state behind separate interfaces.
@MainActor
public final class GlobalEventMonitor: EventMonitoringProtocol, EventMonitoringStatusReporting {
    public static let shared = GlobalEventMonitor()

    private struct PreviewCacheKey: Equatable {
        let zone: SnapZone
        let displayID: CGDirectDisplayID
        let isFromLayoutBar: Bool
    }

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var eventTapContext: EventTapContext?
    private var monitoringGeneration: UInt64 = 0
    private var didLogTapCreationFailure = false
    private var recognition = DragRecognition<WindowElement>()
    private var activeZone: SnapZone?
    private var activeScreen: NSScreen?
    private var isZoneFromLayoutBar = false
    private var cachedPreviewKey: PreviewCacheKey?
    private var isShowingPreview = false
    private var lastDragPoint: CGPoint?

    var isMonitoringActive: Bool {
        guard let eventTap, let runLoopSource else { return false }
        return CFMachPortIsValid(eventTap) && CFRunLoopSourceIsValid(runLoopSource)
            && CGEvent.tapIsEnabled(tap: eventTap)
    }

    /// Used by application shutdown to avoid interrupting a window gesture.
    var hasActiveWindowInteraction: Bool { recognition.isDragging }

    private static let masterEnabledKey = "MacSnap.isMasterEnabled"
    private static let topSnapBarEnabledKey = "MacSnap.isTopSnapBarEnabled"
    private static let edgeSnapEnabledKey = "MacSnap.isEdgeSnapEnabled"
    private static let optionSnapEnabledKey = "MacSnap.isOptionSnapEnabled"

    public var isMasterEnabled: Bool = (UserDefaults.standard.object(forKey: masterEnabledKey) as? Bool) ?? true {
        didSet {
            UserDefaults.standard.set(isMasterEnabled, forKey: Self.masterEnabledKey)
            if !isMasterEnabled {
                resetDragInteraction(ignoringUntilRelease: recognition.window != nil || recognition.isIgnored)
                pairingManager.clearPairing()
            } else {
                pairingManager.autoDetectAdjacentWindows()
            }
        }
    }

    public var isTopSnapBarEnabled: Bool = (UserDefaults.standard.object(forKey: topSnapBarEnabledKey) as? Bool) ?? true {
        didSet {
            UserDefaults.standard.set(isTopSnapBarEnabled, forKey: Self.topSnapBarEnabledKey)
            if !isTopSnapBarEnabled {
                snapLayoutBar.dismiss(animated: false)
                snapEngine.cancelPendingOperations()
                if isZoneFromLayoutBar { clearSnapSelection() }
                else { cachedPreviewKey = nil }
            }
        }
    }

    public var isEdgeSnapEnabled: Bool = (UserDefaults.standard.object(forKey: edgeSnapEnabledKey) as? Bool) ?? true {
        didSet {
            UserDefaults.standard.set(isEdgeSnapEnabled, forKey: Self.edgeSnapEnabledKey)
            if !isEdgeSnapEnabled {
                snapEngine.cancelPendingOperations()
                if !isZoneFromLayoutBar { clearSnapSelection() }
                else { cachedPreviewKey = nil }
            }
        }
    }

    public var isOptionSnapEnabled: Bool = UserDefaults.standard.bool(forKey: optionSnapEnabledKey) {
        didSet {
            UserDefaults.standard.set(isOptionSnapEnabled, forKey: Self.optionSnapEnabledKey)
            if isOptionSnapEnabled != oldValue {
                resetDragInteraction(ignoringUntilRelease: recognition.window != nil || recognition.isIgnored)
            }
        }
    }

    private let screenService: ScreenServiceProtocol
    private let accessibilityService: AccessibilityServiceProtocol
    private let previewOverlay: PreviewOverlayWindow
    private let snapLayoutBar: SnapLayoutBarWindow
    private let snapEngine: WindowSnappingProtocol
    private let pairingManager: PairedResizeManager
    private let windowDiscovery: any WindowDiscovering

    public init(
        screenService: ScreenServiceProtocol = ScreenService.shared,
        accessibilityService: AccessibilityServiceProtocol = AccessibilityService.shared,
        snapEngine: WindowSnappingProtocol = SnapEngine.shared,
        pairingManager: PairedResizeManager = PairedResizeManager.shared,
        windowDiscovery: (any WindowDiscovering)? = nil
    ) {
        self.screenService = screenService
        self.accessibilityService = accessibilityService
        self.snapEngine = snapEngine
        self.pairingManager = pairingManager
        self.windowDiscovery = windowDiscovery ?? (
            (accessibilityService as AnyObject === AccessibilityService.shared)
                ? NativeWindowDiscovery.shared
                : NativeWindowDiscovery(accessibilityService: accessibilityService)
        )
        self.previewOverlay = PreviewOverlayWindow()
        self.snapLayoutBar = SnapLayoutBarWindow()
    }

    public func startMonitoring() {
        guard !isMonitoringActive else { return }
        // A retained port can be invalid or disabled after a system interruption.
        if eventTap != nil { stopMonitoring() }
        resetDragInteraction()
        monitoringGeneration &+= 1
        let context = EventTapContext(
            monitor: self,
            generation: monitoringGeneration,
            wantsFlagsChanged: isOptionSnapEnabled && recognition.window != nil,
            isIgnoringDragUntilMouseUp: recognition.isIgnored
        )
        eventTapContext = context
        let mask = (1 << CGEventType.leftMouseDragged.rawValue) | (1 << CGEventType.leftMouseUp.rawValue)
            | (1 << CGEventType.flagsChanged.rawValue)
        let callback: CGEventTapCallBack = { _, type, event, userInfo in
            guard let userInfo else { return Unmanaged.passUnretained(event) }
            let context = Unmanaged<EventTapContext>.fromOpaque(userInfo).takeUnretainedValue()
            let point = event.location
            let generation = context.generation
            let flags = event.flags
            // Snapshot event-time coordinates and modifiers; do not retain CGEvent across the actor hop.
            switch type {
            case .leftMouseDragged:
                if let epoch = context.enqueueDrag(axPoint: point, flags: flags) {
                    Task { @MainActor [weak monitor = context.monitor, context] in
                        monitor?.drainPendingDrag(context: context, expectedEpoch: epoch, generation: generation)
                    }
                }
            case .leftMouseUp:
                let flushedDrag = context.beginMouseUp()
                Task { @MainActor [weak monitor = context.monitor] in
                    monitor?.handleCapturedEvent(
                        type: .leftMouseUp, flushedDrag: flushedDrag,
                        atAXPoint: point, flags: flags, generation: generation
                    )
                }
            case .flagsChanged:
                let decision = context.beginFlagsChanged()
                if decision.shouldDeliver {
                    Task { @MainActor [weak monitor = context.monitor] in
                        monitor?.handleCapturedEvent(
                            type: .flagsChanged, flushedDrag: decision.flushedDrag,
                            atAXPoint: point, flags: flags, generation: generation
                        )
                    }
                }
            default:
                context.discardPendingDrag()
                Task { @MainActor [weak monitor = context.monitor] in
                    monitor?.handleCapturedEvent(
                        type: type, flushedDrag: nil,
                        atAXPoint: point, flags: flags, generation: generation
                    )
                }
            }
            return Unmanaged.passUnretained(event)
        }
        eventTap = CGEvent.tapCreate(
            tap: .cghidEventTap, place: .headInsertEventTap, options: .listenOnly,
            eventsOfInterest: CGEventMask(mask), callback: callback,
            userInfo: Unmanaged.passUnretained(context).toOpaque()
        )
        guard let tap = eventTap else {
            eventTapContext = nil
            if !didLogTapCreationFailure {
                didLogTapCreationFailure = true
                print("[GlobalEventMonitor] Unable to create CGEventTap. Verify Accessibility permissions.")
            }
            return
        }
        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
            CFMachPortInvalidate(tap)
            eventTap = nil
            eventTapContext = nil
            return
        }
        didLogTapCreationFailure = false
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        print("[GlobalEventMonitor] Drag monitoring active.")
    }

    public func stopMonitoring() {
        // Queued callbacks from the previous registration must not restart a stopped gesture.
        monitoringGeneration &+= 1
        didLogTapCreationFailure = false
        resetDragInteraction()
        if let tap = eventTap {
            if CFMachPortIsValid(tap) { CGEvent.tapEnable(tap: tap, enable: false) }
            if let source = runLoopSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
            CFMachPortInvalidate(tap)
        }
        eventTap = nil
        runLoopSource = nil
        eventTapContext = nil
    }

    private func drainPendingDrag(context: EventTapContext, expectedEpoch: UInt64, generation: UInt64) {
        while true {
            guard generation == monitoringGeneration, eventTap != nil else { return }
            guard let sample = context.takePendingDrag(expectedEpoch: expectedEpoch) else { return }
            let cocoaPoint = ScreenGeometry.axPointToCocoa(
                axPoint: sample.axPoint, primaryScreenHeight: screenService.primaryScreenHeight
            )
            handleEvent(type: .leftMouseDragged, atCocoaPoint: cocoaPoint, flags: sample.flags)
        }
    }

    private func handleCapturedEvent(
        type: CGEventType,
        flushedDrag: EventTapContext.Sample?,
        atAXPoint point: CGPoint,
        flags: CGEventFlags,
        generation: UInt64
    ) {
        guard generation == monitoringGeneration, eventTap != nil else { return }
        let primaryHeight = screenService.primaryScreenHeight
        if let flushedDrag {
            let dragCocoaPoint = ScreenGeometry.axPointToCocoa(
                axPoint: flushedDrag.axPoint, primaryScreenHeight: primaryHeight
            )
            handleEvent(type: .leftMouseDragged, atCocoaPoint: dragCocoaPoint, flags: flushedDrag.flags)
        }
        let cocoaPoint = ScreenGeometry.axPointToCocoa(axPoint: point, primaryScreenHeight: primaryHeight)
        handleEvent(type: type, atCocoaPoint: cocoaPoint, flags: flags)
    }

    /// Internal event seam: tests use the same gesture and placement path as native capture.
    func handleEvent(type: CGEventType, atCocoaPoint point: CGPoint, flags: CGEventFlags = []) {
        defer { syncTapContextFlags() }
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            resetDragInteraction(ignoringUntilRelease: recognition.window != nil || recognition.isIgnored)
            if let eventTap { CGEvent.tapEnable(tap: eventTap, enable: true) }
            return
        }
        // Validate the retained display before modifier/release re-evaluation can
        // replace it with screenContaining's primary-display fallback.
        if (type == .leftMouseUp || type == .flagsChanged), let activeScreen,
           !screenService.screens.contains(where: { $0.displayID == activeScreen.displayID }) {
            resetDragInteraction(ignoringUntilRelease: type != .leftMouseUp)
            return
        }
        if type == .leftMouseDown {
            windowDiscovery.invalidateSnapshotCache()
            return
        }
        // A release must terminate ignored gestures even while paused or using the divider.
        if type == .leftMouseUp {
            windowDiscovery.invalidateSnapshotCache()
            if !isMasterEnabled || pairingManager.isDraggingDivider {
                resetDragInteraction()
            } else {
                if isOptionSnapEnabled, recognition.isDragging, let lastDragPoint {
                    cachedPreviewKey = nil
                    handleDrag(at: lastDragPoint, flags: flags)
                }
                handleRelease(at: point)
            }
            return
        }
        // Modifier events reuse the last pointer observation; keys alone cannot
        // admit a window, move across the threshold or select another display.
        let dragPoint: CGPoint
        if type == .flagsChanged {
            guard isOptionSnapEnabled, recognition.window != nil, let lastDragPoint else { return }
            cachedPreviewKey = nil
            dragPoint = lastDragPoint
        } else if type == .leftMouseDragged {
            lastDragPoint = point
            dragPoint = point
        } else { return }
        guard isMasterEnabled, !pairingManager.isDraggingDivider else {
            resetDragInteraction(ignoringUntilRelease: true)
            return
        }
        handleDrag(at: dragPoint, flags: flags)
    }

    private func handleDrag(at point: CGPoint, flags: CGEventFlags) {
        guard !recognition.isIgnored else { return }
        guard let screen = screenService.screenContaining(point: point) else {
            resetDragInteraction(ignoringUntilRelease: true)
            return
        }
        let hadCandidate = recognition.window != nil
        let began = recognition.drag(
            at: point, visibleFrame: screen.visibleFrame,
            frameForWindow: { $0.cocoaFrame(primaryScreenHeight: self.screenService.primaryScreenHeight) }
        ) {
            resolveCandidate(at: point)
        }
        if hadCandidate && recognition.isIgnored {
            resetDragInteraction(ignoringUntilRelease: true)
            return
        }
        if hadCandidate, let window = recognition.window, !window.isResizable {
            resetDragInteraction(ignoringUntilRelease: true)
            return
        }
        if began {
            windowDiscovery.invalidateSnapshotCache()
            snapEngine.cancelPendingOperations()
            cachedPreviewKey = nil
            if let window = recognition.window { pairingManager.unpairWindow(window) }
        }
        guard recognition.isDragging, let window = recognition.window else { return }
        // When dragging a window, immediately present the collapsed Apple Glass pill
        // at the top of the monitor where the cursor currently is, tracking display switches
        if isTopSnapBarEnabled {
            if snapLayoutBar.presentationState == .hidden {
                snapLayoutBar.presentPill(on: screen)
            } else if snapLayoutBar.currentScreen != screen {
                // User moved the window to another display: migrate pill to the new screen's top
                snapLayoutBar.presentPill(on: screen)
            }
        }

        // Only evaluate hover on SnapLayoutBar and screen edges when the user is actively
        // dragging a window or tab past the intentional movement threshold.

        let visibleFrame = screen.visibleFrame
        let isAccelerated = isOptionSnapEnabled && flags.contains(.maskAlternate)
        // Earlier activation while keeping opposite target bands separate on small displays.
        let shortSide = min(visibleFrame.width, visibleFrame.height)
        let edgeThreshold: CGFloat = isAccelerated ? min(120, shortSide / 4) : 20
        let cornerThreshold: CGFloat = isAccelerated ? min(160, shortSide / 3) : 80
        let isPortrait = screen.isPortrait

        let isLeft = point.x <= visibleFrame.minX + edgeThreshold
        let isRight = point.x >= visibleFrame.maxX - edgeThreshold
        let isTop = point.y >= visibleFrame.maxY - edgeThreshold
        let isBottom = point.y <= visibleFrame.minY + edgeThreshold

        let isNearTop = point.y >= visibleFrame.maxY - cornerThreshold
        let isNearBottom = point.y <= visibleFrame.minY + cornerThreshold

        var detectedZone: SnapZone?
        var isFromLayoutBar = false

        // 1. Interaction with SnapLayoutBar (Pill or Expanded)
        if isTopSnapBarEnabled {
            if snapLayoutBar.presentationState == .pill {
                // Expand fluidly when cursor approaches the pill
                _ = snapLayoutBar.checkHover(at: point)
            } else if snapLayoutBar.presentationState == .expanded {
                let flyoutHitArea = snapLayoutBar.frame.insetBy(dx: -25, dy: -25)
                if flyoutHitArea.contains(point) {
                    // Cursor hovering over layout cards: select matching slot
                    detectedZone = snapLayoutBar.checkHover(at: point)
                    if detectedZone != nil {
                        isFromLayoutBar = true
                    }
                } else {
                    // Cursor moved away from expanded flyout: collapse smoothly back to pill
                    snapLayoutBar.collapseToPill()
                }
            }
        }

        // 2. Screen edge snapping when no layout bar slot is hovered
        if detectedZone == nil && isEdgeSnapEnabled {
            if isPortrait {
                if isBottom {
                    // Standard bottom edge: 50/50 bottom half
                    detectedZone = .bottomHalf
                } else if isLeft || isRight {
                    // Side edges suggest thirds (1/3) based on cursor height
                    let relativeY = point.y - visibleFrame.minY
                    let thirdHeight = visibleFrame.height / 3.0

                    if relativeY >= (thirdHeight * 2.0) {
                        detectedZone = .topThird
                    } else if relativeY >= thirdHeight {
                        detectedZone = .middleThird
                    } else {
                        detectedZone = .bottomThird
                    }
                } else if isTop && snapLayoutBar.presentationState != .expanded {
                    detectedZone = .topHalf
                }
            } else {
                // Corner quadrants on horizontal display
                if isLeft && isNearTop {
                    detectedZone = .topLeftQuarter
                } else if isRight && isNearTop {
                    detectedZone = .topRightQuarter
                } else if isLeft && isNearBottom {
                    detectedZone = .bottomLeftQuarter
                } else if isRight && isNearBottom {
                    detectedZone = .bottomRightQuarter
                // Halves and maximize
                } else if isTop && snapLayoutBar.presentationState != .expanded {
                    detectedZone = .maximize
                } else if isLeft {
                    detectedZone = .leftHalf
                } else if isRight {
                    detectedZone = .rightHalf
                } else if isBottom {
                    detectedZone = .bottomHalf
                }
            }
        }

        if let zone = detectedZone {
            self.activeZone = zone
            self.activeScreen = screen
            self.isZoneFromLayoutBar = isFromLayoutBar

            let cacheKey = PreviewCacheKey(zone: zone, displayID: screen.displayID, isFromLayoutBar: isFromLayoutBar)
            if isShowingPreview, cachedPreviewKey == cacheKey {
                return
            }

            let targetRect = snapEngine.previewRect(
                for: window, to: zone, on: screen, forceExactSize: isFromLayoutBar
            )
            cachedPreviewKey = cacheKey

            if let targetRect {
                isShowingPreview = true
                self.previewOverlay.present(at: targetRect, animated: true)
            } else {
                isShowingPreview = false
                self.previewOverlay.dismiss()
            }
        } else {
            clearSnapSelection()
        }
    }

    private func resolveCandidate(at point: CGPoint) -> DragRecognition<WindowElement>.Candidate? {
        let primaryHeight = screenService.primaryScreenHeight
        guard primaryHeight > 0 else { return nil }
        let axPoint = ScreenGeometry.cocoaPointToAX(cocoaPoint: point, primaryScreenHeight: primaryHeight)
        var window = accessibilityService.getWindowUnderPoint(axPoint)
        var frame: CGRect?
        if window == nil,
           let focused = accessibilityService.getFocusedWindow(),
           let focusedFrame = focused.cocoaFrame(primaryScreenHeight: primaryHeight),
           focusedFrame.contains(point) {
            window = focused
            frame = focusedFrame
        }
        guard let window else { return nil }
        let isOwnWindow = window.pid == ProcessInfo.processInfo.processIdentifier
        guard !isOwnWindow,
              let frame = frame ?? window.cocoaFrame(primaryScreenHeight: primaryHeight),
              frame.insetBy(dx: DragRecognition<WindowElement>.resizeBorderInset,
                            dy: DragRecognition<WindowElement>.resizeBorderInset).contains(point),
              WindowElement.isPointInHeaderRegion(point, windowFrame: frame),
              window.isResizable else { return nil }
        return .init(
            window: window, frame: frame, isDesktop: window.isDesktopWindow,
            isOwnWindow: false
        )
    }

    private func handleRelease(at point: CGPoint) {
        if let window = recognition.window, !window.isResizable {
            resetDragInteraction()
            return
        }
        // A retained NSScreen is not proof that its display is still connected.
        if let activeScreen,
           !screenService.screens.contains(where: { $0.displayID == activeScreen.displayID }) {
            resetDragInteraction()
            return
        }
        lastDragPoint = nil
        let released = recognition.release(frameForWindow: {
            $0.cocoaFrame(primaryScreenHeight: self.screenService.primaryScreenHeight)
        })
        let zone = activeZone
        let screen = activeScreen ?? screenService.screenContaining(point: point)
        let exact = isZoneFromLayoutBar
        clearSnapSelection()
        snapLayoutBar.dismiss()
        if released.wasDragging {
            var target = released.window
            if zone != nil, let captured = released.window, let screen {
                target = dropTarget(captured: captured, at: point, on: screen)
            }
            snapEngine.completeDrag(window: target, zone: zone, screen: screen, forceExactSize: exact)
        }
    }

    private func dropTarget(captured: WindowElement, at point: CGPoint, on screen: NSScreen) -> WindowElement {
        let height = screenService.primaryScreenHeight
        // Only reconsider capture when the original stayed on another display.
        guard let last = captured.cocoaFrame(primaryScreenHeight: height),
              last.intersection(screen.frame).isEmpty,
              let current = captured.freshCocoaFrame(primaryScreenHeight: height),
              current.intersection(screen.frame).isEmpty else { return captured }

        // A browser can detach a tab mid-gesture. Focus alone could select an unrelated window.
        let axPoint = ScreenGeometry.cocoaPointToAX(cocoaPoint: point, primaryScreenHeight: height)
        guard screen.frame.contains(point),
              let hit = accessibilityService.getWindowUnderPoint(axPoint),
              hit.pid == captured.pid, !hit.isSameWindow(as: captured),
              let focused = accessibilityService.getFocusedWindow(), focused.isSameWindow(as: hit),
              hit.isPointInHeaderRegion(point, primaryScreenHeight: height),
              hit.isResizable, !hit.isDesktopWindow else { return captured }
        return hit
    }

    private func clearSnapSelection() {
        activeZone = nil
        activeScreen = nil
        isZoneFromLayoutBar = false
        cachedPreviewKey = nil
        isShowingPreview = false
        previewOverlay.dismiss()
    }

    private func resetDragInteraction(ignoringUntilRelease: Bool = false) {
        lastDragPoint = nil
        recognition.reset(ignoringUntilRelease: ignoringUntilRelease)
        clearSnapSelection()
        snapLayoutBar.dismiss(animated: false)
        snapEngine.cancelPendingOperations()
        syncTapContextFlags()
    }

    private func syncTapContextFlags() {
        eventTapContext?.updateFilters(
            wantsFlagsChanged: isOptionSnapEnabled && recognition.window != nil,
            isIgnoringDragUntilMouseUp: recognition.isIgnored
        )
    }
}

/// Owned by the monitor for exactly the lifetime of a tap registration.
/// Coalesces high-frequency drag samples and filters ignored drags / irrelevant modifier events off-MainActor.
private final class EventTapContext: @unchecked Sendable {
    struct Sample: Sendable {
        let axPoint: CGPoint
        let flags: CGEventFlags
    }

    private struct State {
        var pendingDrag: Sample?
        var isDragDrainScheduled = false
        var drainEpoch: UInt64 = 0
        var wantsFlagsChanged: Bool
        var isIgnoringDragUntilMouseUp: Bool
    }

    weak var monitor: GlobalEventMonitor?
    let generation: UInt64
    private let state: OSAllocatedUnfairLock<State>

    init(
        monitor: GlobalEventMonitor,
        generation: UInt64,
        wantsFlagsChanged: Bool = false,
        isIgnoringDragUntilMouseUp: Bool = false
    ) {
        self.monitor = monitor
        self.generation = generation
        self.state = OSAllocatedUnfairLock(
            initialState: State(
                wantsFlagsChanged: wantsFlagsChanged,
                isIgnoringDragUntilMouseUp: isIgnoringDragUntilMouseUp
            )
        )
    }

    func updateFilters(wantsFlagsChanged: Bool, isIgnoringDragUntilMouseUp: Bool) {
        state.withLock {
            $0.wantsFlagsChanged = wantsFlagsChanged
            $0.isIgnoringDragUntilMouseUp = isIgnoringDragUntilMouseUp
        }
    }

    func enqueueDrag(axPoint: CGPoint, flags: CGEventFlags) -> UInt64? {
        state.withLock {
            guard !$0.isIgnoringDragUntilMouseUp else { return nil }
            $0.pendingDrag = Sample(axPoint: axPoint, flags: flags)
            guard !$0.isDragDrainScheduled else { return nil }
            $0.isDragDrainScheduled = true
            $0.drainEpoch &+= 1
            return $0.drainEpoch
        }
    }

    func takePendingDrag(expectedEpoch: UInt64) -> Sample? {
        state.withLock {
            guard $0.drainEpoch == expectedEpoch else { return nil }
            guard let sample = $0.pendingDrag else {
                $0.isDragDrainScheduled = false
                return nil
            }
            $0.pendingDrag = nil
            return sample
        }
    }

    func beginMouseUp() -> Sample? {
        state.withLock {
            let pending = $0.pendingDrag
            $0.pendingDrag = nil
            $0.isDragDrainScheduled = false
            $0.drainEpoch &+= 1
            $0.isIgnoringDragUntilMouseUp = false
            $0.wantsFlagsChanged = false
            return pending
        }
    }

    func beginFlagsChanged() -> (shouldDeliver: Bool, flushedDrag: Sample?) {
        state.withLock {
            guard $0.wantsFlagsChanged else { return (false, nil) }
            let pending = $0.pendingDrag
            $0.pendingDrag = nil
            $0.isDragDrainScheduled = false
            $0.drainEpoch &+= 1
            return (true, pending)
        }
    }

    func discardPendingDrag() {
        state.withLock {
            $0.pendingDrag = nil
            $0.isDragDrainScheduled = false
            $0.drainEpoch &+= 1
        }
    }
}
