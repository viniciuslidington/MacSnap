# Changelog

## [1.0.15] - 2026-12-27

### Fixed

- Detaching a Chrome tab and dragging it to another display could pull the original window into the same corner. MacSnap now checks which window reached the destination before snapping.
- Ao destacar uma aba do Chrome e arrastá-la para outro monitor, a janela original podia ir para o mesmo canto. O MacSnap agora verifica qual janela chegou ao monitor de destino antes do encaixe.

Tested with simulated window drags. Live Chrome and Intel/macOS 13 behavior remain unverified.

## [1.0.14] - 2026-12-22

### Maintenance

- Maintenance build for validating the Sparkle update path from 1.0.13 with the same permanent signing certificate and existing update verification key.

## [1.0.13] - 2026-12-22

### Added

- Native AppKit Liquid Glass for the floating layout bar and paired resize handle on macOS 26 and later, with an AppKit material fallback for earlier macOS versions.
- Update status and build number in the menu, including the last update check and a pending update indicator.
- Guided Accessibility recovery and a Restart MacSnap action when macOS needs a process restart to refresh authorization.

### Changed

- Releases use a pinned, stable self-signed code-signing certificate with Sparkle's existing EdDSA archive verification. Existing ad-hoc installations may need one Accessibility reauthorization when migrating to this identity.
- Simplified menu controls with system symbols and native buttons, coordinated snap-preview highlights with the system accent color, and respected Reduce Motion for snap-bar transitions.
- Release preparation builds against the macOS 26 SDK while retaining macOS 13 as the minimum deployment target and verifying the exact signed ZIP and DMG before publication.

### Fixed

- The menu reports missing Accessibility permission and inactive drag capture accurately, retries disabled event taps, and offers a manual capture restart.
- Stale recovery timers and snap-bar dismissal callbacks cannot interrupt a newer interaction.

## [1.0.12] - 2026-11-29

### Changed

- Added a `0.15s` `AXUIElementSetMessagingTimeout` guard across Accessibility calls (`0.35s` for frame writes) to prevent unresponsive target apps from stalling the main thread or causing macOS to disable the global event tap.
- Coalesced high-frequency drag events (`leftMouseDragged`) in `GlobalEventMonitor`, filtered irrelevant modifier/ignored-drag events before `@MainActor` dispatch, and deduplicated steady-zone snap preview calculations and overlay updates.
- Batched and short-TTL-cached window frame/size-limit AX attribute reads, display geometry (`ScreenService`), and WindowServer snapshots (`NativeWindowDiscovery`), with immediate invalidation on window moves, snaps, app switches, and display changes.
- Replaced per-tick CPU bitmap drawing in `PreviewOverlayWindow` and `PairedResizeOverlayWindow` with GPU `CALayer` rendering, avoided redundant divider cursor-rect/overlay redraws during paired resizing, and skipped no-op window writes on release.
- Reduced idle CPU wakeups by replacing continuous 2-second Accessibility polling with `DistributedNotificationCenter` observation and a `60s` tolerated backoff when healthy.
- Reduced release binary size with `-dead_strip` and `strip -x`, replaced `/bin/ps` polling in `MacSnapUninstaller` with `Darwin` `libproc`, and improved landing page loading (`AVIF`/`WebP` hero image and layout-read scheduling).

## [1.0.11 — build 12] - 2026-11-02

### Added

- Optional “Hold ⌥ to Snap Earlier” menu switch, off by default and saved between launches. Option expands edge/corner detection while held; ordinary dragging remains available without it. Modifier changes and release revalidate the preview target.

### Changed

- Bilingual website installation guidance now covers the DMG, Gatekeeper, Accessibility, native tiling settings and advanced Terminal installation.
- Release tooling supports immutable build revision tags while retaining the visible app version.

## [1.0.11 — build 11] - 2026-11-02

### Fixed

- Unchanged snap targets retain their exact origin; frame-conversion tests allow floating-point rounding and cover the CI runner geometry.

- Snap shadows fit reported window size bounds and share placement geometry. Unavailable bounds retain the default preview; impossible or invalid bounds suppress the shadow and prevent placement.

- Paired resizing cancels if either window moves or changes size outside the captured operation, instead of pulling it back into the split.
- Expired resize geometry clears its own preview and divider while preserving presentations belonging to a replacement operation.
- Snap recognition reserves the window boundary for native resizing and rejects size changes during the gesture or immediately before release; normal window movement and bounded geometry rounding remain eligible.

## [1.0.10] - 2026-11-01

### Fixed

- Window monitoring now waits for effective Accessibility authorization, retries failed event-tap registration and resumes after permission is renewed, without requiring another app restart.
- Accessibility settings guidance and generated release notes explain how to renew an older build's permission after an ad-hoc signed update without reinstalling MacSnap.

## [1.0.9] - 2026-10-31

### Fixed

- Full-screen and fixed-size windows no longer activate snap previews or paired resizing. Entering full screen cancels captured gestures and deferred writes, and stale dividers stop intercepting clicks.

## [1.0.8] - 2026-10-30

### Added

- A branded, bilingual drag-to-Applications DMG installer, verified against the signed ZIP payload before publication; website downloads switch only after the DMG is approved and publicly verified.
- Clean uninstallation from the status menu or Terminal, with confirmation, a read-only preview and cleanup of settings, caches, startup entries and app-specific permissions.
- Sparkle updates from the status menu, with pending-version reminders, scheduled-check preferences and a separate automatic-download/install preference.
- EdDSA-authenticated universal update archives, draft release preparation and explicit approval before feed publication.
- Feed preservation across website deployments, stale-publication rejection and permanent withdrawal of affected builds.

### Changed

- Application shutdown waits for an active window drag or paired resize to finish.
- Bundle assembly includes Sparkle and its license; the public installer preserves the shipped signature without removing quarantine or re-signing the app.

### Fixed

- Moving from a quarter-screen layout to Maximize across the gap between cards no longer lets a stale fade-out hide the new preview. The displayed target stays aligned with the layout applied on release.

### Release notes

- Version 1.0.7 users need one manual installation of the first updater-enabled release.
- Intel/macOS 13 execution testing is deferred to future user testing by the maintainer's decision. Universal slices and the declared macOS 13 minimum are verified; runtime compatibility remains unverified.
- A local full-MacSnap A → B rehearsal passed under a separate test identity. Production-identity Accessibility, clean-profile migration and login behavior still require acceptance checks. Fully unattended updates are not claimed.

## [1.0.7] - 2026-10-28

### Changed

- Menu icons, badges, and action buttons use neutral tones in light and dark mode; toggles retain the native accent color.

### Fixed

- Quick Snap and pairing action buttons no longer keep their hover highlight after a click or after closing and reopening the menu.

### Added

- Labeled Quick Snap and pairing action buttons support press actions from assistive technologies.
