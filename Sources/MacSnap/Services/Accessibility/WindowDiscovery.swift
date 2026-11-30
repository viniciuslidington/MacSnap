import Cocoa
import ApplicationServices

/// One normal on-screen window, expressed in Cocoa coordinates and front-to-back list order.
public struct WindowObservation: Sendable {
    public let windowID: CGWindowID
    public let pid: pid_t
    public let frame: CGRect

    public init(windowID: CGWindowID, pid: pid_t, frame: CGRect) {
        self.windowID = windowID
        self.pid = pid
        self.frame = frame
    }
}

/// A short-lived observation. Resolution is cached within this observation, never across gestures.
/// WindowServer and AX are separate observations; this does not claim an atomic system snapshot.
@MainActor
public final class WindowSnapshot {
    public let windows: [WindowObservation]
    private let resolver: (WindowObservation) -> WindowElement?
    private var resolved: [CGWindowID: WindowElement] = [:]
    private var unresolved: Set<CGWindowID> = []

    public init(windows: [WindowObservation], resolver: @escaping (WindowObservation) -> WindowElement?) {
        self.windows = windows
        self.resolver = resolver
    }

    public func element(for observation: WindowObservation) -> WindowElement? {
        guard let observed = windows.first(where: { $0.windowID == observation.windowID && $0.pid == observation.pid }) else { return nil }
        if let cached = resolved[observation.windowID] { return cached }
        guard !unresolved.contains(observation.windowID) else { return nil }
        guard let element = resolver(observed), element.pid == observation.pid,
              !resolved.values.contains(where: { $0.isSameWindow(as: element) }) else {
            unresolved.insert(observation.windowID)
            return nil
        }
        resolved[observation.windowID] = element
        return element
    }

    public func isOccluded(at point: CGPoint, pairedFirst: WindowElement, pairedSecond: WindowElement) -> Bool {
        guard let frontmost = windows.first(where: { $0.frame.insetBy(dx: -4, dy: -4).contains(point) }) else { return false }
        if frontmost.pid != pairedFirst.pid && frontmost.pid != pairedSecond.pid {
            return true
        }
        // Unknown windows must not make an interactive divider cover an unrelated app.
        guard let element = element(for: frontmost) else { return true }
        return !element.isSameWindow(as: pairedFirst) && !element.isSameWindow(as: pairedSecond)
    }
}

@MainActor
public protocol WindowDiscovering {
    /// nil means unavailable, while an empty snapshot is a successful observation of no windows.
    func snapshot(primaryScreenHeight: CGFloat) -> WindowSnapshot?
    func window(atCocoaPoint point: CGPoint, excluding: WindowElement?, primaryScreenHeight: CGFloat) -> WindowElement?
    func windowAndFrame(atCocoaPoint point: CGPoint, excluding: WindowElement?, primaryScreenHeight: CGFloat) -> (window: WindowElement, frame: CGRect)?
    func invalidateSnapshotCache()
}

public extension WindowDiscovering {
    func windowAndFrame(atCocoaPoint point: CGPoint, excluding: WindowElement?, primaryScreenHeight: CGFloat) -> (window: WindowElement, frame: CGRect)? {
        guard let window = window(atCocoaPoint: point, excluding: excluding, primaryScreenHeight: primaryScreenHeight),
              let frame = window.cocoaFrame(primaryScreenHeight: primaryScreenHeight) else { return nil }
        return (window, frame)
    }

    func invalidateSnapshotCache() {}
}

/// Concentrates native window enumeration, ordering, conversion and element reconciliation.
@MainActor
public final class NativeWindowDiscovery: WindowDiscovering {
    public static let shared = NativeWindowDiscovery()
    private static let productionSnapshotCacheTTL: TimeInterval = 0.06

    private let accessibilityService: any AccessibilityServiceProtocol
    private let currentProcessID: pid_t
    private let observationsProvider: (CGFloat) -> [WindowObservation]?
    private let applicationWindows: (pid_t) -> [WindowElement]
    private let snapshotCacheTTL: TimeInterval
    private var cachedSnapshot: WindowSnapshot?
    private var cachedSnapshotHeight: CGFloat = 0
    private var cachedSnapshotTimestamp: TimeInterval = 0

