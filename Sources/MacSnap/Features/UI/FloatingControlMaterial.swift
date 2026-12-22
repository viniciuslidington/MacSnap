import AppKit

/// Each floating panel has one material. Its contents share that surface, including
/// the layout thumbnails, so they never sample or refract one another.
@MainActor
enum FloatingControlMaterial {
    static func makeView(content: NSView, cornerRadius: CGFloat) -> NSView {
        // The package also builds with Xcode 16, which predates NSGlassEffectView.
        #if canImport(AppKit, _version: 2600)
        if #available(macOS 26, *) {
            let glass = NSGlassEffectView()
            glass.style = .regular
            glass.cornerRadius = cornerRadius
            glass.contentView = content
            #if canImport(AppKit, _version: 2700)
            if #available(macOS 27, *) {
                glass.effectIsInteractive = true
            }
            #endif
            return glass
        }
        #endif

        let material = NSVisualEffectView()
        material.material = .popover
        material.blendingMode = .behindWindow
        material.state = .active
        material.wantsLayer = true
        material.layer?.cornerRadius = cornerRadius
        material.layer?.masksToBounds = true
        content.frame = material.bounds
        content.autoresizingMask = [.width, .height]
        material.addSubview(content)
        return material
    }

    static func setCornerRadius(_ radius: CGFloat, on view: NSView) {
        #if canImport(AppKit, _version: 2600)
        if #available(macOS 26, *), let glass = view as? NSGlassEffectView {
            glass.cornerRadius = radius
            return
        }
        #endif
        view.layer?.cornerRadius = radius
    }
}
