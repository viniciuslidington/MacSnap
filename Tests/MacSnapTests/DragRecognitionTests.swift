import CoreGraphics
import AppKit
import ApplicationServices
import Testing
@testable import MacSnap

struct DragRecognitionTests {
    private let visibleFrame = CGRect(x: 0, y: 0, width: 1920, height: 1080)
    private let windowFrame = CGRect(x: 100, y: 100, width: 800, height: 600)
    private let start = CGPoint(x: 500, y: 650)

    @Test func acceptsAtExactlyFourteenPointsFromTheOriginalMovement() {
        var recognition = DragRecognition<Int>()
        var resolutions = 0
        func candidate() -> DragRecognition<Int>.Candidate {
            resolutions += 1
            return .init(window: 7, frame: windowFrame)
        }

        let dragBegan1 = recognition.drag(at: start, visibleFrame: visibleFrame, candidate: candidate)
        #expect(!dragBegan1)
        #expect(!recognition.isDragging)
        #expect(recognition.window == 7)
        let dragBegan2 = recognition.drag(at: CGPoint(x: 506, y: 658), visibleFrame: visibleFrame, candidate: candidate)
        #expect(!dragBegan2)
        let dragBegan3 = recognition.drag(at: CGPoint(x: 514, y: 650), visibleFrame: visibleFrame, candidate: candidate)
        #expect(dragBegan3)
        #expect(recognition.isDragging)
        let dragBegan4 = recognition.drag(at: CGPoint(x: 540, y: 650), visibleFrame: visibleFrame, candidate: candidate)
        #expect(!dragBegan4)
        #expect(resolutions == 1)

        let release = recognition.release()
        #expect(release.window == 7)
        #expect(release.wasDragging)
        #expect(recognition.window == nil)
        #expect(!recognition.isDragging)
    }

    @Test func rejectedContentDoesNotBecomeADragWhenItPassesThroughTheHeader() {
        var recognition = DragRecognition<Int>()
        var resolutions = 0
        func candidate() -> DragRecognition<Int>.Candidate {
            resolutions += 1
            return .init(window: 3, frame: windowFrame)
        }

        let dragBegan5 = recognition.drag(at: CGPoint(x: 500, y: 500), visibleFrame: visibleFrame, candidate: candidate)
        #expect(!dragBegan5)
        #expect(recognition.isIgnored)
        let dragBegan6 = recognition.drag(at: start, visibleFrame: visibleFrame, candidate: candidate)
        #expect(!dragBegan6)
        let dragBegan7 = recognition.drag(at: CGPoint(x: 514, y: 650), visibleFrame: visibleFrame, candidate: candidate)
        #expect(!dragBegan7)
        #expect(resolutions == 1)
        let release = recognition.release()
        #expect(release.window == nil)
        #expect(!release.wasDragging)

        let dragBegan8 = recognition.drag(at: start, visibleFrame: visibleFrame, candidate: candidate)
        #expect(!dragBegan8)
        let dragBegan9 = recognition.drag(at: CGPoint(x: 514, y: 650), visibleFrame: visibleFrame, candidate: candidate)
        #expect(dragBegan9)
        #expect(resolutions == 2)
    }

    @Test func rejectedDesktopAndOwnWindowsStayIgnoredUntilRelease() {
        for candidate in [
            DragRecognition<Int>.Candidate(window: 1, frame: windowFrame, isDesktop: true),
            DragRecognition<Int>.Candidate(window: 2, frame: windowFrame, isOwnWindow: true)
        ] {
            var recognition = DragRecognition<Int>()
            let dragBegan10 = recognition.drag(at: start, visibleFrame: visibleFrame) { candidate }
            #expect(!dragBegan10)
            #expect(recognition.isIgnored)
            let dragBegan11 = recognition.drag(at: CGPoint(x: 520, y: 650), visibleFrame: visibleFrame) {
                .init(window: 9, frame: windowFrame)
            }
            #expect(!dragBegan11)
            #expect(recognition.window == nil)
            let releasedGesture12 = recognition.release()
            #expect(!releasedGesture12.wasDragging)
        }
    }

    @Test func missingWindowDoesNotGetResolvedAgainDuringTheSameGesture() {
        var recognition = DragRecognition<Int>()
        var resolutions = 0
        let dragBegan13 = recognition.drag(at: start, visibleFrame: visibleFrame) {
            resolutions += 1
            return nil
        }
        #expect(!dragBegan13)
        let dragBegan14 = recognition.drag(at: CGPoint(x: 520, y: 650), visibleFrame: visibleFrame) {
            resolutions += 1
            return .init(window: 2, frame: windowFrame)
        }
        #expect(!dragBegan14)
        #expect(resolutions == 1)
        #expect(recognition.isIgnored)
        let releasedGesture15 = recognition.release()
        #expect(!releasedGesture15.wasDragging)
    }

    @Test func excludedUsableAreaNeverQueriesNativeWindowFacts() {
        let usable = CGRect(x: 0, y: 70, width: 1920, height: 985)
        for point in [CGPoint(x: 200, y: 1065), CGPoint(x: 200, y: 1054.5), CGPoint(x: 960, y: 35)] {
            var recognition = DragRecognition<Int>()
            var resolutions = 0
            let dragBegan16 = recognition.drag(at: point, visibleFrame: usable) {
                resolutions += 1
                return .init(window: 1, frame: windowFrame)
            }
            #expect(!dragBegan16)
            #expect(recognition.isIgnored)
            #expect(resolutions == 0)
        }
        var recognition = DragRecognition<Int>()
        let dragBegan17 = recognition.drag(at: start, visibleFrame: nil) {
            Issue.record("A gesture without a display must not query a window")
            return .init(window: 1, frame: windowFrame)
        }
        #expect(!dragBegan17)
        #expect(recognition.isIgnored)
    }