    public init(
        accessibilityService: any AccessibilityServiceProtocol = AccessibilityService.shared,
        currentProcessID: pid_t = ProcessInfo.processInfo.processIdentifier
    ) {
        self.accessibilityService = accessibilityService
        self.currentProcessID = currentProcessID
        self.snapshotCacheTTL = Self.productionSnapshotCacheTTL
        self.observationsProvider = { primaryScreenHeight in
            Self.nativeObservations(currentProcessID: currentProcessID, primaryScreenHeight: primaryScreenHeight)
        }
        self.applicationWindows = NativeObservationResolver.windows(for:)
    }

    /// Observation adapters used by deterministic tests, without making them caller configuration.
    init(
        accessibilityService: any AccessibilityServiceProtocol,
        currentProcessID: pid_t,
        windowInfo: @escaping () -> [[String: Any]]?,
        applicationWindows: @escaping (pid_t) -> [WindowElement]
    ) {
        self.accessibilityService = accessibilityService
        self.currentProcessID = currentProcessID
        self.snapshotCacheTTL = 0
        self.observationsProvider = { primaryScreenHeight in
            guard let info = windowInfo() else { return nil }
            return info.compactMap { entry -> WindowObservation? in
                guard (entry[kCGWindowLayer as String] as? Int) == 0,
                      let pid = entry[kCGWindowOwnerPID as String] as? pid_t,
                      pid != 0, pid != currentProcessID,
                      let windowID = entry[kCGWindowNumber as String] as? CGWindowID, windowID != 0,
                      let dictionary = entry[kCGWindowBounds as String] as? [String: Any],
                      let axFrame = CGRect(dictionaryRepresentation: dictionary as CFDictionary),
                      AXWindowFrameAccess.isUsable(axFrame) else { return nil }
                let frame = ScreenGeometry.axToCocoa(axRect: axFrame, primaryScreenHeight: primaryScreenHeight)
                return WindowObservation(windowID: windowID, pid: pid, frame: frame)
            }
        }
        self.applicationWindows = applicationWindows
    }

    public func invalidateSnapshotCache() {
        cachedSnapshot = nil
        cachedSnapshotHeight = 0
        cachedSnapshotTimestamp = 0
    }

    public func snapshot(primaryScreenHeight: CGFloat) -> WindowSnapshot? {
        guard primaryScreenHeight.isFinite, primaryScreenHeight > 0 else { return nil }
        if snapshotCacheTTL > 0,
           let cached = cachedSnapshot,
           cachedSnapshotHeight == primaryScreenHeight,
           ProcessInfo.processInfo.systemUptime - cachedSnapshotTimestamp < snapshotCacheTTL {
            return cached
        }
        guard let observations = observationsProvider(primaryScreenHeight) else {
            invalidateSnapshotCache()
            return nil
        }
        let resolver = NativeObservationResolver(primaryScreenHeight: primaryScreenHeight, applicationWindows: applicationWindows)
        let result = WindowSnapshot(windows: observations) { observation in
            resolver.element(for: observation)
        }
        if snapshotCacheTTL > 0 {
            cachedSnapshot = result
            cachedSnapshotHeight = primaryScreenHeight
            cachedSnapshotTimestamp = ProcessInfo.processInfo.systemUptime
        }
        return result
    }

    public func window(atCocoaPoint point: CGPoint, excluding: WindowElement?, primaryScreenHeight: CGFloat) -> WindowElement? {
        windowAndFrame(atCocoaPoint: point, excluding: excluding, primaryScreenHeight: primaryScreenHeight)?.window
    }

    public func windowAndFrame(atCocoaPoint point: CGPoint, excluding: WindowElement?, primaryScreenHeight: CGFloat) -> (window: WindowElement, frame: CGRect)? {
        guard point.x.isFinite, point.y.isFinite,
              primaryScreenHeight.isFinite, primaryScreenHeight > 0 else { return nil }
        let axPoint = ScreenGeometry.cocoaPointToAX(cocoaPoint: point, primaryScreenHeight: primaryScreenHeight)
        if let candidate = accessibilityService.getWindowUnderPoint(axPoint) {
            if candidate.isDesktopWindow { return nil }
            if candidate.pid != 0, candidate.pid != currentProcessID,
               let candidateFrame = candidate.cocoaFrame(primaryScreenHeight: primaryScreenHeight),
               candidateFrame.insetBy(dx: -4, dy: -4).contains(point),
               excluding.map({ !candidate.isSameWindow(as: $0) }) ?? true {
                return (candidate, candidateFrame)
            }
        }
        // Hit testing may identify the excluded window or one of MacSnap's own panels.
        // AX window lists also include minimized/off-Space windows: only consider visible records.
        guard let excluding, excluding.pid != 0, excluding.pid != currentProcessID,
              let visible = snapshot(primaryScreenHeight: primaryScreenHeight) else { return nil }
        for observation in visible.windows where observation.pid == excluding.pid && observation.frame.contains(point) {
            if let candidate = visible.element(for: observation),
               !candidate.isSameWindow(as: excluding), !candidate.isDesktopWindow {
                return (candidate, observation.frame)
            }
        }
        return nil
    }

