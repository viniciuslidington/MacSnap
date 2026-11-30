import Foundation
import Cocoa
import CoreGraphics

/// Manages display discovery and calculates screen dimensions and visibility across monitors.
public final class ScreenService: ScreenServiceProtocol, @unchecked Sendable {
    public static let shared = ScreenService()

    private struct ScreenSnapshot {
        let screens: [NSScreen]
        let primaryScreen: NSScreen?
        let primaryScreenHeight: CGFloat
        let frames: [CGRect]
        let screensByDisplayID: [CGDirectDisplayID: NSScreen]
    }

    private let lock = NSLock()
    private let notificationCenter: NotificationCenter
    private var parametersObserver: NSObjectProtocol?
    private var cachedSnapshot: ScreenSnapshot?
    private var generation: UInt64 = 0

    public convenience init() {
        self.init(notificationCenter: NotificationCenter.default)
    }

    init(notificationCenter: NotificationCenter) {
        self.notificationCenter = notificationCenter
        self.parametersObserver = notificationCenter.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.invalidateCache()
        }
    }

    deinit {
        if let parametersObserver {
            notificationCenter.removeObserver(parametersObserver)
        }
    }

    public func invalidateCache() {
        lock.withLock {
            generation &+= 1
            cachedSnapshot = nil
        }
    }

    private func currentSnapshot() -> ScreenSnapshot {
        if let cached = lock.withLock({ cachedSnapshot }) {
            return cached
        }
        let startGen = lock.withLock { generation }
        let activeScreens = NSScreen.screens
        let primary = activeScreens.first
        let primaryHeight = primary?.frame.height ?? 0.0
        var frames: [CGRect] = []
        frames.reserveCapacity(activeScreens.count)
        var byDisplayID: [CGDirectDisplayID: NSScreen] = [:]
        byDisplayID.reserveCapacity(activeScreens.count)
        for screen in activeScreens {
            frames.append(screen.frame)
            byDisplayID[screen.displayID] = screen
        }
        let built = ScreenSnapshot(
            screens: activeScreens,
            primaryScreen: primary,
            primaryScreenHeight: primaryHeight,
            frames: frames,
            screensByDisplayID: byDisplayID
        )
        return lock.withLock {
            if let existing = cachedSnapshot {
                return existing
            }
            if generation == startGen {
                cachedSnapshot = built
            }
            return built
        }
    }

    public var screens: [NSScreen] {
        currentSnapshot().screens
    }

    public var primaryScreen: NSScreen? {
        currentSnapshot().primaryScreen
    }

    public var primaryScreenHeight: CGFloat {
        currentSnapshot().primaryScreenHeight
    }

    public func screen(for displayID: CGDirectDisplayID) -> NSScreen? {
        currentSnapshot().screensByDisplayID[displayID]
    }

    public func screenContaining(point: CGPoint) -> NSScreen? {
        // In Cocoa, displays exist in the same global coordinates where mouse location resides
        let snapshot = currentSnapshot()
        for index in snapshot.screens.indices where snapshot.frames[index].contains(point) {
            return snapshot.screens[index]
        }
        return snapshot.primaryScreen
    }

    public func screenContaining(rect: CGRect) -> NSScreen? {
        // Finds the screen with the largest overlap area with the given rectangle
        let snapshot = currentSnapshot()
        var bestScreen: NSScreen?
        var maxIntersectionArea: CGFloat = 0

        for index in snapshot.screens.indices {
            let intersection = snapshot.frames[index].intersection(rect)
            let area = intersection.width * intersection.height
            if area > maxIntersectionArea {
                maxIntersectionArea = area
                bestScreen = snapshot.screens[index]
            }
        }

        return bestScreen ?? snapshot.primaryScreen
    }
}

extension NSScreen {
    /// Indicates whether the display is oriented vertically (height greater than width).
    public var isPortrait: Bool {
        return frame.height > frame.width
    }

    /// Unique numeric display identifier in macOS (CGDirectDisplayID).
    public var displayID: CGDirectDisplayID {
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        if let id = deviceDescription[key] as? NSNumber {
            return CGDirectDisplayID(id.uint32Value)
        }
        return CGDirectDisplayID(abs(frame.origin.x.hashValue ^ frame.origin.y.hashValue))
    }
}
