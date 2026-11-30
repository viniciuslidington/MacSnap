import Foundation

@MainActor
protocol EventMonitoringStatusReporting: EventMonitoringProtocol {
    var isMonitoringActive: Bool { get }
}

/// Reconciles effective AX trust with native event capture, including permission changes
/// after an update. A visible System Settings entry is not proof of effective trust.
@MainActor
final class AccessibilityMonitoringController {
    private static let activePollInterval: TimeInterval = 60.0
    private static let activePollTolerance: TimeInterval = 10.0
    private static let retryPollInterval: TimeInterval = 2.0
    private static let retryPollTolerance: TimeInterval = 0.2
    private static let accessibilityChangedNotification = NSNotification.Name("com.apple.accessibility.api")

    private let accessibility: any AccessibilityServiceProtocol
    private let monitor: any EventMonitoringProtocol
    private let scheduler: any ActionScheduling
    private let distributedNotificationCenter: NotificationCenter
    private let onPermissionChanged: (Bool) -> Void
    private var pending: (any ScheduledAction)?
    private var scheduledInterval: TimeInterval?
    nonisolated(unsafe) private var distributedObserver: NSObjectProtocol?
    private var isRunning = false
    private var generation: UInt64 = 0
    private var lastPermission: Bool?

    init(
        accessibility: any AccessibilityServiceProtocol,
        monitor: any EventMonitoringProtocol,
        scheduler: (any ActionScheduling)? = nil,
        distributedNotificationCenter: NotificationCenter = DistributedNotificationCenter.default(),
        onPermissionChanged: @escaping (Bool) -> Void
    ) {
        self.accessibility = accessibility
        self.monitor = monitor
        self.scheduler = scheduler ?? MainActorScheduler.shared
        self.distributedNotificationCenter = distributedNotificationCenter
        self.onPermissionChanged = onPermissionChanged
    }

    deinit {
        if let distributedObserver {
            distributedNotificationCenter.removeObserver(distributedObserver)
        }
    }

    func start() {
        guard !isRunning else { return }
        isRunning = true
        installDistributedObserver()
        reconcile(promptIfNeeded: true)
        scheduleCheck()
    }

    /// Also called on application activation and distributed AX notifications to recover promptly.
    func refresh() {
        guard isRunning else { return }
        reconcile(promptIfNeeded: false)
        if pending != nil, scheduledInterval != desiredPollInterval {
            scheduleCheck()
        }
    }

    func stop() {
        isRunning = false
        generation &+= 1
        pending?.cancel()
        pending = nil
        scheduledInterval = nil
        removeDistributedObserver()
        lastPermission = nil
        monitor.stopMonitoring()
    }

    private var desiredPollInterval: TimeInterval {
        let isMonitoringActive = (monitor as? any EventMonitoringStatusReporting)?.isMonitoringActive ?? true
        return (lastPermission == true && isMonitoringActive) ? Self.activePollInterval : Self.retryPollInterval
    }

    private func installDistributedObserver() {
        guard distributedObserver == nil else { return }
        distributedObserver = distributedNotificationCenter.addObserver(
            forName: Self.accessibilityChangedNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refresh()
            }
        }
    }

    private func removeDistributedObserver() {
        guard let observer = distributedObserver else { return }
        distributedNotificationCenter.removeObserver(observer)
        distributedObserver = nil
    }

    private func reconcile(promptIfNeeded: Bool) {
        let granted = accessibility.isAccessibilityGranted(promptIfNeeded: promptIfNeeded)
        if granted {
            // startMonitoring is idempotent while registered. A failed native tap
            // remains unregistered and is retried even if AX trust never changed.
            monitor.startMonitoring()
        } else if lastPermission != false {
            monitor.stopMonitoring()
        }
        if lastPermission != granted {
            lastPermission = granted
            onPermissionChanged(granted)
        }
    }

    private func scheduleCheck() {
        pending?.cancel()
        let expected = generation
        let interval = desiredPollInterval
        let tolerance = interval >= Self.activePollInterval ? Self.activePollTolerance : Self.retryPollTolerance
        scheduledInterval = interval
        pending = scheduler.schedule(after: interval, tolerance: tolerance) { [weak self] in
            guard let self, self.isRunning, self.generation == expected else { return }
            self.pending = nil
            self.scheduledInterval = nil
            self.refresh()
            self.scheduleCheck()
        }
    }
}
