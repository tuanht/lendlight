import SwiftUI

/// The last status line of the menu, if something needs the user.
struct ProblemLine: View {
    let title: String
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            Label { Text(title) } icon: { Image(nsImage: .problem) }
        }
        .labelStyle(.titleAndIcon)
    }
}

/// The app's symbol in the menu bar, in red for a debug build.
struct MenuBarIcon: View {
    let isPictureStopped: Bool
    /// Another Mac's keyboard and trackpad control this one.
    var isControlled = false
    let description: String

    var body: some View {
        // The menu bar ignores `accessibilityLabel`, and takes only the description of the image.
        Image(nsImage: image)
    }

    private var image: NSImage {
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: description) ?? NSImage()
        guard isDebugBuild, let red = image.withSymbolConfiguration(.init(paletteColors: [.systemRed])) else { return image }
        // The menu bar would otherwise draw it in its own color.
        red.isTemplate = false
        red.accessibilityDescription = description
        return red
    }

    private var symbol: String {
        if isControlled { return "keyboard" }
        return isPictureStopped ? "display.trianglebadge.exclamationmark" : "display"
    }
}

private extension NSImage {
    /// Menus take the color only from the image itself.
    static let problem: NSImage = {
        let image = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(.preferringMulticolor()) ?? NSImage()
        image.isTemplate = false
        return image
    }()
}
