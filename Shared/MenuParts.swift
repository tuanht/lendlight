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

/// The app's symbol in the menu bar.
struct MenuBarIcon: View {
    let isPictureStopped: Bool
    let description: String

    var body: some View {
        // The menu bar ignores `accessibilityLabel`, and takes only the description of the image.
        Image(nsImage: NSImage(systemSymbolName: isPictureStopped ? "display.trianglebadge.exclamationmark" : "display",
                               accessibilityDescription: description) ?? NSImage())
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
