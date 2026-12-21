import SwiftUI
import UsunCore

/// The state of the import sheet: what was found, what is checked, and how far the
/// import is.
final class ImportSheetModel: ObservableObject {
    enum Phase {
        case choose
        case importing
        case summary(ImportSummary)
    }

    let choices: [ImportChoice]
    @Published var checked: Set<String>
    @Published var options = ImportOptions()
    @Published private(set) var phase = Phase.choose
    /// The latest step, shown while importing ("Work: reading cookies…").
    @Published private(set) var progress = ""
    /// Chosen browsers that were running when Import was clicked: they must be quit first.
    @Published private(set) var running: [String] = []
    /// Stop was clicked: the import ends after its current step.
    @Published private(set) var isStopping = false

    private let controller: ImportController

    init(controller: ImportController) {
        self.controller = controller
        choices = controller.choices()
        checked = Set(choices.map(\.id))
    }

    /// The browsers found, in order, each with its choices.
    var groups: [(source: ImportSource, choices: [ImportChoice])] {
        ImportSource.allCases.compactMap { source in
            let own = choices.filter { $0.source == source }
            return own.isEmpty ? nil : (source, own)
        }
    }

    var chosen: [ImportChoice] { choices.filter { checked.contains($0.id) } }

    /// Tabs come from Arc Spaces only.
    var offersTabs: Bool { choices.contains { $0.arcSpace != nil } }

    /// At least one thing is chosen and at least one kind of data is checked.
    var canStart: Bool {
        !checked.isEmpty
            && ((offersTabs && options.tabs) || options.bookmarks || options.history || options.cookies)
    }

    /// Import, and Retry: starts unless a chosen browser is running.
    func start() {
        let chosen = chosen
        guard !chosen.isEmpty, canStart, case .choose = phase else { return }
        running = controller.runningBrowsers(for: chosen)
        guard running.isEmpty else { return }
        phase = .importing
        progress = "Reading…"
        controller.run(
            chosen, options: options,
            progress: { [weak self] event in
                guard let self, !self.isStopping else { return }
                self.progress = "\(self.choices.first { $0.id == event.choiceID }?.title ?? ""): \(event.stage.status)"
            },
            completion: { [weak self] summary in self?.phase = .summary(summary) }
        )
    }

    /// Stop: the import ends after the current step; what was imported stays.
    func stop() {
        guard case .importing = phase, !isStopping else { return }
        isStopping = true
        progress = "Stopping…"
        controller.stop()
    }

    /// The choice was changed: the "quit first" message no longer describes it.
    func choicesChanged() {
        running = []
    }
}

