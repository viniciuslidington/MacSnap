import ApplicationServices
import CoreGraphics
import Foundation

/// The internal seam for window frame I/O. Coordinates use the Accessibility convention.
protocol WindowFrameAccess: Sendable {
    var frame: CGRect? { get }
    var freshFrame: CGRect? { get }
    var axSize: CGSize? { get }
    var isFullScreen: Bool { get }
    var isResizable: Bool { get }
    var sizeLimits: WindowSizeLimits { get }
    /// Acceptance of the native writes does not imply that the application reached the target.
    func setFrame(_ frame: CGRect) -> Bool
}

extension WindowFrameAccess {
    var freshFrame: CGRect? { frame }
    var axSize: CGSize? { frame?.size }
    var sizeLimits: WindowSizeLimits { .init() }
}

/// Native Accessibility frame adapter with batched attribute reads and short monotonic TTL caching.
/// AppKit callers serialize user interactions on the main actor; tests substitute a locked adapter.
final class AXWindowFrameAccess: WindowFrameAccess, @unchecked Sendable {
    private static let readTimeoutSeconds: Float = 0.15
    private static let writeTimeoutSeconds: Float = 0.35
    private static let shortCacheTTL: TimeInterval = 0.08
    private static let limitsCacheTTL: TimeInterval = 0.5

    nonisolated(unsafe) private static let frameAttributes: CFArray = [
        kAXPositionAttribute as CFString,
        kAXSizeAttribute as CFString
    ] as CFArray

    nonisolated(unsafe) private static let sizeLimitAttributes: CFArray = [
        "AXMinSize" as CFString,
        "AXMinimumSize" as CFString,
        "AXMaxSize" as CFString,
        "AXMaximumSize" as CFString
    ] as CFArray

    private struct CacheState {
        var generation: UInt64 = 0
        var hasFrame = false
        var frame: CGRect?
        var frameTimestamp: TimeInterval = 0
        var hasFullScreen = false
        var isFullScreen = false
        var fullScreenTimestamp: TimeInterval = 0
        var hasResizable = false
        var isResizable = false
        var resizableTimestamp: TimeInterval = 0
        var hasSizeLimits = false
        var sizeLimits = WindowSizeLimits()
        var sizeLimitsTimestamp: TimeInterval = 0
    }

    private let element: AXUIElement
    private let lock = NSLock()
    private var cache = CacheState()

    init(element: AXUIElement) {
        self.element = element
        AXUIElementSetMessagingTimeout(element, Self.readTimeoutSeconds)
    }

    var frame: CGRect? { readFrame(allowCache: true) }
    var freshFrame: CGRect? { readFrame(allowCache: false) }

    private func readFrame(allowCache: Bool) -> CGRect? {
        let now = ProcessInfo.processInfo.systemUptime
        let startGen: UInt64 = lock.withLock {
            if allowCache && cache.hasFrame && now - cache.frameTimestamp < Self.shortCacheTTL {
                return UInt64.max
            }
            return cache.generation
        }
        if startGen == UInt64.max {
            return lock.withLock { cache.frame }
        }

        var batchedValues: CFArray?
        var rect: CGRect?
        if AXUIElementCopyMultipleAttributeValues(
            element,
            Self.frameAttributes,
            AXCopyMultipleAttributeOptions(rawValue: 0),
            &batchedValues
        ) == .success,
           let values = batchedValues,
           CFArrayGetCount(values) == 2,
           let point = Self.point(from: AccessibilityService.cfValue(at: 0, in: values)),
           let dimensions = Self.size(from: AccessibilityService.cfValue(at: 1, in: values)) {
            let candidate = CGRect(origin: point, size: dimensions)
            if Self.isUsable(candidate) {
                rect = candidate
            }
        }

        let completedAt = ProcessInfo.processInfo.systemUptime
        lock.withLock {
            guard cache.generation == startGen else { return }
            cache.hasFrame = true
            cache.frame = rect
            cache.frameTimestamp = completedAt
        }
        return rect
    }

