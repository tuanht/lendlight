import CableCore
import SwiftUI

/// The switch for sharing the keyboard and trackpad, with what to do next.
struct SharingRow: View {
    private static let title = "Share keyboard and trackpad"

    @Binding var isOn: Bool
    let situation: SharingSituation

    var body: some View {
        VStack(alignment: .leading) {
            Toggle(Self.title, isOn: $isOn)
                .accessibilityLabel(situation.line.map { "\(Self.title). \($0)" } ?? Self.title)
            if let line = situation.line {
                DetailText(line, isProblem: situation.isProblem).accessibilityHidden(true)
            }
        }
    }
}