/// File › Import from Another Browser…: choose what to import, watch it run, read what
/// came over.
struct ImportSheet: View {
    @ObservedObject var model: ImportSheetModel
    let onCancel: () -> Void
    /// Done, with the first imported Profile (the window then shows it), if any.
    let onDone: (_ firstProfileID: String?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Import from Another Browser")
                .font(Theme.display(15))
                .foregroundColor(Theme.foreground)
            switch model.phase {
            case .choose:
                if model.choices.isEmpty { nothingFound } else { choose }
            case .importing:
                importing
            case .summary(let summary):
                self.summary(summary)
            }
        }
        .padding(20)
        .frame(width: 460, height: 480, alignment: .topLeading)
        .background(Theme.panel)
    }

    // MARK: Choose

    private var nothingFound: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("No Arc, Chrome, Brave or Edge data was found on this Mac.")
                .font(Theme.ui(13))
                .foregroundColor(Theme.muted)
            Spacer()
            HStack {
                Spacer()
                Button("Close", action: onCancel)
                    .font(Theme.ui(13))
                    .keyboardShortcut(.cancelAction)
            }
        }
    }

    private var choose: some View {
        VStack(alignment: .leading, spacing: 14) {
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(model.groups, id: \.source) { group in
                        label(group.source.displayName)
                            .padding(.top, 2)
                        ForEach(group.choices) { choice in
                            Toggle(isOn: isChecked(choice.id)) {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(choice.title)
                                        .font(Theme.ui(13))
                                        .foregroundColor(Theme.foreground)
                                    Text(choice.subtitle)
                                        .font(Theme.ui(11))
                                        .foregroundColor(Theme.muted)
                                }
                                .padding(.leading, 4)
                            }
                            .toggleStyle(.checkbox)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
            }
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.04)))

            label("What to import")
            HStack(spacing: 16) {
                if model.offersTabs {
                    Toggle("Tabs", isOn: $model.options.tabs)
                }
                Toggle("Bookmarks", isOn: $model.options.bookmarks)
                Toggle("History", isOn: $model.options.history)
                Toggle("Cookies (logins)", isOn: $model.options.cookies)
            }
            .toggleStyle(.checkbox)
            .font(Theme.ui(13))
            .foregroundColor(Theme.foreground)

            if model.options.cookies {
                Text("To import logins, macOS will ask for access to each browser's “Safe Storage” key. "
                    + "Passwords saved in the browser are not imported.")
                    .font(Theme.ui(12))
                    .foregroundColor(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !model.running.isEmpty {
                Text("Quit \(Self.list(model.running)), then try again.")
                    .font(Theme.ui(13, .medium))
                    .foregroundColor(Theme.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Spacer()
                Button("Cancel", action: onCancel)
                    .font(Theme.ui(13))
                    .keyboardShortcut(.cancelAction)
                // Brand primary button (signature gradient).
                Button(model.running.isEmpty ? "Import" : "Retry") { model.start() }
                    .buttonStyle(UsunButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .disabled(!model.canStart)
                    .opacity(model.canStart ? 1 : 0.5)
            }
        }
    }

    private func isChecked(_ id: String) -> Binding<Bool> {
        Binding(
            get: { model.checked.contains(id) },
            set: { isOn in
                if isOn { model.checked.insert(id) } else { model.checked.remove(id) }
                model.choicesChanged()
            }
        )
    }

    // MARK: Importing

    private var importing: some View {
        VStack(spacing: 12) {
            Spacer()
            ProgressView().controlSize(.small)
            Text(model.progress)
                .font(Theme.ui(13))
                .foregroundColor(Theme.muted)
                .lineLimit(2)
                .multilineTextAlignment(.center)
            Spacer()
            HStack {
                Spacer()
                Button("Stop") { model.stop() }
                    .font(Theme.ui(13))
                    .keyboardShortcut(.cancelAction)
                    .disabled(model.isStopping)
            }
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: Summary

    private func summary(_ summary: ImportSummary) -> some View {
        let passwords = summary.profiles.reduce(0) { $0 + $1.savedPasswords }
        return VStack(alignment: .leading, spacing: 14) {
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(summary.profiles.enumerated()), id: \.offset) { _, profile in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(Self.line(for: profile))
                                .font(Theme.ui(13))
                                .foregroundColor(Theme.foreground)
                            ForEach(Array(profile.problems.enumerated()), id: \.offset) { _, problem in
                                Text(problem)
                                    .font(Theme.ui(12))
                                    .foregroundColor(Theme.red)
                            }
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
            }
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.04)))

            VStack(alignment: .leading, spacing: 6) {
                if summary.stopped {
                    Text("Stopped: the rest was not imported.")
                        .foregroundColor(Theme.foreground)
                }
                if passwords > 0 {
                    Text("\(ImportController.counted(passwords, "saved password")) \(passwords == 1 ? "was" : "were") found "
                        + "and not imported (use a password manager's own import).")
                }
                Text("Some sites (Google, banks) may still ask you to sign in again.")
            }
            .font(Theme.ui(12))
            .foregroundColor(Theme.muted)
            .fixedSize(horizontal: false, vertical: true)

            HStack {
                Spacer()
                Button("Done") { onDone(summary.profiles.first { !$0.profileID.isEmpty }?.profileID) }
                    .buttonStyle(UsunButtonStyle())
                    .keyboardShortcut(.defaultAction)
            }
        }
    }

    /// "Work: 12 tabs, 340 bookmarks, 5,210 history entries, 1,822 of 1,830 cookies".
    /// Only what was found is listed.
    static func line(for profile: ImportSummary.Profile) -> String {
        guard !profile.profileID.isEmpty else { return "\(profile.name): not imported" }
        var parts: [String] = []
        if profile.tabs > 0 { parts.append(ImportController.counted(profile.tabs, "tab")) }
        if profile.bookmarks > 0 { parts.append(ImportController.counted(profile.bookmarks, "bookmark")) }
        if profile.history > 0 {
            parts.append(ImportController.counted(profile.history, "history entry", plural: "history entries"))
        }
        if profile.cookiesFound > 0 {
            let imported = NumberFormatter.localizedString(from: NSNumber(value: profile.cookiesImported), number: .decimal)
            parts.append("\(imported) of \(ImportController.counted(profile.cookiesFound, "cookie"))")
        }
        return "\(profile.name): \(parts.isEmpty ? "nothing to import" : parts.joined(separator: ", "))"
    }

    /// "Arc", "Arc and Chrome", "Arc, Chrome and Brave".
    static func list(_ names: [String]) -> String {
        guard names.count > 1 else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .font(Theme.ui(12, .medium))
            .foregroundColor(Theme.muted)
    }
}