    @Test func subThresholdReleaseCannotCommitAndNextGestureStartsFresh() {
        var recognition = DragRecognition<Int>()
        recognition.drag(at: start, visibleFrame: visibleFrame) { .init(window: 1, frame: windowFrame) }
        recognition.drag(at: CGPoint(x: 510, y: 650), visibleFrame: visibleFrame) {
            Issue.record("A candidate must not be resolved again")
            return nil
        }
        let release = recognition.release()
        #expect(release.window == 1)
        #expect(!release.wasDragging)
        #expect(!recognition.isIgnored)
        recognition.drag(at: start, visibleFrame: visibleFrame) { .init(window: 2, frame: windowFrame) }
        let dragBegan18 = recognition.drag(at: CGPoint(x: 514, y: 650), visibleFrame: visibleFrame) { nil }
        #expect(dragBegan18)
        let releasedGesture19 = recognition.release()
        #expect(releasedGesture19.window == 2)
    }

    @Test func crossingDisplaysKeepsTheCapturedWindowAndDoesNotReadmit() {
        var recognition = DragRecognition<Int>()
        recognition.drag(at: start, visibleFrame: visibleFrame) { .init(window: 1, frame: windowFrame) }
        let otherScreen = CGRect(x: 1920, y: -200, width: 1080, height: 1920)
        let dragBegan20 = recognition.drag(at: CGPoint(x: 1950, y: 650), visibleFrame: otherScreen) {
            Issue.record("Crossing displays must preserve the captured window")
            return .init(window: 2, frame: .zero)
        }
        #expect(dragBegan20)
        #expect(recognition.window == 1)
        let releasedGesture21 = recognition.release()
        #expect(releasedGesture21.wasDragging)
    }

    @Test func suppressionDiscardsCaptureAndIgnoresTheHeldGestureUntilRelease() {
        var recognition = DragRecognition<Int>()
        recognition.drag(at: start, visibleFrame: visibleFrame) { .init(window: 1, frame: windowFrame) }
        recognition.drag(at: CGPoint(x: 514, y: 650), visibleFrame: visibleFrame) { nil }
        recognition.reset(ignoringUntilRelease: true)
        #expect(recognition.isIgnored)
        #expect(recognition.window == nil)
        #expect(!recognition.isDragging)
        let dragBegan22 = recognition.drag(at: start, visibleFrame: visibleFrame) {
            Issue.record("A suppressed held gesture must not resume")
            return .init(window: 2, frame: windowFrame)
        }
        #expect(!dragBegan22)
        let releasedGesture23 = recognition.release()
        #expect(!releasedGesture23.wasDragging)
        recognition.drag(at: start, visibleFrame: visibleFrame) { .init(window: 2, frame: windowFrame) }
        let dragBegan24 = recognition.drag(at: CGPoint(x: 514, y: 650), visibleFrame: visibleFrame) { nil }
        #expect(dragBegan24)
        #expect(recognition.window == 2)
    }

    @Test func stoppingAndRestartingHasNoOldCaptureOrRejection() {
        var recognition = DragRecognition<Int>()
        recognition.drag(at: start, visibleFrame: visibleFrame) { .init(window: 1, frame: windowFrame) }
        recognition.reset()
        #expect(recognition.window == nil)
        #expect(!recognition.isDragging)
        #expect(!recognition.isIgnored)
        recognition.drag(at: start, visibleFrame: visibleFrame) { .init(window: 2, frame: windowFrame) }
        #expect(!recognition.isDragging)
        let dragBegan25 = recognition.drag(at: CGPoint(x: 514, y: 650), visibleFrame: visibleFrame) { nil }
        #expect(dragBegan25)
        let releasedGesture26 = recognition.release()
        #expect(releasedGesture26.window == 2)
    }
}

@MainActor
@Suite(.serialized)
struct GlobalEventMonitorIntegrationTests {
    private func earlyPoint(_ f: MonitorFixture) -> CGPoint {
        let b = f.screen.visibleFrame
        return CGPoint(x: b.minX + 90, y: b.midY)
    }

