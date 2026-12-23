# Landing page asset provenance

Initial assets generated on 2026-10-29; the menu render was refreshed on 2026-11-02 for MacSnap 1.0.11/build 12. The menu and social cards were refreshed on 2026-12-23 from MacSnap 1.0.14/build 16 and the bilingual website hero. The hero menu now uses the native Dark Aqua appearance (website dark theme). The PNGs of the native controls are AppKit **source renders**, not a screen recording or a capture of a user's desktop.

| Asset | Dimensions | Source |
| --- | --- | --- |
| `icon.png` | 256 × 256 px | Existing `Resources/AppIcon.icns`, exported with `sips` |
| `icon-128.png` | 128 × 128 px | Same original icon |
| `menu-native.png` | 620 × 874 px | Production `MenuHeaderView`, `QuickSnapSectionView`, `ControllersSectionView`, and `MenuFooterSectionView` |
| `layouts-native.png` | 1360 × 188 px | Production `SnapLayoutBarView` in expanded landscape mode, with its first slot hovered programmatically |
| `social-preview.png` | 1200 × 630 px | English browser render of the refreshed landing-page hero using the original icon, the current native menu render and the self-hosted fonts below |
| `social-preview-pt.png` | 1200 × 630 px | Portuguese browser render of the same composition |

Run `python3 scripts/render-site-menu.py --appearance dark` on macOS to regenerate `menu-native.png` from the current production sections and version metadata. The Option accelerator is shown off, matching its default; other enabled states are illustrative.

The native views were compiled from this checkout with Swift 6 into a temporary render harness outside the repository. The harness appended an entry point to a temporary copy of `MenuBarController.swift` to access its private section views, and otherwise compiled the unchanged production sources (excluding the app's normal `main.swift`). It created offscreen AppKit windows, used Dark Aqua for the current hero menu (Aqua for the original layout bar render) and `NSView.cacheDisplay` at 2× resolution, and wrote PNGs. No window was shown, no event monitor was started, no Accessibility prompt was requested, no user windows were moved, and no preferences were changed.

The menu image is a composition of the actual section views on a neutral background. It omits the system-drawn Horizontal Layouts and Vertical Layouts submenu rows and menu separators; it is not presented as a complete open menu screenshot. Enabled controls and granted permission are illustrative render states; Launch at Login is off. Actions are inert closures in the render harness. The layout bar image uses its actual hover drawing and an offscreen native material, so transparency can differ from the live app over a desktop. No interaction or installation behavior has been tested by these images.

Source SHA-256 at generation (menu refreshed for 1.0.14; layouts and icon retain their original provenance):

```text
f2ba4a0352c5b16061e5c356d64c640d0a9e6c589b805b81375e94cbfca9be67  Sources/MacSnap/Features/UI/MenuBarController.swift
785eeb3efecbf5db051346567d921ceb081c1f74e8e4c8feb76d7cf317e1a831  Sources/MacSnap/Features/UI/SnapLayoutBarWindow.swift
d7262af1b03ea374c4d732c78b1f587e10b931886afa91242c4a512885b241cd  Resources/AppIcon.icns
```

## Self-hosted fonts

The WOFF2 files came from the official [Google Fonts CSS API](https://developers.google.com/fonts/docs/css2) and `fonts.gstatic.com`. Their Latin subsets include Portuguese accented letters. CSS requests were for Geist normal variable 400–700 and Geist Mono normal variable 400–500. Use `font-display: swap`.

- [`fonts/geist-latin.woff2`](https://fonts.gstatic.com/s/geist/v5/gyByhwUxId8gMEwcGFWNOITd.woff2): [Geist](https://fonts.google.com/specimen/Geist), normal, variable weight 400–700, 29,288 bytes; license in `fonts/Geist-OFL.txt`.
- [`fonts/geist-mono-latin.woff2`](https://fonts.gstatic.com/s/geistmono/v6/or3nQ6H-1_WfwkMZI_qYFrcdmhHkjko.woff2): [Geist Mono](https://fonts.google.com/specimen/Geist+Mono), normal, variable weight 400–500, 23,108 bytes; license in `fonts/Geist-Mono-OFL.txt`.

The original SIL Open Font License texts are retained unchanged from the official [Geist](https://github.com/google/fonts/tree/main/ofl/geist) and [Geist Mono](https://github.com/google/fonts/tree/main/ofl/geistmono) font directories. The MacSnap icon is the repository's original branding. The macOS screenshots below are documented separately.

- `macos-open-warning.png`: screenshot supplied by the maintainer of the real Gatekeeper warning on first launch. It is an example, not a simulated assurance of Apple verification; the wording can vary by macOS version.

- `macos-window-tiling-settings.png`: maintainer-provided screenshot of the native macOS window tiling switches, displayed unchanged as a visual reference in both languages.
