import Foundation
import ApplicationServices
import CoreGraphics
import Cocoa

/// Robust implementation of communication with the Apple Accessibility API,
/// with multi-level fallback support for capturing target windows even during active drags
/// or when MacSnap panels/menus are frontmost.
/// The native reference cache is synchronized; the observer token is assigned only during init.
/// The unchecked bridge permits native AppKit/CF references without exposing mutable Swift state.
public final class AccessibilityService: AccessibilityServiceProtocol, @unchecked Sendable {
    public static let shared = AccessibilityService()

    private static let messagingTimeoutSeconds: Float = 0.15
    nonisolated(unsafe) private static let underPointAttributes: CFArray = [
        kAXRoleAttribute as CFString,
        kAXWindowAttribute as CFString
    ] as CFArray

    private let systemWideElement = AXUIElementCreateSystemWide()
    private let activeAppLock = NSLock()
    private var lastActiveApp: NSRunningApplication?
    private let notificationCenter: NotificationCenter
    private var activationObserver: NSObjectProtocol?

    public convenience init() {
        self.init(notificationCenter: NSWorkspace.shared.notificationCenter)
    }

    init(notificationCenter: NotificationCenter) {
        self.notificationCenter = notificationCenter
        AXUIElementSetMessagingTimeout(systemWideElement, Self.messagingTimeoutSeconds)
        // Observes application activation to track the user's frontmost application
        // even when interacting with the MacSnap status bar menu
        activationObserver = notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notif in
            guard let app = notif.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            let myPid = ProcessInfo.processInfo.processIdentifier
            if app.processIdentifier != myPid && app.activationPolicy == .regular {
                guard let self else { return }
                self.activeAppLock.withLock { self.lastActiveApp = app }
            }
        }
    }

    deinit {
        if let activationObserver { notificationCenter.removeObserver(activationObserver) }
    }

    public func isAccessibilityGranted(promptIfNeeded: Bool) -> Bool {
        if !promptIfNeeded {
            return AXIsProcessTrusted()
        }
        let key = "AXTrustedCheckOptionPrompt" as CFString
        let options = [key: true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    /// Obtains the frontmost window using 5 levels of fault tolerance.
    public func getFocusedWindow() -> WindowElement? {
        let myPid = ProcessInfo.processInfo.processIdentifier

        // 1. Attempt to get frontmost application via Accessibility API
        var focusedAppValue: CFTypeRef?
        var targetAppElement: AXUIElement?
        var targetPid: pid_t = 0

        if AXUIElementCopyAttributeValue(systemWideElement, kAXFocusedApplicationAttribute as CFString, &focusedAppValue) == .success,
           let app = Self.element(from: focusedAppValue) {
            var pid: pid_t = 0
            AXUIElementGetPid(app, &pid)

            // If the focused application is not MacSnap itself, use it
            if pid != myPid && pid != 0 {
                AXUIElementSetMessagingTimeout(app, Self.messagingTimeoutSeconds)
                targetAppElement = app
                targetPid = pid
            }
        }

        // 2. If the focused app is MacSnap (e.g. status bar menu is open),
        // fallback to the last registered active regular application
        let previousApp = activeAppLock.withLock { lastActiveApp }
        if targetAppElement == nil, let lastApp = previousApp, !lastApp.isTerminated, lastApp.processIdentifier != myPid {
            targetPid = lastApp.processIdentifier
            targetAppElement = Self.applicationElement(for: targetPid)
        }

        // 3. Query NSWorkspace for the user's active frontmost application
        if targetAppElement == nil {
            let frontmost = NSWorkspace.shared.frontmostApplication
            let menuBar = NSWorkspace.shared.menuBarOwningApplication
            let candidateApp: NSRunningApplication?
            if let frontmost, frontmost.processIdentifier != myPid, frontmost.activationPolicy == .regular {
                candidateApp = frontmost
            } else if let menuBar, menuBar.processIdentifier != myPid, menuBar.activationPolicy == .regular {
                candidateApp = menuBar
            } else {
                candidateApp = NSWorkspace.shared.runningApplications.first(where: {
                    $0.isActive && $0.processIdentifier != myPid && $0.activationPolicy == .regular
                })
            }

            if let validApp = candidateApp {
                targetPid = validApp.processIdentifier
                targetAppElement = Self.applicationElement(for: targetPid)
            }
        }

        // 4. If target application was found, query its active window cascading:
        //    a) kAXFocusedWindowAttribute
        //    b) kAXMainWindowAttribute
        //    c) kAXWindowsAttribute (first valid window)
        if let appElement = targetAppElement {
            if let window = extractWindow(from: appElement, pid: targetPid) {
                return window
            }
        }

        // 5. Query the global WindowServer window list (CGWindowList) for the topmost
        // level 0 (normal) window on screen that does not belong to MacSnap
        if let windowList = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) {
            let count = CFArrayGetCount(windowList)
            var attemptedPids = Set<pid_t>()
            if targetPid != 0 {
                attemptedPids.insert(targetPid)
            }
            for index in 0..<count {
                guard let dict = Self.cfDictionary(at: index, in: windowList),
                      Self.cfInt(forKey: kCGWindowLayer, in: dict) == 0,
                      let pid = Self.cfPid(forKey: kCGWindowOwnerPID, in: dict),
                      pid != myPid, pid != 0,
                      let bounds = Self.cfRect(forKey: kCGWindowBounds, in: dict),
                      bounds.width > 120, bounds.height > 100 else { continue }

                guard attemptedPids.insert(pid).inserted else { continue }
                let app = Self.applicationElement(for: pid)
                if let win = extractWindow(from: app, pid: pid) {
                    return win
                }
            }
        }

        // 6. Final fallback: attempt to find the window directly under cursor position
        let mouseLocation = NSEvent.mouseLocation
        if let primaryScreen = ScreenService.shared.primaryScreen {
            let axPoint = ScreenGeometry.cocoaPointToAX(cocoaPoint: mouseLocation, primaryScreenHeight: primaryScreen.frame.height)
            if let windowUnderCursor = getWindowUnderPoint(axPoint), windowUnderCursor.pid != myPid {
                return windowUnderCursor
            }
        }

        return nil
    }

    /// Extracts a valid window from an application trying FocusedWindow -> MainWindow -> Windows[0].
    private func extractWindow(from appElement: AXUIElement, pid: pid_t) -> WindowElement? {
        // Attempt A: Focused Window
        var focusedWindowValue: CFTypeRef?
        if AXUIElementCopyAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, &focusedWindowValue) == .success,
           let window = Self.element(from: focusedWindowValue) {
            return WindowElement(element: window, pid: pid)
        }

        // Attempt B: Main Window (common during title bar dragging)
        var mainWindowValue: CFTypeRef?
        if AXUIElementCopyAttributeValue(appElement, kAXMainWindowAttribute as CFString, &mainWindowValue) == .success,
           let window = Self.element(from: mainWindowValue) {
            return WindowElement(element: window, pid: pid)
        }

        // Attempt C: Application window list
        var windowsValue: CFTypeRef?
        if AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &windowsValue) == .success,
           let firstWin = Self.firstElement(from: windowsValue) {
            return WindowElement(element: firstWin, pid: pid)
        }

        return nil
    }

    public func getWindowUnderPoint(_ point: CGPoint) -> WindowElement? {
        var elementUnderCursor: AXUIElement?

        let result = AXUIElementCopyElementAtPosition(
            systemWideElement,
            Float(point.x),
            Float(point.y),
            &elementUnderCursor
        )

        guard result == .success, let element = elementUnderCursor else {
            return nil
        }

        AXUIElementSetMessagingTimeout(element, Self.messagingTimeoutSeconds)

        // Query role and enclosing window in a single batched IPC before walking parents.
        var batchedValues: CFArray?
        let batchedResult = AXUIElementCopyMultipleAttributeValues(
            element,
            Self.underPointAttributes,
            AXCopyMultipleAttributeOptions(rawValue: 0),
            &batchedValues
        )

        if batchedResult == .success, let values = batchedValues, CFArrayGetCount(values) == 2 {
            let roleRef = Self.cfValue(at: 0, in: values)
            if let role = roleRef as? String, role == (kAXWindowRole as String) {
                var pid: pid_t = 0
                AXUIElementGetPid(element, &pid)
                return WindowElement(element: element, pid: pid)
            }
            if let windowElement = Self.element(from: Self.cfValue(at: 1, in: values)) {
                var pid: pid_t = 0
                AXUIElementGetPid(windowElement, &pid)
                return WindowElement(element: windowElement, pid: pid)
            }
        }

        // Fallback: traverse up the parent chain (capped at 32 levels) until reaching kAXWindowRole.
        var current: AXUIElement = element
        var visited: [AXUIElement] = []
        if batchedResult == .success {
            visited.append(current)
            var parentValue: CFTypeRef?
            if AXUIElementCopyAttributeValue(current, kAXParentAttribute as CFString, &parentValue) == .success,
               let parent = Self.element(from: parentValue) {
                current = parent
            } else {
                return nil
            }
        }

        for _ in 0..<32 {
            guard !visited.contains(where: { CFEqual($0, current) }) else { break }
            visited.append(current)
            AXUIElementSetMessagingTimeout(current, Self.messagingTimeoutSeconds)

            var roleValue: CFTypeRef?
            if AXUIElementCopyAttributeValue(current, kAXRoleAttribute as CFString, &roleValue) == .success,
               let role = roleValue as? String, role == (kAXWindowRole as String) {
                var pid: pid_t = 0
                AXUIElementGetPid(current, &pid)
                return WindowElement(element: current, pid: pid)
            }

            var parentValue: CFTypeRef?
            if AXUIElementCopyAttributeValue(current, kAXParentAttribute as CFString, &parentValue) == .success,
               let parent = Self.element(from: parentValue) {
                current = parent
            } else {
                break
            }
        }

        return nil
    }

    static func applicationElement(for pid: pid_t) -> AXUIElement {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, messagingTimeoutSeconds)
        return app
    }

    static func element(from value: CFTypeRef?) -> AXUIElement? {
        guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    static func firstElement(from value: CFTypeRef?) -> AXUIElement? {
        guard let value, CFGetTypeID(value) == CFArrayGetTypeID() else { return nil }
        let array = value as! CFArray
        let count = CFArrayGetCount(array)
        for index in 0..<count {
            if let element = element(from: cfValue(at: index, in: array)) {
                return element
            }
        }
        return nil
    }

    static func elements(from value: CFTypeRef?) -> [AXUIElement] {
        guard let value, CFGetTypeID(value) == CFArrayGetTypeID() else { return [] }
        let array = value as! CFArray
        let count = CFArrayGetCount(array)
        var result: [AXUIElement] = []
        result.reserveCapacity(count)
        for index in 0..<count {
            if let element = element(from: cfValue(at: index, in: array)) {
                result.append(element)
            }
        }
        return result
    }

    static func cfValue(at index: CFIndex, in array: CFArray) -> CFTypeRef? {
        guard let raw = CFArrayGetValueAtIndex(array, index) else { return nil }
        return Unmanaged<CFTypeRef>.fromOpaque(raw).takeUnretainedValue()
    }

    static func cfDictionary(at index: CFIndex, in array: CFArray) -> CFDictionary? {
        guard let value = cfValue(at: index, in: array),
              CFGetTypeID(value) == CFDictionaryGetTypeID() else { return nil }
        return unsafeDowncast(value, to: CFDictionary.self)
    }

    private static func cfNumber(forKey key: CFString, in dictionary: CFDictionary) -> CFNumber? {
        guard let raw = CFDictionaryGetValue(dictionary, Unmanaged.passUnretained(key).toOpaque()) else { return nil }
        let value = Unmanaged<CFTypeRef>.fromOpaque(raw).takeUnretainedValue()
        guard CFGetTypeID(value) == CFNumberGetTypeID() else { return nil }
        return unsafeDowncast(value, to: CFNumber.self)
    }

    static func cfInt(forKey key: CFString, in dictionary: CFDictionary) -> Int? {
        guard let numberRef = cfNumber(forKey: key, in: dictionary) else { return nil }
        var number = 0
        return CFNumberGetValue(numberRef, .intType, &number) ? number : nil
    }

    static func cfPid(forKey key: CFString, in dictionary: CFDictionary) -> pid_t? {
        guard let numberRef = cfNumber(forKey: key, in: dictionary) else { return nil }
        var pid: pid_t = 0
        return CFNumberGetValue(numberRef, .sInt32Type, &pid) ? pid : nil
    }

    static func cfWindowID(forKey key: CFString, in dictionary: CFDictionary) -> CGWindowID? {
        guard let numberRef = cfNumber(forKey: key, in: dictionary) else { return nil }
        var rawID: Int64 = 0
        guard CFNumberGetValue(numberRef, .sInt64Type, &rawID),
              rawID > 0, rawID <= Int64(UInt32.max) else { return nil }
        return CGWindowID(rawID)
    }

    static func cfRect(forKey key: CFString, in dictionary: CFDictionary) -> CGRect? {
        guard let raw = CFDictionaryGetValue(dictionary, Unmanaged.passUnretained(key).toOpaque()) else { return nil }
        let value = Unmanaged<CFTypeRef>.fromOpaque(raw).takeUnretainedValue()
        guard CFGetTypeID(value) == CFDictionaryGetTypeID() else { return nil }
        var rect = CGRect.zero
        return CGRectMakeWithDictionaryRepresentation(unsafeDowncast(value, to: CFDictionary.self), &rect) ? rect : nil
    }
}