    @Test func optionAnticipatesTheEdgeWithoutDisablingNormalDragging() throws {
        let f = try MonitorFixture()
        defer { f.cleanUp() }
        f.monitor.isOptionSnapEnabled = true
        let early = earlyPoint(f)
        f.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: f.start)
        f.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: early)
        #expect(f.engine.previews.isEmpty)
        f.monitor.handleEvent(type: .flagsChanged, atCocoaPoint: .zero, flags: .maskAlternate)
        #expect(f.engine.previews.last == f.edgeZone)
        f.monitor.handleEvent(type: .leftMouseUp, atCocoaPoint: early, flags: .maskAlternate)
        #expect(f.engine.drops.last?.zone == f.edgeZone)
        f.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: f.start)
        f.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: f.edge)
        f.monitor.handleEvent(type: .leftMouseUp, atCocoaPoint: f.edge)
        #expect(f.engine.drops.last?.zone == f.edgeZone)
        #expect(f.engine.drops.count == 2)
    }

    @Test(arguments: [0, 1, 2, 3, 4])
    func optionAnticipatesCornersAndOtherEdges(target: Int) throws {
        let f = try MonitorFixture()
        defer { f.cleanUp() }
        f.monitor.isOptionSnapEnabled = true
        let b = f.screen.visibleFrame
        let portrait = f.screen.isPortrait
        let targets: [(CGPoint, SnapZone)] = [
            (CGPoint(x: b.minX + 90, y: b.maxY - 90), portrait ? .topThird : .topLeftQuarter),
            (CGPoint(x: b.maxX - 90, y: b.minY + 90), portrait ? .bottomHalf : .bottomRightQuarter),
            (CGPoint(x: b.midX, y: b.maxY - 90), portrait ? .topHalf : .maximize),
            (CGPoint(x: b.midX, y: b.minY + 90), .bottomHalf),
            (CGPoint(x: b.maxX - 90, y: b.midY), portrait ? .middleThird : .rightHalf)
        ]
        let (point, zone) = targets[target]
        f.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: f.start, flags: .maskAlternate)
        f.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: point, flags: .maskAlternate)
        #expect(f.engine.previews.last == zone)
        f.monitor.handleEvent(type: .leftMouseUp, atCocoaPoint: point, flags: .maskAlternate)
        #expect(f.engine.drops.last?.zone == zone)
    }

    @Test func optionDoesNotOverrideDisabledEdgeSnapping() throws {
        let f = try MonitorFixture()
        defer { f.cleanUp() }
        f.monitor.isOptionSnapEnabled = true
        f.monitor.isEdgeSnapEnabled = false
        f.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: f.start, flags: .maskAlternate)
        f.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: earlyPoint(f), flags: .maskAlternate)
        f.monitor.handleEvent(type: .leftMouseUp, atCocoaPoint: earlyPoint(f), flags: .maskAlternate)
        #expect(f.engine.previews.isEmpty)
        #expect(f.engine.drops.last?.zone == nil)
    }

    @Test func disabledOptionSwitchKeepsOriginalDetectionDistances() throws {
        let f = try MonitorFixture()
        defer { f.cleanUp() }
        f.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: f.start, flags: .maskAlternate)
        f.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: earlyPoint(f), flags: .maskAlternate)
        #expect(f.engine.previews.isEmpty)
        f.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: f.edge, flags: .maskAlternate)
        #expect(f.engine.previews.last == f.edgeZone)
        f.monitor.handleEvent(type: .leftMouseUp, atCocoaPoint: f.edge, flags: .maskAlternate)
        #expect(f.engine.drops.last?.zone == f.edgeZone)
    }

    @Test func optionReleaseClearsTheEarlyPreviewWithoutMouseMovement() async throws {
        let existing = Set(NSApplication.shared.windows.map(ObjectIdentifier.init))
        let f = try MonitorFixture()
        defer { f.cleanUp() }
        f.monitor.isOptionSnapEnabled = true
        let preview = try #require(NSApplication.shared.windows
            .filter { !existing.contains(ObjectIdentifier($0)) }
            .compactMap { $0 as? PreviewOverlayWindow }.first)
        await withCompletedAppKitAnimations {
            f.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: f.start, flags: .maskAlternate)
            f.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: earlyPoint(f), flags: .maskAlternate)
        }
        #expect(preview.isVisible)
        await withCompletedAppKitAnimations {
            f.monitor.handleEvent(type: .flagsChanged, atCocoaPoint: .zero)
        }
        #expect(!preview.isVisible)
        f.monitor.handleEvent(type: .leftMouseUp, atCocoaPoint: earlyPoint(f))
        #expect(f.engine.drops.last?.zone == nil)
    }

    @Test func releaseFlagsPreventAStaleEarlySnapAndAllowANormalEdgeSnap() throws {
        let f = try MonitorFixture()
        defer { f.cleanUp() }
        f.monitor.isOptionSnapEnabled = true
        f.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: f.start, flags: .maskAlternate)
        f.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: earlyPoint(f), flags: .maskAlternate)
        f.monitor.handleEvent(type: .leftMouseUp, atCocoaPoint: earlyPoint(f))
        #expect(f.engine.drops.last?.zone == nil)
        f.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: f.start, flags: .maskAlternate)
        f.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: f.edge, flags: .maskAlternate)
        f.monitor.handleEvent(type: .leftMouseUp, atCocoaPoint: f.edge)
        #expect(f.engine.drops.last?.zone == f.edgeZone)
    }

    @Test func optionKeyCannotAdmitAWindowOrReplaceTheMovementThreshold() throws {
        let f = try MonitorFixture()
        defer { f.cleanUp() }
        f.monitor.isOptionSnapEnabled = true
        f.monitor.handleEvent(type: .flagsChanged, atCocoaPoint: f.start, flags: .maskAlternate)
        #expect(f.access.hitTests == 0)
        f.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: f.start)
        f.monitor.handleEvent(type: .flagsChanged, atCocoaPoint: earlyPoint(f), flags: .maskAlternate)
        #expect(!f.monitor.hasActiveWindowInteraction)
        #expect(f.engine.previews.isEmpty)
        f.monitor.handleEvent(type: .leftMouseUp, atCocoaPoint: f.start, flags: .maskAlternate)
        #expect(f.engine.drops.isEmpty)
    }

    @Test func changingOptionModeCancelsTheCurrentGestureUntilMouseUp() throws {
        let f = try MonitorFixture()
        defer { f.cleanUp() }
        f.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: f.start)
        f.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: f.edge)
        let count = f.engine.previews.count
        f.monitor.isOptionSnapEnabled = true
        f.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: f.edge, flags: .maskAlternate)
        f.monitor.handleEvent(type: .leftMouseUp, atCocoaPoint: f.edge, flags: .maskAlternate)
        #expect(f.engine.previews.count == count)
        #expect(f.engine.drops.isEmpty)
    }

    @Test(arguments: [0, 1, 2, 3, 4])
    func resizeBorderIsRejectedEvenWithoutSizeChange(edge: Int) throws {
        let f = try MonitorFixture()
        defer { f.cleanUp() }
        let frame = try #require(f.window.cocoaFrame(primaryScreenHeight: f.screen.frame.height))
        let points = [
            CGPoint(x: frame.midX, y: frame.maxY - 1),
            CGPoint(x: frame.minX + 1, y: frame.maxY - 1),
            CGPoint(x: frame.maxX - 1, y: frame.maxY - 1),
            CGPoint(x: frame.minX + 1, y: frame.maxY - 20),
            CGPoint(x: frame.maxX - 1, y: frame.maxY - 20),
        ]
        f.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: points[edge])
        // A minimum-size constraint can keep the frame unchanged during a resize.
        f.monitor.handleEvent(type: .leftMouseDragged,
                              atCocoaPoint: CGPoint(x: frame.midX, y: frame.maxY - 20))
        f.monitor.handleEvent(type: .leftMouseUp, atCocoaPoint: f.edge)
        #expect(f.engine.drops.isEmpty)
        #expect(f.engine.previews.isEmpty)
    }

    @Test func sizeChangeDuringDragDismissesControlsAndStaysIgnoredUntilRelease() throws {
        let existing = Set(NSApplication.shared.windows.map(ObjectIdentifier.init))
        let f = try MonitorFixture()
        defer { f.cleanUp() }
        let bar = try #require(NSApplication.shared.windows
            .filter { !existing.contains(ObjectIdentifier($0)) }
            .compactMap { $0 as? SnapLayoutBarWindow }.first)
        f.monitor.isTopSnapBarEnabled = true
        let original = try #require(f.frames.frame)
        f.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: f.start)
        f.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: f.start.offsetBy(dx: 14))
        #expect(bar.presentationState == .pill)
        f.frames.frame = CGRect(origin: original.origin,
                               size: CGSize(width: original.width + 40, height: original.height))
        f.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: f.edge)
        #expect(bar.presentationState == .hidden)
        f.frames.frame = original
        f.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: f.edge)
        f.monitor.handleEvent(type: .leftMouseUp, atCocoaPoint: f.edge)
        #expect(f.engine.previews.isEmpty)
        #expect(f.engine.drops.isEmpty)
        f.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: f.start)
        f.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: f.edge)
        f.monitor.handleEvent(type: .leftMouseUp, atCocoaPoint: f.edge)
        #expect(f.engine.drops.count == 1)
    }

    @Test func sizeChangeImmediatelyBeforeReleaseCannotCommitSnap() throws {
        let f = try MonitorFixture()
        defer { f.cleanUp() }
        f.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: f.start)
        f.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: f.edge)
        #expect(f.engine.previews.last == f.edgeZone)
        let original = try #require(f.frames.frame)
        f.frames.frame = CGRect(origin: original.origin,
                               size: CGSize(width: original.width, height: original.height + 40))
        f.monitor.handleEvent(type: .leftMouseUp, atCocoaPoint: f.edge)
        #expect(f.engine.drops.isEmpty)
    }

    @Test func translatingWindowAndBoundedRoundingStillAllowSnapping() throws {
        let f = try MonitorFixture()
        defer { f.cleanUp() }
        let original = try #require(f.frames.frame)
        f.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: f.start)
        f.frames.frame = CGRect(x: original.minX + 40, y: original.minY,
                               width: original.width + 2, height: original.height + 2)
        f.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: f.start.offsetBy(dx: 40))
        f.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: f.edge)
        f.monitor.handleEvent(type: .leftMouseUp, atCocoaPoint: f.edge)
        #expect(f.access.hitTests == 1)
        #expect(f.engine.drops.count == 1)
        #expect(f.engine.drops.first?.window === f.window)
        #expect(f.engine.drops.first?.zone == f.edgeZone)
    }

    @Test func unavailablePreviewClearsOldShadowAndPreservesDropSelection() async throws {
        _ = NSApplication.shared
        let existing = Set(NSApplication.shared.windows.map(ObjectIdentifier.init))
        let f = try MonitorFixture()
        let preview = try #require(NSApplication.shared.windows
            .filter { !existing.contains(ObjectIdentifier($0)) }
            .compactMap { $0 as? PreviewOverlayWindow }.first)
        defer { f.cleanUp(); preview.orderOut(nil) }
        await withCompletedAppKitAnimations {
            f.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: f.start)
            f.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: f.edge)
        }
        #expect(preview.isVisible)
        f.engine.suppressPreview = true
        let bottomEdge = CGPoint(x: f.screen.visibleFrame.midX, y: f.screen.visibleFrame.minY + 1)
        await withCompletedAppKitAnimations {
            f.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: bottomEdge)
        }
        #expect(!preview.isVisible)
        f.monitor.handleEvent(type: .leftMouseUp, atCocoaPoint: bottomEdge)
        #expect(f.engine.drops.last?.zone == .bottomHalf)
    }

    @Test func steadyZoneDeduplicatesPreviewRectAndResetsOnTransition() throws {
        let f = try MonitorFixture()
        defer { f.cleanUp() }
        f.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: f.start)
        f.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: f.edge)
        f.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: CGPoint(x: f.edge.x, y: f.edge.y + 4))
        f.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: CGPoint(x: f.edge.x, y: f.edge.y + 8))
        #expect(f.engine.previews == [f.edgeZone])

        // Moving back to open screen clears selection and invalidates cache.
        f.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: f.start)
        f.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: f.edge)
        #expect(f.engine.previews == [f.edgeZone, f.edgeZone])

        // Moving directly to another zone recomputes preview once.
        let bottomEdge = CGPoint(x: f.screen.visibleFrame.midX, y: f.screen.visibleFrame.minY + 1)
        f.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: bottomEdge)
        f.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: CGPoint(x: bottomEdge.x + 5, y: bottomEdge.y))
        #expect(f.engine.previews == [f.edgeZone, f.edgeZone, .bottomHalf])
        f.monitor.handleEvent(type: .leftMouseUp, atCocoaPoint: bottomEdge)
    }

    @Test func nonHeaderDragSkipsResizabilityQuery() throws {
        let f = try MonitorFixture()
        defer { f.cleanUp() }
        let beforeBody = f.frames.resizableReads
        f.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: f.body)
        #expect(f.frames.resizableReads == beforeBody)
        f.monitor.handleEvent(type: .leftMouseUp, atCocoaPoint: f.body)

        // Header drag still checks resizability once for candidate admission.
        let beforeHeader = f.frames.resizableReads
        f.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: f.start)
        #expect(f.frames.resizableReads == beforeHeader + 1)
        f.monitor.handleEvent(type: .leftMouseUp, atCocoaPoint: f.start)
    }

    @Test func quarterToMaximizeAcrossLayoutGapKeepsPreviewAndDropInSync() async throws {
        _ = NSApplication.shared
        let existingWindows = Set(NSApplication.shared.windows.map(ObjectIdentifier.init))
        let fixture = try MonitorFixture()
        let createdWindows = NSApplication.shared.windows.filter { !existingWindows.contains(ObjectIdentifier($0)) }
        let bar = try #require(createdWindows.compactMap { $0 as? SnapLayoutBarWindow }.first)
        let preview = try #require(createdWindows.compactMap { $0 as? PreviewOverlayWindow }.first)
        defer {
            fixture.cleanUp()
            preview.orderOut(nil)
        }
        fixture.monitor.isTopSnapBarEnabled = true
        fixture.monitor.isEdgeSnapEnabled = false
        // Start with a settled pill so the test isolates crossing the card gap.
        bar.presentPill(on: fixture.screen, animated: false)
        fixture.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: fixture.start)
        fixture.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: fixture.start.offsetBy(dx: 14))
        bar.expand(animated: false)
        bar.isPortrait = false
        let quarter = try #require(bar.slotRect(at: 12))
        let maximize = try #require(bar.slotRect(at: 13))
        let quarterPoint = bar.convertPoint(toScreen: CGPoint(x: quarter.midX, y: quarter.midY))
        let gapPoint = bar.convertPoint(toScreen: CGPoint(x: (quarter.maxX + maximize.minX) / 2, y: maximize.midY))
        let maximizePoint = bar.convertPoint(toScreen: CGPoint(x: maximize.midX, y: maximize.midY))

        await withCompletedAppKitAnimations {
            fixture.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: quarterPoint)
        }
        #expect(fixture.engine.previews.last == .bottomRightQuarter)
        await withCompletedAppKitAnimations {
            fixture.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: gapPoint)
            fixture.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: maximizePoint)
        }

        #expect(bar.currentlyHoveredSlotID == 13)
        #expect(fixture.engine.previews.last == .maximize)
        #expect(preview.isVisible && preview.alphaValue > 0.8)
        #expect(preview.frame == fixture.screen.visibleFrame)
        fixture.monitor.handleEvent(type: .leftMouseUp, atCocoaPoint: maximizePoint)
        #expect(fixture.engine.drops.last?.zone == .maximize)
        #expect(fixture.engine.drops.last?.exact == true)
    }

    @Test(arguments: [false, true])
    func ineligibleWindowStaysIgnoredUntilRelease(isFullScreen: Bool) throws {
        let f = try MonitorFixture()
        defer { f.cleanUp() }
        f.frames.isFullScreen = isFullScreen
        f.frames.isResizable = isFullScreen
        f.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: f.start)
        f.frames.isFullScreen = false
        f.frames.isResizable = true
        f.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: f.edge)
        f.monitor.handleEvent(type: .leftMouseUp, atCocoaPoint: f.edge)
        #expect(f.engine.previews.isEmpty)
        #expect(f.engine.drops.isEmpty)

        f.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: f.start)
        f.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: f.edge)
        f.monitor.handleEvent(type: .leftMouseUp, atCocoaPoint: f.edge)
        #expect(f.engine.drops.count == 1)
    }

    @Test(arguments: [false, true])
    func enteringFullScreenCancelsCapturedGesture(wasDragging: Bool) throws {
        let f = try MonitorFixture()
        defer { f.cleanUp() }
        f.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: f.start)
        if wasDragging { f.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: f.edge) }
        let previews = f.engine.previews.count
        f.frames.isFullScreen = true
        f.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: f.edge)
        f.frames.isFullScreen = false
        f.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: f.edge)
        f.monitor.handleEvent(type: .leftMouseUp, atCocoaPoint: f.edge)
        #expect(f.engine.previews.count == previews)
        #expect(f.engine.drops.isEmpty)
    }

    @Test func enteringFullScreenImmediatelyBeforeReleaseCancelsDrop() throws {
        let f = try MonitorFixture()
        defer { f.cleanUp() }
        f.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: f.start)
        f.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: f.edge)
        f.frames.isFullScreen = true
        f.monitor.handleEvent(type: .leftMouseUp, atCocoaPoint: f.edge)
        #expect(f.engine.drops.isEmpty)
    }

    @Test func acceptedGestureUsesOneCandidateAndTheSnappingInterfaceForPreviewAndRelease() throws {
        let fixture = try MonitorFixture()
        defer { fixture.cleanUp() }
        let monitor = fixture.monitor

        monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: fixture.start)
        monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: fixture.start.offsetBy(dx: 10))
        #expect(fixture.engine.previews.isEmpty)
        monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: fixture.start.offsetBy(dx: 14))
        monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: fixture.edge)
        monitor.handleEvent(type: .leftMouseUp, atCocoaPoint: fixture.edge)

        #expect(fixture.access.hitTests == 1)
        #expect(fixture.engine.previews.last == fixture.edgeZone)
        #expect(fixture.engine.drops.count == 1)
        #expect(fixture.engine.drops.first?.window === fixture.window)
        #expect(fixture.engine.drops.first?.zone == fixture.edgeZone)
        #expect(fixture.engine.drops.first?.exact == false)
        #expect(fixture.engine.cancellations > 0)
    }

    @Test(arguments: [true, false], [true, false])
    func detachedTabRequiresMatchingFocusAndHitAtRelease(sameApp: Bool, focused: Bool) throws {
        let f = try MonitorFixture()
        defer { f.cleanUp() }
        f.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: f.start)
        f.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: f.edge)

        // Model the original staying on a different display from the drop.
        f.frames.frame = f.frames.frame?.offsetBy(dx: -f.screen.frame.width, dy: 0)
        let frame = CGRect(x: f.edge.x - 100, y: f.edge.y - 380, width: 600, height: 400)
        let tab = WindowElement(
            element: AXUIElementCreateSystemWide(), pid: f.window.pid + (sameApp ? 0 : 1),
            frameAccess: MonitorTestFrameAccess(frame: ScreenGeometry.cocoaToAX(
                cocoaRect: frame, primaryScreenHeight: f.screen.frame.height
            )), identity: UUID()
        )
        f.access.setFront(tab, focused: focused)
        f.monitor.handleEvent(type: .leftMouseUp, atCocoaPoint: f.edge)
        if sameApp && focused {
            #expect(f.engine.drops.first?.window === tab)
            #expect(f.engine.drops.first?.zone == f.edgeZone)
        } else {
            #expect(f.engine.drops.first?.window !== tab)
        }
    }

    @Test func rejectedGestureCannotSnapAndReleaseAdmitsTheNextGesture() throws {
        let fixture = try MonitorFixture()
        defer { fixture.cleanUp() }
        fixture.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: fixture.body)
        fixture.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: fixture.start)
        fixture.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: fixture.edge)
        fixture.monitor.handleEvent(type: .leftMouseUp, atCocoaPoint: fixture.edge)
        #expect(fixture.engine.previews.isEmpty)
        #expect(fixture.engine.drops.isEmpty)
        #expect(fixture.access.hitTests == 1)

        fixture.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: fixture.start)
        fixture.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: fixture.start.offsetBy(dx: 14))
        fixture.monitor.handleEvent(type: .leftMouseUp, atCocoaPoint: fixture.start.offsetBy(dx: 14))
        #expect(fixture.engine.drops.count == 1)
        #expect(fixture.engine.drops.first?.zone == nil)
        #expect(fixture.access.hitTests == 2)
    }

    @Test func pauseResumeDiscardsTheOldGestureUntilMouseUp() throws {
        let fixture = try MonitorFixture()
        defer { fixture.cleanUp() }
        fixture.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: fixture.start)
        fixture.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: fixture.start.offsetBy(dx: 14))
        let observationsBeforePause = fixture.discovery.snapshots
        fixture.monitor.isMasterEnabled = false
        fixture.monitor.isMasterEnabled = true
        fixture.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: fixture.edge)
        fixture.monitor.handleEvent(type: .leftMouseUp, atCocoaPoint: fixture.edge)
        #expect(fixture.engine.drops.isEmpty)
        #expect(fixture.engine.previews.isEmpty)

        fixture.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: fixture.start)
        fixture.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: fixture.start.offsetBy(dx: 14))
        fixture.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: fixture.edge)
        fixture.monitor.handleEvent(type: .leftMouseUp, atCocoaPoint: fixture.edge)
        #expect(fixture.engine.drops.count == 1)
        #expect(fixture.access.hitTests == 2)
        #expect(fixture.discovery.snapshots == observationsBeforePause + 1)
    }

    @Test func dividerSuppressionAndStopDiscardTheCapturedWindow() throws {
        let fixture = try MonitorFixture()
        defer { fixture.cleanUp() }
        fixture.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: fixture.start)
        fixture.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: fixture.start.offsetBy(dx: 14))

        let state = fixture.pairing.state(for: fixture.screen)
        let dividerView = try #require(state.dividerWindow.contentView)
        let event = try #require(NSEvent.mouseEvent(
            with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ))
        dividerView.mouseDown(with: event)
        #expect(fixture.pairing.isDraggingDivider)
        fixture.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: fixture.edge)
        state.dividerWindow.orderOut(nil)
        fixture.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: fixture.edge)
        fixture.monitor.handleEvent(type: .leftMouseUp, atCocoaPoint: fixture.edge)
        #expect(fixture.engine.drops.isEmpty)

        fixture.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: fixture.start)
        fixture.monitor.stopMonitoring()
        fixture.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: fixture.start.offsetBy(dx: 14))
        fixture.monitor.handleEvent(type: .leftMouseUp, atCocoaPoint: fixture.edge)
        #expect(fixture.engine.drops.isEmpty)
        #expect(fixture.access.hitTests == 3)
    }

    @Test func missingDisplayDuringMovementDiscardsThePreviouslySelectedTarget() throws {
        let fixture = try MonitorFixture()
        defer { fixture.cleanUp() }
        fixture.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: fixture.start)
        fixture.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: fixture.edge)
        #expect(fixture.engine.previews.last == fixture.edgeZone)
        let cancellations = fixture.engine.cancellations

        fixture.screens.isConnected = false
        fixture.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: fixture.edge)
        fixture.monitor.handleEvent(type: .leftMouseUp, atCocoaPoint: fixture.edge)
        #expect(fixture.engine.drops.isEmpty)
        #expect(fixture.engine.cancellations > cancellations)
    }

    @Test func optionModifierCannotReviveAPreviewUsingAFallbackDisplay() throws {
        let f = try MonitorFixture()
        defer { f.cleanUp() }
        f.monitor.isOptionSnapEnabled = true
        f.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: f.start)
        f.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: f.edge)
        let previews = f.engine.previews.count
        f.screens.returnsFallbackAfterDisconnection = true
        f.screens.isConnected = false
        f.monitor.handleEvent(type: .flagsChanged, atCocoaPoint: .zero, flags: .maskAlternate)
        #expect(f.engine.previews.count == previews)
        f.monitor.handleEvent(type: .leftMouseUp, atCocoaPoint: f.edge, flags: .maskAlternate)
        #expect(f.engine.drops.isEmpty)
    }

    @Test func removedDisplayAtReleaseCannotUseTheRetainedPreviewScreen() throws {
        let fixture = try MonitorFixture()
        defer { fixture.cleanUp() }
        fixture.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: fixture.start)
        fixture.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: fixture.edge)
        #expect(fixture.engine.previews.last == fixture.edgeZone)

        fixture.screens.isConnected = false
        fixture.monitor.handleEvent(type: .leftMouseUp, atCocoaPoint: fixture.edge)
        #expect(fixture.engine.drops.isEmpty)
    }

    @Test func tapRecoveryWhileIdleStartsFreshButCancelsAnActiveHeldGesture() throws {
        let fixture = try MonitorFixture()
        defer { fixture.cleanUp() }
        fixture.monitor.handleEvent(type: .tapDisabledByTimeout, atCocoaPoint: .zero)
        fixture.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: fixture.start)
        fixture.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: fixture.edge)
        fixture.monitor.handleEvent(type: .leftMouseUp, atCocoaPoint: fixture.edge)
        #expect(fixture.engine.drops.count == 1)

        fixture.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: fixture.start)
        fixture.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: fixture.start.offsetBy(dx: 14))
        fixture.monitor.handleEvent(type: .tapDisabledByUserInput, atCocoaPoint: .zero)
        fixture.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: fixture.edge)
        fixture.monitor.handleEvent(type: .leftMouseUp, atCocoaPoint: fixture.edge)
        #expect(fixture.engine.drops.count == 1)

        fixture.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: fixture.start)
        fixture.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: fixture.edge)
        fixture.monitor.handleEvent(type: .leftMouseUp, atCocoaPoint: fixture.edge)
        #expect(fixture.engine.drops.count == 2)
    }
}

