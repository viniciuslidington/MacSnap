import AppKit
import ApplicationServices
import Testing
@testable import MacSnap

@MainActor
struct AccessibilityServiceTests {
    @Test func nativeElementReadersRejectUnexpectedCFTypes() throws {
        let element = AXUIElementCreateSystemWide()
        let parsed = try #require(AccessibilityService.element(from: element))
        #expect(CFEqual(element, parsed))
        #expect(AccessibilityService.element(from: "wrong type" as CFString) == nil)
        #expect(AccessibilityService.element(from: nil) == nil)
        #expect(AccessibilityService.elements(from: element).isEmpty)

        var callbacks = kCFTypeArrayCallBacks
        let array = CFArrayCreateMutable(kCFAllocatorDefault, 0, &callbacks)!
        CFArrayAppendValue(array, Unmanaged.passUnretained(element).toOpaque())
        let invalid: CFBoolean = kCFBooleanTrue
        CFArrayAppendValue(array, Unmanaged.passUnretained(invalid).toOpaque())
        let windows = AccessibilityService.elements(from: array)
        #expect(windows.count == 1)
        #expect(CFEqual(windows[0], element))
        let first = try #require(AccessibilityService.firstElement(from: array))
        #expect(CFEqual(first, element))
        #expect(AccessibilityService.firstElement(from: element) == nil)
    }

    @Test func directCFWindowDictionaryReadersRejectMalformedValues() {
        let bounds = CGRect(x: 10, y: 20, width: 300, height: 400)
        let dict: NSDictionary = [
            kCGWindowLayer as String: 0,
            kCGWindowOwnerPID as String: Int32(4242),
            kCGWindowNumber as String: Int64(99),
            kCGWindowBounds as String: bounds.dictionaryRepresentation
        ]
        let cfDict = dict as CFDictionary
        #expect(AccessibilityService.cfInt(forKey: kCGWindowLayer, in: cfDict) == 0)
        #expect(AccessibilityService.cfPid(forKey: kCGWindowOwnerPID, in: cfDict) == 4242)
        #expect(AccessibilityService.cfWindowID(forKey: kCGWindowNumber, in: cfDict) == 99)
        #expect(AccessibilityService.cfRect(forKey: kCGWindowBounds, in: cfDict) == bounds)

        let invalidDict = ([
            kCGWindowLayer as String: "zero",
            kCGWindowNumber as String: 0,
            kCGWindowBounds as String: "not-a-rect"
        ] as NSDictionary) as CFDictionary
        #expect(AccessibilityService.cfInt(forKey: kCGWindowLayer, in: invalidDict) == nil)
        #expect(AccessibilityService.cfWindowID(forKey: kCGWindowNumber, in: invalidDict) == nil)
        #expect(AccessibilityService.cfRect(forKey: kCGWindowBounds, in: invalidDict) == nil)
    }

    @Test func screenServiceObserverIsRemovedOnDeinitAndInvalidatesOnNotification() {
        let center = RecordingNotificationCenter()
        var screenService: ScreenService? = ScreenService(notificationCenter: center)
        let weakScreenService = WeakReference(screenService)
        _ = screenService?.screens
        center.post(name: NSApplication.didChangeScreenParametersNotification, object: nil)
        #expect(screenService?.primaryScreenHeight ?? -1 >= 0)
        withExtendedLifetime(screenService) {
            #expect(center.removals == 0)
        }
        screenService = nil
        #expect(weakScreenService.value == nil)
        #expect(center.removals == 1)
    }

    @Test func activationObserverIsRemovedWhenTheModuleIsReleased() {
        let center = RecordingNotificationCenter()
        var service: AccessibilityService? = AccessibilityService(notificationCenter: center)
        let weakService = WeakReference(service)
        withExtendedLifetime(service) {
            #expect(center.removals == 0)
        }
        service = nil
        #expect(weakService.value == nil)
        #expect(center.removals == 1)
    }
}

private struct WeakReference<Object: AnyObject> {
    weak var value: Object?

    init(_ value: Object?) {
        self.value = value
    }
}

/// NotificationCenter can invoke removal from any releasing thread.
private final class RecordingNotificationCenter: NotificationCenter, @unchecked Sendable {
    private let lock = NSLock()
    private var removalCount = 0
    var removals: Int { lock.withLock { removalCount } }

    override func removeObserver(_ observer: Any) {
        lock.withLock { removalCount += 1 }
        super.removeObserver(observer)
    }
}
