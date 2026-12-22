import Cocoa
import ServiceManagement

/// Controls the MacSnap status icon and Control Center-style menu in the macOS top menu bar (`NSStatusItem`).
@MainActor
public final class MenuBarController: NSObject, NSMenuDelegate {
    private(set) var statusItem: NSStatusItem?
    private let accessibilityService: AccessibilityServiceProtocol
    private let snapEngine: WindowSnappingProtocol
    private let pairingManager: PairedResizeManager
    private let eventMonitor: GlobalEventMonitor
    private let appUpdater: any AppUpdating
    weak var monitoring: AccessibilityMonitoringController?
    private var restartCaptureItem: NSMenuItem?
    private let onUninstall: (() -> Void)?
    private var checkForUpdatesItem: NSMenuItem?
    private var updateHistoryItem: NSMenuItem?
    private var automaticChecksItem: NSMenuItem?
    private var automaticInstallItem: NSMenuItem?

    private static let menuWidth: CGFloat = 310.0

    private weak var headerView: MenuHeaderView?
    private weak var quickSnapView: QuickSnapSectionView?
    private weak var controllersView: ControllersSectionView?
    private weak var footerView: MenuFooterSectionView?
    private weak var horizontalMenuItem: NSMenuItem?
    private weak var verticalMenuItem: NSMenuItem?

    init(
        accessibilityService: AccessibilityServiceProtocol = AccessibilityService.shared,
        snapEngine: WindowSnappingProtocol = SnapEngine.shared,
        pairingManager: PairedResizeManager = PairedResizeManager.shared,
        eventMonitor: GlobalEventMonitor = GlobalEventMonitor.shared,
        appUpdater: (any AppUpdating)? = nil,
        onUninstall: (() -> Void)? = nil
    ) {
        self.accessibilityService = accessibilityService
        self.snapEngine = snapEngine
        self.pairingManager = pairingManager
        self.eventMonitor = eventMonitor
        self.appUpdater = appUpdater ?? UnavailableAppUpdater()
        self.onUninstall = onUninstall
        super.init()
        setupStatusItem()
        self.appUpdater.onChange = { [weak self] in self?.refreshUpdateState() }
    }

    public func menuWillOpen(_ menu: NSMenu) {
        resetMenuHoverState()
        monitoring?.refresh()
        refreshMenuState()
    }

    public func menuDidClose(_ menu: NSMenu) {
        resetMenuHoverState()
    }

    private func resetMenuHoverState() {
        quickSnapView?.resetHoverState()
        controllersView?.resetHoverState()
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)

        if let button = statusItem?.button {
            button.image = makeMenuBarLogo()
            button.imagePosition = .imageOnly
            button.alphaValue = eventMonitor.isMasterEnabled ? 1.0 : 0.45
        }