@MainActor
private final class MonitorFixture {
    let screen: NSScreen
    let window: WindowElement
    let frames: MonitorTestFrameAccess
    let access: MonitorTestAccessibility
    let engine: MonitorTestSnapEngine
    let discovery: MonitorTestDiscovery
    let screens: MonitorTestScreens
    let pairing: PairedResizeManager
    let monitor: GlobalEventMonitor
    let start: CGPoint
    let body: CGPoint
    let edge: CGPoint
    let edgeZone: SnapZone
    private let preferences: [String: Any]
    private static let keys = ["MacSnap.isMasterEnabled", "MacSnap.isTopSnapBarEnabled", "MacSnap.isEdgeSnapEnabled", "MacSnap.isDividerEnabled", "MacSnap.isOptionSnapEnabled"]

    init() throws {
        _ = NSApplication.shared
        screen = try #require(NSScreen.screens.first, "Native event-shell integration needs a display; DragRecognitionTests remain display-independent")
        preferences = Dictionary(uniqueKeysWithValues: Self.keys.compactMap { key in
            UserDefaults.standard.object(forKey: key).map { (key, $0) }
        })
        let visible = screen.visibleFrame
        let frame = CGRect(
            x: visible.minX + visible.width * 0.15, y: visible.minY + visible.height * 0.15,
            width: visible.width * 0.5, height: visible.height * 0.5
        )
        start = CGPoint(x: frame.midX, y: frame.maxY - 20)
        body = CGPoint(x: frame.midX, y: frame.midY)
        edge = CGPoint(x: visible.minX + 1, y: visible.midY)
        edgeZone = screen.isPortrait ? .middleThird : .leftHalf
        frames = MonitorTestFrameAccess(frame: ScreenGeometry.cocoaToAX(cocoaRect: frame, primaryScreenHeight: screen.frame.height))
        window = WindowElement(element: AXUIElementCreateSystemWide(), pid: ProcessInfo.processInfo.processIdentifier + 1, frameAccess: frames, identity: UUID())
        access = MonitorTestAccessibility(window: window)
        engine = MonitorTestSnapEngine()
        discovery = MonitorTestDiscovery()
        screens = MonitorTestScreens(screen: screen)
        pairing = PairedResizeManager(screenService: screens, accessibilityService: access, windowDiscovery: discovery, isMasterEnabled: { true })
        pairing.isDividerEnabled = true
        monitor = GlobalEventMonitor(screenService: screens, accessibilityService: access, snapEngine: engine, pairingManager: pairing)
        monitor.isMasterEnabled = true
        monitor.isOptionSnapEnabled = false
        monitor.isTopSnapBarEnabled = false
        monitor.isEdgeSnapEnabled = true
        engine.cancellations = 0
    }

