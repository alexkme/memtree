import AppKit

/// Static text and layout for the Settings window, kept here so tests can check it.
public enum SettingsAbout {
    public static let intro = "A tiny macOS menu bar memory and CPU monitor, with a per-app treemap and a scriptable CLI."

    public static func versionLine(version: String = AppVersion.current, build: String = AppVersion.build) -> String {
        "Version \(AppVersion.display(version: version, build: build))"
    }
}

/// A flipped document view, so a page shorter than the window starts at the top.
/// A plain NSView's origin is at the bottom left, and NSClipView pins a short
/// document to its origin, which left short tabs sitting at the bottom.
public final class SettingsPageDocument: NSView {
    override public var isFlipped: Bool { true }
}

public enum SettingsPage {
    /// Wraps a page stack in a vertical scroll view whose content starts at the top.
    @MainActor
    public static func scroll(_ stack: NSView, top: CGFloat = 16, side: CGFloat = 20, bottom: CGFloat = 16) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        let document = SettingsPageDocument()
        document.translatesAutoresizingMaskIntoConstraints = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: document.topAnchor, constant: top),
            stack.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: side),
            stack.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -side),
            stack.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -bottom)
        ])
        scroll.documentView = document
        document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor).isActive = true
        return scroll
    }
}

/// Explanations for Treemap settings rows, shown as tooltips on the underlined labels.
public enum TreemapSettingsTips {
    public static let area = "Shown sizes and percents stay the same. Higher values shrink large tiles and grow small ones."
    public static let shortcut = "Opens the treemap, like a menu bar click. No shortcut until you set one. Delete or Clear turns it off."
    public static let animation = "A quarter-second move when drilling, going back, or refreshing. Off when Reduce Motion is on. Switching Memory and CPU does not move."
    public static let colors = "Category uses one color per kind. Distinct keeps a stable color for each group. Current with Category matches the original colors."
}

extension TreemapScale {
    /// The Area slider runs the other way from the exponent: moving right shrinks
    /// large tiles and grows small ones. The slider and its number show
    /// `minimum + maximum - exponent`; the stored exponent does not change.
    public static func controlValue(forExponent exponent: Double) -> Double {
        clamped(minimumExponent + maximumExponent - clamped(exponent))
    }

    public static func exponent(forControlValue value: Double) -> Double {
        let control = value.isFinite ? value : controlValue(forExponent: TreemapScale.exponent)
        return clamped(minimumExponent + maximumExponent - control)
    }
}

extension TreemapPalette {
    /// What a palette's colors are based on, for the Settings tooltip.
    public static func summary(for id: String) -> String? {
        switch id {
        case "current": return "The original 0.1.2 category colors."
        case "pastel": return "Low saturation."
        case "vivid": return "High saturation."
        case "cvd": return "Color-vision friendly, based on Okabe\u{2013}Ito."
        case "mono": return "One blue-gray family, separated by lightness."
        case "dark": return "Brighter tile colors chosen for contrast on a dark canvas."
        default: return nil
        }
    }
}
