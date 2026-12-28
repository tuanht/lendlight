import SwiftUI

/// The smaller line under a title, with a warning symbol if it is about a problem.
struct DetailText: View {
    private let text: String
    private let isProblem: Bool

    init(_ text: String, isProblem: Bool = false) {
        self.text = text
        self.isProblem = isProblem
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            if isProblem {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow).accessibilityHidden(true)
            }
            Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .font(.callout)
    }
}