    func cleanUp() {
        monitor.stopMonitoring()
        pairing.clearPairing()
        for key in Self.keys {
            if let value = preferences[key] { UserDefaults.standard.set(value, forKey: key) }
            else { UserDefaults.standard.removeObject(forKey: key) }
        }
    }
}

private extension CGPoint {
    func offsetBy(dx: CGFloat) -> CGPoint { CGPoint(x: x + dx, y: y) }
}

private final class MonitorTestFrameAccess: WindowFrameAccess, @unchecked Sendable {
    private var storedFrame: CGRect?
    private let lock = NSLock()
    private var fullScreen = false
    private var resizable = true
    private var resizableReadCount = 0
    init(frame: CGRect) { self.storedFrame = frame }
    var resizableReads: Int { lock.withLock { resizableReadCount } }
    var frame: CGRect? {
        get { lock.withLock { storedFrame } }
        set { lock.withLock { storedFrame = newValue } }
    }
    var isFullScreen: Bool {
        get { lock.withLock { fullScreen } }
        set { lock.withLock { fullScreen = newValue } }
    }
    var isResizable: Bool {
        get {
            lock.withLock {
                resizableReadCount += 1
                return resizable
            }
        }
        set { lock.withLock { resizable = newValue } }
    }
    func setFrame(_ frame: CGRect) -> Bool { false }
}