        rebuildMenu()
    }

    /// Generates the official vector MacSnap logo in native macOS Retina proportions,
    /// representing two paired windows with title bars and a central magnetic gap.
    private func makeMenuBarLogo() -> NSImage {
        let size = NSSize(width: 18, height: 16)
        let image = NSImage(size: size, flipped: false) { _ in
            let strokeColor = NSColor.black
            strokeColor.setStroke()

            // 1. Left Window (with smooth rounded corners)
            let leftRect = NSRect(x: 1.0, y: 1.5, width: 7.0, height: 13.0)
            let leftPath = NSBezierPath(roundedRect: leftRect, xRadius: 2.0, yRadius: 2.0)
            leftPath.lineWidth = 1.3
            leftPath.stroke()

            // Left window title bar
            let leftHeader = NSBezierPath()
            leftHeader.move(to: NSPoint(x: 1.8, y: 11.2))
            leftHeader.line(to: NSPoint(x: 7.2, y: 11.2))
            leftHeader.lineWidth = 1.0
            leftHeader.stroke()

            // 2. Right Window
            let rightRect = NSRect(x: 10.0, y: 1.5, width: 7.0, height: 13.0)
            let rightPath = NSBezierPath(roundedRect: rightRect, xRadius: 2.0, yRadius: 2.0)
            rightPath.lineWidth = 1.3
            rightPath.stroke()

            // Right window title bar
            let rightHeader = NSBezierPath()
            rightHeader.move(to: NSPoint(x: 10.8, y: 11.2))
            rightHeader.line(to: NSPoint(x: 16.2, y: 11.2))
            rightHeader.lineWidth = 1.0
            rightHeader.stroke()

            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "MacSnap"
        return image
    }

    public func rebuildMenu() {
        let menu = NSMenu()
        menu.delegate = self
        menu.minimumWidth = Self.menuWidth
        menu.autoenablesItems = false

        let isMaster = eventMonitor.isMasterEnabled
        let isGranted = accessibilityService.isAccessibilityGranted(promptIfNeeded: false)
        let isLaunchAtLogin = isLoginItemEnabled()

        // 1. Control Center Header (App Badge, Title, Active/Paused Pill, Accessibility Status & Master NSSwitch)
        let headerItem = NSMenuItem()
        let header = MenuHeaderView(
            width: Self.menuWidth,
            isMasterEnabled: isMaster,
            isAccessibilityGranted: isGranted,
            isMonitoringActive: eventMonitor.isMonitoringActive,
            onMasterToggle: { [weak self] isEnabled in
                self?.setMasterEnabled(isEnabled)
            },
            onOpenAccessibility: { [weak self] in
                self?.statusItem?.menu?.cancelTracking()
                guard let self else { return }
                if self.accessibilityService.isAccessibilityGranted(promptIfNeeded: false)
                    && !self.eventMonitor.isMonitoringActive && self.eventMonitor.isMasterEnabled {
                    self.monitoring?.refresh()
                    self.refreshMonitoringState()
                } else {
                    self.openAccessibilityPreferences()
                }
            }
        )
        headerItem.view = header
        self.headerView = header
        menu.addItem(headerItem)

        menu.addItem(NSMenuItem.separator())

        // 2. Quick Snap Visual Grid (Left, Right, Max, Center - clean without shortcut labels)
        let quickSnapItem = NSMenuItem()
        let quickSnap = QuickSnapSectionView(
            width: Self.menuWidth,
            onSelectZone: { [weak self] zone in
                self?.statusItem?.menu?.cancelTracking()
                self?.snapEngine.snapFocusedWindow(to: zone)
            }
        )
        quickSnap.setEnabledState(isMaster)
        quickSnapItem.view = quickSnap
        self.quickSnapView = quickSnap
        menu.addItem(quickSnapItem)

        // 3. Submenu for Horizontal Layouts
        let horizontalMenu = buildHorizontalSubmenu()
        let horizontalParentItem = NSMenuItem(title: "Horizontal Layouts", action: nil, keyEquivalent: "")
        horizontalParentItem.image = makeLayoutIcon(isHorizontal: true)
        horizontalParentItem.submenu = horizontalMenu
        horizontalParentItem.isEnabled = isMaster
        self.horizontalMenuItem = horizontalParentItem
        menu.addItem(horizontalParentItem)

        // 4. Submenu for Vertical Layouts
        let verticalMenu = buildVerticalSubmenu()
        let verticalParentItem = NSMenuItem(title: "Vertical Layouts", action: nil, keyEquivalent: "")
        verticalParentItem.image = makeLayoutIcon(isHorizontal: false)
        verticalParentItem.submenu = verticalMenu
        verticalParentItem.isEnabled = isMaster
        self.verticalMenuItem = verticalParentItem
        menu.addItem(verticalParentItem)

        menu.addItem(NSMenuItem.separator())

        // 5. Controllers Card (Top Snap Bar, Edge & Corner Snap, Paired Window Divider + Reconnect Pair & Clear)
        let controllersItem = NSMenuItem()
        let controllers = ControllersSectionView(
            width: Self.menuWidth,
            isMasterEnabled: isMaster,
            isTopBarEnabled: eventMonitor.isTopSnapBarEnabled,
            isEdgeSnapEnabled: eventMonitor.isEdgeSnapEnabled,
            isDividerEnabled: pairingManager.isDividerEnabled,
            isOptionSnapEnabled: eventMonitor.isOptionSnapEnabled,
            onToggleTopBar: { [weak self] isEnabled in
                self?.eventMonitor.isTopSnapBarEnabled = isEnabled
            },
            onToggleEdgeSnap: { [weak self] isEnabled in
                self?.eventMonitor.isEdgeSnapEnabled = isEnabled
            },
            onToggleDivider: { [weak self] isEnabled in
                self?.pairingManager.isDividerEnabled = isEnabled
            },
            onToggleOption: { [weak self] isEnabled in
                self?.eventMonitor.isOptionSnapEnabled = isEnabled
            },
            onReconnectPair: { [weak self] in
                self?.statusItem?.menu?.cancelTracking()
                self?.pairingManager.autoDetectAdjacentWindows()
            },
            onClearPair: { [weak self] in
                self?.statusItem?.menu?.cancelTracking()
                self?.pairingManager.clearPairing()
            }
        )
        controllersItem.view = controllers
        self.controllersView = controllers
        menu.addItem(controllersItem)
        let restart = NSMenuItem(title: "Restart Drag Monitoring", action: #selector(restartCapture), keyEquivalent: "")
        restart.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: nil)
        restart.target = self
        restart.isEnabled = isMaster && isGranted
        restartCaptureItem = restart
        menu.addItem(restart)

        menu.addItem(NSMenuItem.separator())

        addUpdateMenu(to: menu)
        let uninstall = NSMenuItem(title: "Uninstall MacSnap…", action: #selector(uninstallMacSnap), keyEquivalent: "")
        uninstall.image = NSImage(systemSymbolName: "trash", accessibilityDescription: nil)
        uninstall.target = self
        uninstall.isEnabled = onUninstall != nil
        menu.addItem(uninstall)
        menu.addItem(NSMenuItem.separator())

        // 6. System & Footer (Launch at Login NSSwitch + Version + Quit)
        let footerItem = NSMenuItem()
        let info = Bundle.main.infoDictionary
        let versionText: String
        if let version = info?["CFBundleShortVersionString"] as? String,
           let build = info?["CFBundleVersion"] as? String {
            versionText = "MacSnap v\(version) (\(build))"
        } else {
            versionText = "MacSnap Development"
        }
        let footer = MenuFooterSectionView(
            width: Self.menuWidth,
            isLaunchAtLogin: isLaunchAtLogin,
            versionText: versionText,
            onToggleLaunchAtLogin: { [weak self] _ in
                self?.toggleLaunchAtLogin()
            },
            onQuit: { [weak self] in
                self?.statusItem?.menu?.cancelTracking()
                self?.quitApp()
            }
        )
        footerItem.view = footer
        self.footerView = footer
        menu.addItem(footerItem)

        statusItem?.menu = menu
        refreshUpdateState()
        statusItem?.button?.alphaValue = isMaster ? 1.0 : 0.45
    }

    @objc private func restartCapture() {
        guard eventMonitor.isMasterEnabled, let monitoring else { return }
        statusItem?.menu?.cancelTracking()
        monitoring.restartCapture()
        refreshMonitoringState()
    }

    func refreshMonitoringState() {
        let granted = accessibilityService.isAccessibilityGranted(promptIfNeeded: false)
        restartCaptureItem?.isEnabled = eventMonitor.isMasterEnabled && granted && monitoring != nil
        headerView?.updateState(
            isMasterEnabled: eventMonitor.isMasterEnabled,
            isAccessibilityGranted: granted,
            isMonitoringActive: eventMonitor.isMonitoringActive
        )
        refreshStatusButton()
    }

    private func refreshStatusButton() {
        guard let button = statusItem?.button else { return }
        let version = appUpdater.presentation.pendingVersion
        let needsAttention = eventMonitor.isMasterEnabled && !eventMonitor.isMonitoringActive
        var messages = ["MacSnap"]
        if needsAttention { messages.append("Drag monitoring unavailable") }
        if let version { messages.append("Update to " + version) }
        button.title = needsAttention ? " !" : (version == nil ? "" : " ↓")
        button.imagePosition = button.title.isEmpty ? .imageOnly : .imageLeading
        button.toolTip = messages.joined(separator: " · ")
        button.setAccessibilityLabel(button.toolTip)
    }

    private func refreshMenuState() {
        refreshUpdateState()
        refreshMonitoringState()
        let isMaster = eventMonitor.isMasterEnabled
        quickSnapView?.setEnabledState(isMaster)
        controllersView?.updateState(
            isMasterEnabled: isMaster,
            isTopBarEnabled: eventMonitor.isTopSnapBarEnabled,
            isEdgeSnapEnabled: eventMonitor.isEdgeSnapEnabled,
            isDividerEnabled: pairingManager.isDividerEnabled,
            isOptionSnapEnabled: eventMonitor.isOptionSnapEnabled
        )
        horizontalMenuItem?.isEnabled = isMaster
        verticalMenuItem?.isEnabled = isMaster
        footerView?.updateLaunchAtLogin(isLoginItemEnabled())
        statusItem?.button?.alphaValue = isMaster ? 1.0 : 0.45
    }

    private func addUpdateMenu(to menu: NSMenu) {
        let check = NSMenuItem(title: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: "")
        check.image = NSImage(systemSymbolName: "arrow.down.circle", accessibilityDescription: nil)
        check.target = self
        menu.addItem(check)
        checkForUpdatesItem = check
        let preferences = NSMenu(title: "Updates")
        preferences.autoenablesItems = false
        let history = NSMenuItem()
        history.isEnabled = false
        preferences.addItem(history)
        updateHistoryItem = history
        preferences.addItem(.separator())
        let checks = NSMenuItem(title: "Automatically Check for Updates", action: #selector(toggleAutomaticChecks), keyEquivalent: "")
        checks.target = self
        preferences.addItem(checks)
        automaticChecksItem = checks
        let install = NSMenuItem(title: "Automatically Download and Install", action: #selector(toggleAutomaticInstall), keyEquivalent: "")
        install.target = self
        preferences.addItem(install)
        automaticInstallItem = install
        let parent = NSMenuItem(title: "Updates", action: nil, keyEquivalent: "")
        parent.image = NSImage(systemSymbolName: "slider.horizontal.3", accessibilityDescription: nil)
        parent.submenu = preferences
        menu.addItem(parent)

        if !appUpdater.presentation.isAvailable {
            let releases = NSMenuItem(title: "View Releases…", action: #selector(viewReleases), keyEquivalent: "")
            releases.target = self
            releases.image = NSImage(systemSymbolName: "arrow.up.right.square", accessibilityDescription: nil)
            menu.addItem(releases)
        }
    }

    @objc private func viewReleases() {
        guard let url = URL(string: "https://github.com/viniciuslidington/MacSnap/releases") else { return }
        NSWorkspace.shared.open(url)
    }

    private var canInstallAutomatically: Bool {
        let state = appUpdater.presentation
        return state.isAvailable && state.allowsAutomaticInstall && appUpdater.automaticallyChecksForUpdates
    }

    private func refreshUpdateState() {
        let state = appUpdater.presentation
        checkForUpdatesItem?.title = state.pendingVersion.map { "Update to \($0)…" } ?? "Check for Updates…"
        checkForUpdatesItem?.isEnabled = state.canCheck
        checkForUpdatesItem?.toolTip = state.isAvailable ? nil : "Updates are unavailable for this build."
        if !state.isAvailable {
            updateHistoryItem?.title = "In-app updates unavailable in this build"
        } else if let date = state.lastCheck {
            updateHistoryItem?.title = "Last checked: \(date.formatted(date: .abbreviated, time: .shortened))"
        } else {
            updateHistoryItem?.title = "No checks yet"
        }
        refreshStatusButton()
        automaticChecksItem?.isEnabled = state.isAvailable
        automaticChecksItem?.state = appUpdater.automaticallyChecksForUpdates ? .on : .off
        automaticInstallItem?.isEnabled = canInstallAutomatically
        automaticInstallItem?.state = canInstallAutomatically && appUpdater.automaticallyInstallsUpdates ? .on : .off
        automaticInstallItem?.toolTip = appUpdater.automaticallyChecksForUpdates ? nil : "Enable automatic checks first."
    }

    @objc private func checkForUpdates() {
        guard appUpdater.presentation.canCheck else { return }
        statusItem?.menu?.cancelTracking()
        appUpdater.checkForUpdates()
    }

    @objc private func uninstallMacSnap() {
        guard let onUninstall else { return }
        statusItem?.menu?.cancelTracking()
        onUninstall()
    }

    @objc private func toggleAutomaticChecks() {
        guard appUpdater.presentation.isAvailable else { return }
        appUpdater.automaticallyChecksForUpdates.toggle()
    }

    @objc private func toggleAutomaticInstall() {
        guard canInstallAutomatically else { return }
        appUpdater.automaticallyInstallsUpdates.toggle()
    }

    private func setMasterEnabled(_ isEnabled: Bool) {
        eventMonitor.isMasterEnabled = isEnabled
        refreshMenuState()
    }

    private func buildHorizontalSubmenu() -> NSMenu {
        let horizontalMenu = NSMenu()
        let leftThirdItem = NSMenuItem(title: "Left Column (1/3)", action: #selector(snapLeftThird), keyEquivalent: "")
        leftThirdItem.target = self
        horizontalMenu.addItem(leftThirdItem)

        let centerThirdItem = NSMenuItem(title: "Center Column (1/3)", action: #selector(snapCenter), keyEquivalent: "")
        centerThirdItem.target = self
        horizontalMenu.addItem(centerThirdItem)

        let rightThirdItem = NSMenuItem(title: "Right Column (1/3)", action: #selector(snapRightThird), keyEquivalent: "")
        rightThirdItem.target = self
        horizontalMenu.addItem(rightThirdItem)

        horizontalMenu.addItem(NSMenuItem.separator())

        let leftTwoThirdsItem = NSMenuItem(title: "Left 2/3 + Right 1/3", action: #selector(snapLeftTwoThirds), keyEquivalent: "")
        leftTwoThirdsItem.target = self
        horizontalMenu.addItem(leftTwoThirdsItem)

        let leftOneThirdItem = NSMenuItem(title: "Left 1/3 + Right 2/3", action: #selector(snapLeftOneThird), keyEquivalent: "")
        leftOneThirdItem.target = self
        horizontalMenu.addItem(leftOneThirdItem)

        return horizontalMenu
    }

    private func buildVerticalSubmenu() -> NSMenu {
        let verticalMenu = NSMenu()
        let topHalfItem = NSMenuItem(title: "Top Half", action: #selector(snapTopHalf), keyEquivalent: "")
        topHalfItem.target = self
        verticalMenu.addItem(topHalfItem)

        let bottomHalfItem = NSMenuItem(title: "Bottom Half", action: #selector(snapBottomHalf), keyEquivalent: "")
        bottomHalfItem.target = self
        verticalMenu.addItem(bottomHalfItem)

        verticalMenu.addItem(NSMenuItem.separator())

        let topThirdItem = NSMenuItem(title: "Top Third (1/3)", action: #selector(snapTopThird), keyEquivalent: "")
        topThirdItem.target = self
        verticalMenu.addItem(topThirdItem)

        let middleThirdItem = NSMenuItem(title: "Middle Third (1/3)", action: #selector(snapMiddleThird), keyEquivalent: "")
        middleThirdItem.target = self
        verticalMenu.addItem(middleThirdItem)

        let bottomThirdItem = NSMenuItem(title: "Bottom Third (1/3)", action: #selector(snapBottomThird), keyEquivalent: "")
        bottomThirdItem.target = self
        verticalMenu.addItem(bottomThirdItem)

        verticalMenu.addItem(NSMenuItem.separator())

        let topTwoThirdsItem = NSMenuItem(title: "Top Two-Thirds (2/3)", action: #selector(snapTopTwoThirds), keyEquivalent: "")
        topTwoThirdsItem.target = self
        verticalMenu.addItem(topTwoThirdsItem)

        let bottomTwoThirdsItem = NSMenuItem(title: "Bottom Two-Thirds (2/3)", action: #selector(snapBottomTwoThirds), keyEquivalent: "")
        bottomTwoThirdsItem.target = self
        verticalMenu.addItem(bottomTwoThirdsItem)

        return verticalMenu
    }

    private func makeLayoutIcon(isHorizontal: Bool) -> NSImage {
        let size = NSSize(width: 16, height: 16)
        let image = NSImage(size: size, flipped: false) { _ in
            NSColor.black.setStroke()
            if isHorizontal {
                let outer = NSBezierPath(roundedRect: NSRect(x: 1.5, y: 2.5, width: 13.0, height: 11.0), xRadius: 2.0, yRadius: 2.0)
                outer.lineWidth = 1.25
                outer.stroke()

                let line1 = NSBezierPath()
                line1.move(to: NSPoint(x: 5.8, y: 2.5))
                line1.line(to: NSPoint(x: 5.8, y: 13.5))
                line1.lineWidth = 1.1
                line1.stroke()

                let line2 = NSBezierPath()
                line2.move(to: NSPoint(x: 10.2, y: 2.5))
                line2.line(to: NSPoint(x: 10.2, y: 13.5))
                line2.lineWidth = 1.1
                line2.stroke()
            } else {
                let outer = NSBezierPath(roundedRect: NSRect(x: 2.5, y: 1.5, width: 11.0, height: 13.0), xRadius: 2.0, yRadius: 2.0)
                outer.lineWidth = 1.25
                outer.stroke()

                let line1 = NSBezierPath()
                line1.move(to: NSPoint(x: 2.5, y: 5.8))
                line1.line(to: NSPoint(x: 13.5, y: 5.8))
                line1.lineWidth = 1.1
                line1.stroke()

                let line2 = NSBezierPath()
                line2.move(to: NSPoint(x: 2.5, y: 10.2))
                line2.line(to: NSPoint(x: 13.5, y: 10.2))
                line2.lineWidth = 1.1
                line2.stroke()
            }
            return true
        }
        image.isTemplate = true
        return image
    }

    func offerAccessRecoveryIfNeeded() {
        guard eventMonitor.isMasterEnabled,
              !accessibilityService.isAccessibilityGranted(promptIfNeeded: false) else { return }
        openAccessibilityPreferences()
    }

    private func openAccessibilityPreferences() {
        if !accessibilityService.isAccessibilityGranted(promptIfNeeded: false) {
            let alert = NSAlert()
            alert.messageText = "Restore window dragging in MacSnap"
            alert.informativeText = """
            macOS hasn’t granted this copy of MacSnap Accessibility access. After an update, an older copy may still appear enabled.

            1. In Accessibility, remove the old MacSnap entry if present.
            2. Drag the MacSnap app selected in Finder into the list and enable it.

            MacSnap will retry automatically. If access is already enabled but the status still says Needs Access, restart MacSnap to reload the macOS authorization.
            """
            alert.addButton(withTitle: "Open Settings and Finder")
            alert.addButton(withTitle: "Restart MacSnap")
                .isEnabled = appUpdater.presentation.isUninstallSafe
            alert.addButton(withTitle: "Later")
            switch alert.runModal() {
            case .alertFirstButtonReturn:
                NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
            case .alertSecondButtonReturn:
                restartMacSnap()
                return
            default:
                return
            }
        }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    private func restartMacSnap() {
        // Sparkle may already own application replacement. Let that session finish.
        guard appUpdater.presentation.isUninstallSafe else { return }
        do {
            try AppRelauncher.schedule(bundleURL: Bundle.main.bundleURL, processID: ProcessInfo.processInfo.processIdentifier)
            NSApp.terminate(nil)
        } catch {
            let alert = NSAlert()
            alert.messageText = "Could not restart MacSnap"
            alert.informativeText = "Quit MacSnap and open the same app from Finder."
            alert.runModal()
        }
    }

    @objc private func snapLeft() {
        snapEngine.snapFocusedWindow(to: .leftHalf)
    }

    @objc private func snapRight() {
        snapEngine.snapFocusedWindow(to: .rightHalf)
    }

    @objc private func snapMaximize() {
        snapEngine.snapFocusedWindow(to: .maximize)
    }

    @objc private func snapCenter() {
        snapEngine.snapFocusedWindow(to: .centerThird)
    }

    @objc private func snapTopHalf() {
        snapEngine.snapFocusedWindow(to: .topHalf)
    }

    @objc private func snapBottomHalf() {
        snapEngine.snapFocusedWindow(to: .bottomHalf)
    }

    @objc private func snapTopThird() {
        snapEngine.snapFocusedWindow(to: .topThird)
    }

    @objc private func snapMiddleThird() {
        snapEngine.snapFocusedWindow(to: .middleThird)
    }

    @objc private func snapBottomThird() {
        snapEngine.snapFocusedWindow(to: .bottomThird)
    }

    @objc private func snapTopTwoThirds() {
        snapEngine.snapFocusedWindow(to: .topTwoThirds)
    }

    @objc private func snapBottomTwoThirds() {
        snapEngine.snapFocusedWindow(to: .bottomTwoThirds)
    }

    @objc private func snapLeftThird() {
        snapEngine.snapFocusedWindow(to: .leftThird)
    }

    @objc private func snapRightThird() {
        snapEngine.snapFocusedWindow(to: .rightThird)
    }

    @objc private func snapLeftTwoThirds() {
        snapEngine.snapFocusedWindow(to: .leftTwoThirds)
    }

    @objc private func snapLeftOneThird() {
        snapEngine.snapFocusedWindow(to: .leftOneThird)
    }

    private func isLoginItemEnabled() -> Bool {
        return SMAppService.mainApp.status == .enabled
    }

    @objc private func toggleLaunchAtLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
                print("[MacSnap] Unregistered from login items.")
            } else {
                try SMAppService.mainApp.register()
                print("[MacSnap] Successfully registered to launch at login.")
            }
        } catch {
            print("[MacSnap] Error toggling launch at login via SMAppService: \(error)")
        }
        footerView?.updateLaunchAtLogin(isLoginItemEnabled())
    }

    @objc private func quitApp() {
        NSApplication.shared.terminate(nil)
    }
}

// MARK: - Status and permissions

@MainActor
private final class MenuHeaderView: NSView {
    private let statusLabel = NSTextField(labelWithString: "")
    private let accessibilityButton = NSButton()
    private let masterSwitch = NSSwitch()
    private let onMasterToggle: (Bool) -> Void
    private let onOpenAccessibility: () -> Void

    init(
        width: CGFloat,
        isMasterEnabled: Bool,
        isAccessibilityGranted: Bool,
        isMonitoringActive: Bool,
        onMasterToggle: @escaping (Bool) -> Void,
        onOpenAccessibility: @escaping () -> Void
    ) {
        self.onMasterToggle = onMasterToggle
        self.onOpenAccessibility = onOpenAccessibility
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: 52))
        setupUI()
        updateState(isMasterEnabled: isMasterEnabled, isAccessibilityGranted: isAccessibilityGranted,
                    isMonitoringActive: isMonitoringActive)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        let badgeView = AppBadgeIconView(frame: NSRect(x: 14, y: 10, width: 32, height: 32))
        addSubview(badgeView)

        let titleLabel = NSTextField(labelWithString: "MacSnap")
        titleLabel.font = NSFont.systemFont(ofSize: 13.5, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.frame = NSRect(x: 54, y: 25, width: 65, height: 18)
        addSubview(titleLabel)

        statusLabel.font = .systemFont(ofSize: 12, weight: .medium)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.frame = NSRect(x: 121, y: 25, width: 120, height: 17)
        addSubview(statusLabel)

        accessibilityButton.isBordered = false
        accessibilityButton.imagePosition = .imageLeading
        accessibilityButton.symbolConfiguration = .init(pointSize: 11, weight: .medium)
        accessibilityButton.toolTip = "Open Accessibility Settings"
        accessibilityButton.font = NSFont.systemFont(ofSize: 11.5, weight: .regular)
        accessibilityButton.contentTintColor = .secondaryLabelColor
        accessibilityButton.alignment = .left
        accessibilityButton.target = self
        accessibilityButton.action = #selector(accessibilityClicked)
        accessibilityButton.frame = NSRect(x: 54, y: 5, width: bounds.width - 116, height: 19)
        addSubview(accessibilityButton)

        masterSwitch.setAccessibilityLabel("Enable MacSnap")
        masterSwitch.controlSize = .small
        masterSwitch.target = self
        masterSwitch.action = #selector(masterSwitchChanged)
        masterSwitch.frame = NSRect(x: bounds.width - 58, y: 15, width: 38, height: 22)
        addSubview(masterSwitch)
    }

    func updateState(isMasterEnabled: Bool, isAccessibilityGranted: Bool, isMonitoringActive: Bool) {
        masterSwitch.state = isMasterEnabled ? .on : .off
        let retry = isMasterEnabled && isAccessibilityGranted && !isMonitoringActive
        if !isMasterEnabled {
            statusLabel.stringValue = "Paused"
        } else if !isAccessibilityGranted {
            statusLabel.stringValue = "Needs Access"
        } else {
            statusLabel.stringValue = retry ? "Reconnecting" : "Active"
        }
        let symbol: String
        if retry {
            accessibilityButton.title = "Retry Drag Monitoring"
            symbol = "arrow.clockwise"
        } else if isAccessibilityGranted {
            accessibilityButton.title = "Accessibility Granted"
            symbol = "checkmark.circle"
        } else {
            accessibilityButton.title = "Open Accessibility Settings"
            symbol = "exclamationmark.triangle"
        }
        accessibilityButton.toolTip = retry ? "Retry Drag Monitoring" : "Open Accessibility Settings"
        accessibilityButton.contentTintColor = isAccessibilityGranted && !retry ? .secondaryLabelColor : .labelColor
        accessibilityButton.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
    }

    @objc private func masterSwitchChanged() {
        onMasterToggle(masterSwitch.state == .on)
    }

    @objc private func accessibilityClicked() {
        onOpenAccessibility()
    }
}

private final class AppBadgeIconView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds, xRadius: 8.0, yRadius: 8.0)
        let gradient = NSGradient(
            starting: NSColor.labelColor.withAlphaComponent(0.12),
            ending: NSColor.labelColor.withAlphaComponent(0.05)
        )
        gradient?.draw(in: path, angle: -45)

        NSColor.labelColor.setStroke()
        let leftWindow = NSBezierPath(roundedRect: NSRect(x: 7.0, y: 8.5, width: 7.5, height: 15.0), xRadius: 1.8, yRadius: 1.8)
        leftWindow.lineWidth = 1.4
        leftWindow.stroke()

        let rightWindow = NSBezierPath(roundedRect: NSRect(x: 17.5, y: 8.5, width: 7.5, height: 15.0), xRadius: 1.8, yRadius: 1.8)
        rightWindow.lineWidth = 1.4
        rightWindow.stroke()
    }
}

// MARK: - Quick Snap

@MainActor
private final class QuickSnapSectionView: NSView {
    private var tiles: [MenuActionButton] = []

    init(width: CGFloat, onSelectZone: @escaping (SnapZone) -> Void) {
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: 80))

        let sectionLabel = NSTextField(labelWithString: "Quick Snap")
        sectionLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
        sectionLabel.textColor = .secondaryLabelColor
        sectionLabel.frame = NSRect(x: 14, y: 58, width: 120, height: 16)
        addSubview(sectionLabel)

        let items: [(String, SnapZone)] = [
            ("Left", .leftHalf),
            ("Right", .rightHalf),
            ("Max", .maximize),
            ("Center", .centerThird)
        ]

        let sidePadding: CGFloat = 12.0
        let spacing: CGFloat = 6.0
        let totalSpacing = spacing * CGFloat(items.count - 1)
        let tileWidth = floor((width - (sidePadding * 2) - totalSpacing) / CGFloat(items.count))
        let tileHeight: CGFloat = 48.0

        for (index, item) in items.enumerated() {
            let x = sidePadding + CGFloat(index) * (tileWidth + spacing)
            let tile = MenuActionButton(
                frame: NSRect(x: x, y: 6, width: tileWidth, height: tileHeight),
                title: item.0,
                image: Self.thumbnail(for: item.1),
                imagePosition: .imageAbove,
                onClick: { onSelectZone(item.1) }
            )
            addSubview(tile)
            tiles.append(tile)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // Keep all four diagrams at the same scale, including the center third.
    private static func thumbnail(for zone: SnapZone) -> NSImage {
        let image = NSImage(size: NSSize(width: 26, height: 20), flipped: false) { bounds in
            let screen = bounds.insetBy(dx: 1, dy: 2)
            let outline = NSBezierPath(roundedRect: screen, xRadius: 3, yRadius: 3)
            outline.lineWidth = 1.4
            NSColor.black.withAlphaComponent(0.65).setStroke()
            outline.stroke()

            var pane = screen.insetBy(dx: 2, dy: 2)
            switch zone {
            case .leftHalf:
                pane.size.width /= 2
            case .rightHalf:
                pane.origin.x = pane.midX
                pane.size.width /= 2
            case .centerThird:
                pane = pane.insetBy(dx: pane.width / 3, dy: 0)
            default:
                break
            }
            NSColor.black.setFill()
            NSBezierPath(roundedRect: pane, xRadius: 1.5, yRadius: 1.5).fill()
            return true
        }
        image.isTemplate = true
        return image
    }

    func setEnabledState(_ enabled: Bool) {
        tiles.forEach { $0.isEnabled = enabled }
    }

    func resetHoverState() {
        tiles.forEach { $0.resetHoverState() }
    }
}

// MARK: - 3. Controllers Section View (4 NSSwitch Rows + Reconnect Pair & Clear Buttons)

@MainActor
private final class ControllersSectionView: NSView {
    private let topBarSwitch = NSSwitch()
    private let edgeSnapSwitch = NSSwitch()
    private let dividerSwitch = NSSwitch()
    private let optionSwitch = NSSwitch()
    private var reconnectButton: MenuActionButton?
    private var clearButton: MenuActionButton?

    private let onToggleTopBar: (Bool) -> Void
    private let onToggleEdgeSnap: (Bool) -> Void
    private let onToggleDivider: (Bool) -> Void
    private let onToggleOption: (Bool) -> Void

    init(
        width: CGFloat,
        isMasterEnabled: Bool,
        isTopBarEnabled: Bool,
        isEdgeSnapEnabled: Bool,
        isDividerEnabled: Bool,
        isOptionSnapEnabled: Bool,
        onToggleTopBar: @escaping (Bool) -> Void,
        onToggleEdgeSnap: @escaping (Bool) -> Void,
        onToggleDivider: @escaping (Bool) -> Void,
        onToggleOption: @escaping (Bool) -> Void,
        onReconnectPair: @escaping () -> Void,
        onClearPair: @escaping () -> Void
    ) {
        self.onToggleTopBar = onToggleTopBar
        self.onToggleEdgeSnap = onToggleEdgeSnap
        self.onToggleDivider = onToggleDivider
        self.onToggleOption = onToggleOption
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: 205))

        let sectionLabel = NSTextField(labelWithString: "Snap Controls")
        sectionLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
        sectionLabel.textColor = .secondaryLabelColor
        sectionLabel.frame = NSRect(x: 14, y: 183, width: 120, height: 16)
        addSubview(sectionLabel)

        let cardRect = NSRect(x: 12, y: 40, width: width - 24, height: 137)
        let cardView = NSView(frame: cardRect)
        addSubview(cardView)

        // Row 1: Top Snap Bar
        let row1 = makeControllerRow(
            width: cardRect.width,
            y: 101,
            title: "Top Snap Bar",
            symbol: "rectangle.topthird.inset.filled",
            toggle: topBarSwitch,
            action: #selector(topBarSwitchChanged)
        )
        cardView.addSubview(row1)

        // Row 2: Edge & Corner Snap
        let row2 = makeControllerRow(
            width: cardRect.width,
            y: 68,
            title: "Edge & Corner Snap",
            symbol: "viewfinder",
            toggle: edgeSnapSwitch,
            action: #selector(edgeSnapSwitchChanged)
        )
        cardView.addSubview(row2)

        // Row 3: Paired Window Divider
        let row3 = makeControllerRow(
            width: cardRect.width,
            y: 35,
            title: "Paired Window Divider",
            symbol: "arrow.left.and.right",
            toggle: dividerSwitch,
            action: #selector(dividerSwitchChanged)
        )
        cardView.addSubview(row3)

        let optionRow = makeControllerRow(
            width: cardRect.width, y: 2,
            title: "Hold ⌥ to Snap Earlier", symbol: "option",
            toggle: optionSwitch, action: #selector(optionSwitchChanged)
        )
        optionSwitch.toolTip = "Hold Option while dragging to preview edge and corner snaps sooner. Normal dragging still works without Option."
        cardView.addSubview(optionRow)

        // Bottom Action Buttons: Reconnect Pair & Clear
        let clearW: CGFloat = 98.0
        let spacing: CGFloat = 6.0
        let reconnectW = (width - 24.0) - clearW - spacing

        let reconnectBtn = MenuActionButton(
            frame: NSRect(x: 12, y: 6, width: reconnectW, height: 28),
            title: "Reconnect Pair",
            image: NSImage(systemSymbolName: "link", accessibilityDescription: nil),
            onClick: onReconnectPair
        )
        addSubview(reconnectBtn)
        self.reconnectButton = reconnectBtn

        let clearBtn = MenuActionButton(
            frame: NSRect(x: 12 + reconnectW + spacing, y: 6, width: clearW, height: 28),
            title: "Clear",
            image: NSImage(systemSymbolName: "xmark.circle", accessibilityDescription: nil),
            onClick: onClearPair
        )
        clearBtn.toolTip = "Clear Window Pair"
        addSubview(clearBtn)
        self.clearButton = clearBtn

        updateState(
            isMasterEnabled: isMasterEnabled,
            isTopBarEnabled: isTopBarEnabled,
            isEdgeSnapEnabled: isEdgeSnapEnabled,
            isDividerEnabled: isDividerEnabled,
            isOptionSnapEnabled: isOptionSnapEnabled
        )
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func makeControllerRow(
        width: CGFloat,
        y: CGFloat,
        title: String,
        symbol: String,
        toggle: NSSwitch,
        action: Selector
    ) -> NSView {
        let row = NSView(frame: NSRect(x: 0, y: y, width: width, height: 32))

        let iconView = NSImageView(frame: NSRect(x: 2, y: 4, width: 24, height: 24))
        iconView.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        iconView.symbolConfiguration = .init(pointSize: 14, weight: .medium)
        iconView.contentTintColor = .secondaryLabelColor
        row.addSubview(iconView)

        let label = NSTextField(labelWithString: title)
        label.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
        label.textColor = .labelColor
        label.frame = NSRect(x: 32, y: 7, width: width - 84, height: 18)
        row.addSubview(label)

        toggle.setAccessibilityLabel(title)
        toggle.controlSize = .small
        toggle.target = self
        toggle.action = action
        toggle.frame = NSRect(x: width - 46, y: 5, width: 38, height: 22)
        row.addSubview(toggle)

        return row
    }

    func updateState(
        isMasterEnabled: Bool,
        isTopBarEnabled: Bool,
        isEdgeSnapEnabled: Bool,
        isDividerEnabled: Bool,
        isOptionSnapEnabled: Bool
    ) {
        alphaValue = isMasterEnabled ? 1.0 : 0.4
        topBarSwitch.isEnabled = isMasterEnabled
        edgeSnapSwitch.isEnabled = isMasterEnabled
        dividerSwitch.isEnabled = isMasterEnabled
        optionSwitch.isEnabled = isMasterEnabled
        topBarSwitch.state = isTopBarEnabled ? .on : .off
        edgeSnapSwitch.state = isEdgeSnapEnabled ? .on : .off
        dividerSwitch.state = isDividerEnabled ? .on : .off
        optionSwitch.state = isOptionSnapEnabled ? .on : .off
        reconnectButton?.isEnabled = isMasterEnabled && isDividerEnabled
        clearButton?.isEnabled = isMasterEnabled && isDividerEnabled
    }

    func resetHoverState() {
        reconnectButton?.resetHoverState()
        clearButton?.resetHoverState()
    }

    @objc private func optionSwitchChanged() {
        onToggleOption(optionSwitch.state == .on)
    }

    @objc private func topBarSwitchChanged() {
        onToggleTopBar(topBarSwitch.state == .on)
    }

    @objc private func edgeSnapSwitchChanged() {
        onToggleEdgeSnap(edgeSnapSwitch.state == .on)
    }

    @objc private func dividerSwitchChanged() {
        let isOn = dividerSwitch.state == .on
        onToggleDivider(isOn)
        reconnectButton?.isEnabled = isOn
        clearButton?.isEnabled = isOn
    }
}

/// NSMenu can stop tracking immediately after a press, without sending mouseExited.
/// Keep that state explicit, and let AppKit lay out the image and title.
@MainActor
private final class MenuActionButton: NSButton {
    private let onClick: () -> Void
    private var isHovered = false
    override var isEnabled: Bool {
        didSet {
            if !isEnabled { resetHoverState() }
            needsDisplay = true
        }
    }

    init(frame: NSRect, title: String, image: NSImage?, imagePosition: NSControl.ImagePosition = .imageLeading,
         onClick: @escaping () -> Void) {
        self.onClick = onClick
        super.init(frame: frame)
        self.title = title
        self.image = image
        self.imagePosition = imagePosition
        imageHugsTitle = true
        isBordered = false
        font = .systemFont(ofSize: 12, weight: .medium)
        contentTintColor = .labelColor
        target = self
        action = #selector(activate)
        setAccessibilityLabel(title)
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self, userInfo: nil
        ))
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func mouseEntered(with event: NSEvent) {
        guard isEnabled else { return }
        isHovered = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        resetHoverState()
    }

    func resetHoverState() {
        guard isHovered else { return }
        isHovered = false
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        activate()
    }

    override func accessibilityPerformPress() -> Bool {
        guard isEnabled else { return false }
        activate()
        return true
    }

    @objc private func activate() {
        guard isEnabled else { return }
        resetHoverState()
        onClick()
    }

    override func draw(_ dirtyRect: NSRect) {
        let radius: CGFloat = imagePosition == .imageAbove ? 12 : bounds.height / 2
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius)
        NSColor.labelColor.withAlphaComponent(isHovered ? 0.17 : 0.07).setFill()
        path.fill()
        if NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast {
            NSColor.secondaryLabelColor.setStroke()
            path.stroke()
        }
        super.draw(dirtyRect)
    }
}

// MARK: - 4. System & Footer View (Launch at Login Switch + Version + Quit)

@MainActor
private final class MenuFooterSectionView: NSView {
    private let loginSwitch = NSSwitch()
    private let onToggleLaunchAtLogin: (Bool) -> Void
    private let onQuit: () -> Void

    init(
        width: CGFloat,
        isLaunchAtLogin: Bool,
        versionText: String,
        onToggleLaunchAtLogin: @escaping (Bool) -> Void,
        onQuit: @escaping () -> Void
    ) {
        self.onToggleLaunchAtLogin = onToggleLaunchAtLogin
        self.onQuit = onQuit
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: 60))

        let loginLabel = NSTextField(labelWithString: "Launch at Login")
        loginLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
        loginLabel.textColor = .labelColor
        loginLabel.frame = NSRect(x: 16, y: 34, width: 160, height: 18)
        addSubview(loginLabel)

        loginSwitch.setAccessibilityLabel("Launch at Login")
        loginSwitch.controlSize = .small
        loginSwitch.state = isLaunchAtLogin ? .on : .off
        loginSwitch.target = self
        loginSwitch.action = #selector(loginSwitchChanged)
        loginSwitch.frame = NSRect(x: width - 58, y: 32, width: 38, height: 22)
        addSubview(loginSwitch)

        let versionLabel = NSTextField(labelWithString: versionText)
        versionLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .regular)
        versionLabel.textColor = .secondaryLabelColor
        versionLabel.frame = NSRect(x: 16, y: 6, width: width - 88, height: 16)
        addSubview(versionLabel)

        let quitButton = NSButton(title: "Quit", target: self, action: #selector(quitClicked))
        quitButton.isBordered = false
        quitButton.font = NSFont.systemFont(ofSize: 12.0, weight: .medium)
        quitButton.contentTintColor = .secondaryLabelColor
        quitButton.alignment = .right
        quitButton.frame = NSRect(x: width - 66, y: 5, width: 50, height: 18)
        addSubview(quitButton)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func updateLaunchAtLogin(_ enabled: Bool) {
        loginSwitch.state = enabled ? .on : .off
    }

    @objc private func loginSwitchChanged() {
        onToggleLaunchAtLogin(loginSwitch.state == .on)
    }

    @objc private func quitClicked() {
        onQuit()
    }
}
