import SwiftUI
import UsunCore

/// The New / Edit Profile sheet: name, emoji icon, color, and Delete for an existing one.
struct ProfileEditorView: View {
    let title: String
    let canDelete: Bool
    let onSave: (_ name: String, _ icon: String, _ color: String) -> Void
    let onCancel: () -> Void
    let onDelete: () -> Void
    @State var name: String
    @State var icon: String
    @State var color: String

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title)
                .font(Theme.display(15))
                .foregroundColor(Theme.foreground)

            TextField("Name", text: $name)
                .textFieldStyle(.roundedBorder)
                .font(Theme.ui(13))

            Text("Icon")
                .font(Theme.ui(12, .medium))
                .foregroundColor(Theme.muted)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(32), spacing: 6), count: 8), alignment: .leading, spacing: 6) {
                ForEach(ProfilePalette.icons, id: \.self) { candidate in
                    Button {
                        icon = candidate
                    } label: {
                        Text(candidate)
                            .font(.system(size: 17))
                            .frame(width: 32, height: 32)
                            .background(
                                RoundedRectangle(cornerRadius: 7)
                                    .fill(Color.white.opacity(icon == candidate ? 0.15 : 0.04))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 7)
                                    .stroke(Color(profileHex: color), lineWidth: icon == candidate ? 1.5 : 0)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }

            Text("Color")
                .font(Theme.ui(12, .medium))
                .foregroundColor(Theme.muted)
            HStack(spacing: 10) {
                ForEach(ProfilePalette.colors, id: \.self) { candidate in
                    Button {
                        color = candidate
                    } label: {
                        Circle()
                            .fill(Color(profileHex: candidate))
                            .frame(width: 22, height: 22)
                            .overlay(
                                Circle()
                                    .stroke(Theme.foreground, lineWidth: color.lowercased() == candidate ? 2 : 0)
                                    .padding(-3)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }

            HStack {
                if canDelete {
                    Button("Delete Profile…", role: .destructive, action: onDelete)
                        .font(Theme.ui(13))
                }
                Spacer()
                Button("Cancel", action: onCancel)
                    .font(Theme.ui(13))
                    .keyboardShortcut(.cancelAction)
                // Brand primary button (signature gradient).
                Button("Save") { onSave(trimmedName, icon, color) }
                    .buttonStyle(UsunButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .disabled(trimmedName.isEmpty)
                    .opacity(trimmedName.isEmpty ? 0.5 : 1)
            }
            .padding(.top, 6)
        }
        .padding(20)
        .frame(width: 380)
        .background(Theme.panel)
    }
}