/// Every mutable field of this scripted screen adapter is protected by the lock.
private final class MonitorTestScreens: ScreenServiceProtocol, @unchecked Sendable {
    let screen: NSScreen
    private let lock = NSLock()
    private var connected = true
    private var fallback = false
    var returnsFallbackAfterDisconnection: Bool {
        get { lock.withLock { fallback } }
        set { lock.withLock { fallback = newValue } }
    }
    init(screen: NSScreen) { self.screen = screen }
    var isConnected: Bool {
        get { lock.withLock { connected } }
        set { lock.withLock { connected = newValue } }
    }
    var screens: [NSScreen] { isConnected ? [screen] : [] }
    var primaryScreen: NSScreen? { isConnected ? screen : nil }
    var primaryScreenHeight: CGFloat { isConnected || returnsFallbackAfterDisconnection ? screen.frame.height : 0 }
    func screenContaining(point: CGPoint) -> NSScreen? { isConnected || returnsFallbackAfterDisconnection ? screen : nil }
    func screenContaining(rect: CGRect) -> NSScreen? { isConnected ? screen : nil }
}

private final class MonitorTestAccessibility: AccessibilityServiceProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private var hitTestCount = 0
    private let window: WindowElement
    init(window: WindowElement) { self.window = window }
    var hitTests: Int { lock.withLock { hitTestCount } }
    func isAccessibilityGranted(promptIfNeeded: Bool) -> Bool { true }
    private var replacement: WindowElement?
    private var replacementFocused = false
    func setFront(_ front: WindowElement, focused: Bool) {
        lock.withLock {
            replacement = front
            replacementFocused = focused
        }
    }
    func getFocusedWindow() -> WindowElement? {
        lock.withLock { replacementFocused ? replacement : window }
    }
    func getWindowUnderPoint(_ point: CGPoint) -> WindowElement? {
        lock.withLock {
            hitTestCount += 1
            return replacement ?? window
        }
    }
}