    var axSize: CGSize? {
        let now = ProcessInfo.processInfo.systemUptime
        if let cached = lock.withLock({ () -> CGSize?? in
            guard cache.hasFrame, now - cache.frameTimestamp < Self.shortCacheTTL else { return nil }
            return .some(cache.frame?.size)
        }) {
            return cached
        }

        var sizeValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeValue) == .success,
              let size = Self.size(from: sizeValue),
              size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else {
            return nil
        }
        return size
    }

    var isFullScreen: Bool {
        let now = ProcessInfo.processInfo.systemUptime
        let startGen: UInt64 = lock.withLock {
            if cache.hasFullScreen && now - cache.fullScreenTimestamp < Self.shortCacheTTL {
                return UInt64.max
            }
            return cache.generation
        }
        if startGen == UInt64.max {
            return lock.withLock { cache.isFullScreen }
        }

        var value: CFTypeRef?
        // AXFullScreen has no SDK constant and is not exposed by every application.
        // Unsupported attributes retain the normal AX size-capability check.
        let fullScreen = AXUIElementCopyAttributeValue(element, "AXFullScreen" as CFString, &value) == .success
            && (value as? Bool) == true

        let completedAt = ProcessInfo.processInfo.systemUptime
        lock.withLock {
            guard cache.generation == startGen else { return }
            cache.hasFullScreen = true
            cache.isFullScreen = fullScreen
            cache.fullScreenTimestamp = completedAt
        }
        return fullScreen
    }

    var isResizable: Bool {
        let now = ProcessInfo.processInfo.systemUptime
        let startGen: UInt64 = lock.withLock {
            if cache.hasResizable && now - cache.resizableTimestamp < Self.shortCacheTTL {
                return UInt64.max
            }
            return cache.generation
        }
        if startGen == UInt64.max {
            return lock.withLock { cache.isResizable }
        }

        var settable: DarwinBoolean = false
        let resizable = AXUIElementIsAttributeSettable(element, kAXSizeAttribute as CFString, &settable) == .success
            && settable.boolValue

        let completedAt = ProcessInfo.processInfo.systemUptime
        lock.withLock {
            guard cache.generation == startGen else { return }
            cache.hasResizable = true
            cache.isResizable = resizable
            cache.resizableTimestamp = completedAt
        }
        return resizable
    }

    var sizeLimits: WindowSizeLimits {
        let now = ProcessInfo.processInfo.systemUptime
        let startGen: UInt64 = lock.withLock {
            if cache.hasSizeLimits && now - cache.sizeLimitsTimestamp < Self.limitsCacheTTL {
                return UInt64.max
            }
            return cache.generation
        }
        if startGen == UInt64.max {
            return lock.withLock { cache.sizeLimits }
        }

        // These optional AX attributes are toolkit-specific, not a universal AX contract.
        // Missing bounds remain unknown; never infer unlimited resizing from AXSize settable.
        var limits = WindowSizeLimits()
        var batchedValues: CFArray?
        if AXUIElementCopyMultipleAttributeValues(
            element,
            Self.sizeLimitAttributes,
            AXCopyMultipleAttributeOptions(rawValue: 0),
            &batchedValues
        ) == .success,
           let values = batchedValues,
           CFArrayGetCount(values) == 4 {
            func validSize(at index: CFIndex) -> CGSize? {
                guard let size = Self.size(from: AccessibilityService.cfValue(at: index, in: values)),
                      size.width.isFinite, size.height.isFinite,
                      size.width >= 0, size.height >= 0 else { return nil }
                return size
            }
            limits = WindowSizeLimits(
                minimum: validSize(at: 0) ?? validSize(at: 1),
                maximum: validSize(at: 2) ?? validSize(at: 3)
            )
        }

        let completedAt = ProcessInfo.processInfo.systemUptime
        lock.withLock {
            guard cache.generation == startGen else { return }
            cache.hasSizeLimits = true
            cache.sizeLimits = limits
            cache.sizeLimitsTimestamp = completedAt
        }
        return limits
    }

    func setFrame(_ frame: CGRect) -> Bool {
        guard Self.isUsable(frame) else { return false }
        invalidateCache()
        guard !isFullScreen else { return false }

        var origin = frame.origin
        var size = frame.size
        guard let positionValue = AXValueCreate(.cgPoint, &origin),
              let sizeValue = AXValueCreate(.cgSize, &size) else { return false }

        AXUIElementSetMessagingTimeout(element, Self.writeTimeoutSeconds)
        defer { AXUIElementSetMessagingTimeout(element, Self.readTimeoutSeconds) }

        // Move before resizing to avoid clamping expansion against the previous position.
        // Every write must be accepted; failed native calls must not register a successful snap.
        func apply() -> Bool {
            guard AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, positionValue) == .success else { return false }
            return AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, sizeValue) == .success
        }
        guard apply() else {
            invalidateCache()
            return false
        }
        invalidateCache()
        guard let observed = self.frame else { return false }
        if abs(observed.minX - frame.minX) > 4 || abs(observed.minY - frame.minY) > 4
            || abs(observed.width - frame.width) > 4 || abs(observed.height - frame.height) > 4 {
            let retried = apply()
            invalidateCache()
            return retried
        }
        return true
    }

    private func invalidateCache() {
        lock.withLock {
            cache.generation &+= 1
            cache.hasFrame = false
            cache.frame = nil
            cache.hasFullScreen = false
            cache.hasResizable = false
            cache.hasSizeLimits = false
        }
    }

    static func isUsable(_ frame: CGRect) -> Bool {
        frame.origin.x.isFinite && frame.origin.y.isFinite
            && frame.width.isFinite && frame.height.isFinite
            && frame.width > 0 && frame.height > 0
    }

    static func point(from value: CFTypeRef?) -> CGPoint? {
        guard let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        // CF type identity was verified before the bridge cast.
        let axValue = value as! AXValue
        guard AXValueGetType(axValue) == .cgPoint else { return nil }
        var point = CGPoint.zero
        return AXValueGetValue(axValue, .cgPoint, &point) ? point : nil
    }

    static func size(from value: CFTypeRef?) -> CGSize? {
        guard let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        let axValue = value as! AXValue
        guard AXValueGetType(axValue) == .cgSize else { return nil }
        var size = CGSize.zero
        return AXValueGetValue(axValue, .cgSize, &size) ? size : nil
    }
}
