import CableCore
import SwiftUI

/// The live numbers. Apart from `SenderModel`, so that the menu and VoiceOver don't react to them every second.
@MainActor
final class PerformanceModel: ObservableObject {
    @Published var performance: Performance?
}

/// The numbers of the connected iMac, a row each.
struct PerformanceRows: View {
    @ObservedObject var model: PerformanceModel

    var body: some View {
        ForEach(model.performance?.rows ?? []) { row in
            LabeledContent(row.name) {
                Text(row.value).foregroundStyle(.secondary).monospacedDigit()
            }
            .accessibilityElement(children: .combine)
        }
    }
}