@MainActor
private final class MonitorTestDiscovery: WindowDiscovering {
    private(set) var snapshots = 0
    func snapshot(primaryScreenHeight: CGFloat) -> WindowSnapshot? {
        snapshots += 1
        return WindowSnapshot(windows: []) { _ in nil }
    }
    func window(atCocoaPoint point: CGPoint, excluding: WindowElement?, primaryScreenHeight: CGFloat) -> WindowElement? { nil }
}

@MainActor
private final class MonitorTestSnapEngine: WindowSnappingProtocol {
    struct Drop {
        let window: WindowElement?
        let zone: SnapZone?
        let exact: Bool
    }
    var suppressPreview = false
    var previews: [SnapZone] = []
    var drops: [Drop] = []
    var cancellations = 0
    func snapFocusedWindow(to zone: SnapZone) {}
    func snapWindow(_ window: WindowElement, to zone: SnapZone, on screen: NSScreen, forceExactSize: Bool) {}
    func previewRect(for window: WindowElement, to zone: SnapZone, on screen: NSScreen, forceExactSize: Bool) -> CGRect? {
        previews.append(zone)
        if suppressPreview { return nil }
        return zone.targetRect(for: screen.visibleFrame)
    }
    func completeDrag(window: WindowElement?, zone: SnapZone?, screen: NSScreen?, forceExactSize: Bool) {
        drops.append(Drop(window: window, zone: zone, exact: forceExactSize))
    }
    func cancelPendingOperations() { cancellations += 1 }
}


