import Foundation

/// Names come from the other computer, so they are never shown as they are.
public enum PeerName {
    private static let mostCharacters = 40
    /// One character can hold any number of accents, which would cover the text around it.
    private static let mostScalars = 160

    public static func shown(_ raw: String) -> String {
        var name = String.UnicodeScalarView()
        for character in raw {
            if character.isNewline {
                name.append(" ")
            } else {
                name.append(contentsOf: character.unicodeScalars.filter {
                    ![.control, .format].contains($0.properties.generalCategory)
                })
            }
        }
        let trimmed = String(name).trimmingCharacters(in: .whitespacesAndNewlines)
        let cut = String(String.UnicodeScalarView(trimmed.prefix(mostCharacters).unicodeScalars.prefix(mostScalars)))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cut.isEmpty ? "Unknown Mac" : cut
    }
}
