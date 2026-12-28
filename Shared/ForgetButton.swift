import SwiftUI

/// Asks before it forgets the other computer.
struct ForgetButton: View {
    /// Cleaned for showing.
    let name: String
    let consequence: String
    let forget: () -> Void

    @State private var isAsking = false

    var body: some View {
        Button("Forget…") { isAsking = true }
            .confirmationDialog("Forget “\(name)”?", isPresented: $isAsking) {
                Button("Forget", role: .destructive, action: forget)
                Button("Cancel", role: .cancel) {}.keyboardShortcut(.defaultAction)
            } message: {
                Text(consequence)
            }
    }
}