extension GlobalEventMonitorIntegrationTests {
    @Test func auditUC09NativeCornerResizeMustNotOpenSnapBar() throws {
        let existing = Set(NSApplication.shared.windows.map(ObjectIdentifier.init))
        let f = try MonitorFixture()
        defer { f.cleanUp() }
        let bar = try #require(NSApplication.shared.windows
            .filter { !existing.contains(ObjectIdentifier($0)) }
            .compactMap { $0 as? SnapLayoutBarWindow }.first)
        f.monitor.isTopSnapBarEnabled = true
        let height = f.screen.frame.height
        let initial = try #require(f.window.cocoaFrame(primaryScreenHeight: height))
        let start = CGPoint(x: initial.maxX - 1, y: initial.maxY - 1)
        f.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: start)
        // Resizing the upper-right corner changes size while the lower-left stays fixed.
        // This is scripted input, not a claim about event delivery in every native app.
        let resized = CGRect(x: initial.minX, y: initial.minY,
                             width: initial.width + 40, height: initial.height + 40)
        f.frames.frame = ScreenGeometry.cocoaToAX(cocoaRect: resized, primaryScreenHeight: height)
        let end = CGPoint(x: resized.maxX - 1, y: resized.maxY - 1)
        f.monitor.handleEvent(type: .leftMouseDragged, atCocoaPoint: end)
        #expect(bar.presentationState == .hidden)
        f.monitor.handleEvent(type: .leftMouseUp, atCocoaPoint: end)
        #expect(f.engine.drops.isEmpty)
    }
}