    private static func nativeObservations(currentProcessID: pid_t, primaryScreenHeight: CGFloat) -> [WindowObservation]? {
        guard let cfList = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) else {
            return nil
        }
        let count = CFArrayGetCount(cfList)
        var observations: [WindowObservation] = []
        observations.reserveCapacity(count)
        for index in 0..<count {
            guard let dict = AccessibilityService.cfDictionary(at: index, in: cfList),
                  AccessibilityService.cfInt(forKey: kCGWindowLayer, in: dict) == 0,
                  let pid = AccessibilityService.cfPid(forKey: kCGWindowOwnerPID, in: dict),
                  pid != 0, pid != currentProcessID,
                  let windowID = AccessibilityService.cfWindowID(forKey: kCGWindowNumber, in: dict),
                  let axFrame = AccessibilityService.cfRect(forKey: kCGWindowBounds, in: dict),
                  AXWindowFrameAccess.isUsable(axFrame) else { continue }
            let frame = ScreenGeometry.axToCocoa(axRect: axFrame, primaryScreenHeight: primaryScreenHeight)
            observations.append(WindowObservation(windowID: windowID, pid: pid, frame: frame))
        }
        return observations
    }
}

@MainActor
private final class NativeObservationResolver {
    private struct Candidate {
        let window: WindowElement
        let frame: CGRect
    }
    private let primaryScreenHeight: CGFloat
    private let applicationWindows: (pid_t) -> [WindowElement]
    private var candidatesByPID: [pid_t: [Candidate]] = [:]

    init(primaryScreenHeight: CGFloat, applicationWindows: @escaping (pid_t) -> [WindowElement]) {
        self.primaryScreenHeight = primaryScreenHeight
        self.applicationWindows = applicationWindows
    }

    func element(for observation: WindowObservation) -> WindowElement? {
        let candidates: [Candidate]
        if let cached = candidatesByPID[observation.pid] {
            candidates = cached
        } else {
            candidates = applicationWindows(observation.pid).compactMap { window in
                guard let frame = window.cocoaFrame(primaryScreenHeight: primaryScreenHeight) else { return nil }
                return Candidate(window: window, frame: frame)
            }
            candidatesByPID[observation.pid] = candidates
        }
        var bestWindow: WindowElement?
        var bestDistance = CGFloat.greatestFiniteMagnitude
        var secondDistance = CGFloat.greatestFiniteMagnitude
        for candidate in candidates {
            let d = distance(candidate.frame, observation.frame)
            if d < bestDistance {
                secondDistance = bestDistance
                bestDistance = d
                bestWindow = candidate.window
            } else if d < secondDistance {
                secondDistance = d
            }
        }
        guard let closest = bestWindow, bestDistance < 60 else { return nil }
        // Equal or near-equal geometries cannot establish individual window identity.
        if secondDistance < .greatestFiniteMagnitude, abs(secondDistance - bestDistance) < 1 { return nil }
        return closest
    }

    private func distance(_ lhs: CGRect, _ rhs: CGRect) -> CGFloat {
        abs(lhs.minX - rhs.minX) + abs(lhs.minY - rhs.minY)
            + abs(lhs.width - rhs.width) + abs(lhs.height - rhs.height)
    }

    static func windows(for pid: pid_t) -> [WindowElement] {
        let application = AccessibilityService.applicationElement(for: pid)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(application, kAXWindowsAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == CFArrayGetTypeID() else { return [] }
        let cfArray = value as! CFArray
        let count = CFArrayGetCount(cfArray)
        var result: [WindowElement] = []
        result.reserveCapacity(count)
        let minimizedKey = kAXMinimizedAttribute as CFString
        for index in 0..<count {
            guard let element = AccessibilityService.element(from: AccessibilityService.cfValue(at: index, in: cfArray)) else {
                continue
            }
            AXUIElementSetMessagingTimeout(element, 0.15)
            var minimizedValue: CFTypeRef?
            if AXUIElementCopyAttributeValue(element, minimizedKey, &minimizedValue) == .success,
               (minimizedValue as? Bool) == true {
                continue
            }
            result.append(WindowElement(element: element, pid: pid))
        }
        return result
    }
}
