import SwiftUI
import UsunCore

/// A text field that edits a name in place (a folder's title, the profile's name), as in
/// Finder: Enter or clicking elsewhere keeps the new name, Esc cancels (nil). It takes the
/// keyboard when it appears and reports once.
struct InlineRenameField: View {
    let initial: String
    let placeholder: String
    var font: Font = Theme.rowFont
    let onFinish: (String?) -> Void

    @State private var draft = ""
    @State private var finished = false
    @FocusState private var focused: Bool
    @Environment(\.themePalette) private var palette

    var body: some View {
        TextField(placeholder, text: $draft)
            .textFieldStyle(.plain)
            .font(font)
            .foregroundColor(palette.primaryText.color)
            .focused($focused)
            .onSubmit { finish(draft) }
            .onExitCommand { finish(nil) }
            .onChange(of: focused) {
                if !focused { finish(draft) }
            }
            .onAppear {
                draft = initial
                finished = false
                focused = true
            }
    }

    private func finish(_ name: String?) {
        guard !finished else { return }
        finished = true
        onFinish(name)
    }
}
