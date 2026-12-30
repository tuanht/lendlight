import SwiftUI

/// "About" in the app's menu, with the version, the source code and the license.
struct AboutCommand: Commands {
    let app: String

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("About \(app)") { AboutPanel.show() }
        }
    }
}

@MainActor
enum AboutPanel {
    private static let repository = "https://github.com/tuanht/lendlight"

    static func show() {
        // The empty build number leaves out the "(1)" after the version.
        NSApp.orderFrontStandardAboutPanel(options: [.version: "", .credits: credits])
        NSApp.activate(ignoringOtherApps: true)
    }

    private static var credits: NSAttributedString {
        let text = NSMutableAttributedString()
        text.append(link("github.com/tuanht/lendlight", to: repository))
        text.append(NSAttributedString(string: "\n\nFree software under the "))
        text.append(link("GNU General Public License, version 3", to: repository + "/blob/master/LICENSE"))
        text.append(NSAttributedString(string: ". It comes with no warranty."))

        let centered = NSMutableParagraphStyle()
        centered.alignment = .center
        text.addAttributes([.font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
                            .foregroundColor: NSColor.labelColor,
                            .paragraphStyle: centered], range: NSRange(location: 0, length: text.length))
        return text
    }

    private static func link(_ title: String, to address: String) -> NSAttributedString {
        NSAttributedString(string: title, attributes: [.link: address])
    }
}
