import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.dismiss) private var dismiss

    @AppStorage("librarySort") private var sortRaw = LibrarySort.recent.rawValue
    @AppStorage("largeTiles") private var largeTiles = true
    @AppStorage("showVersions") private var showVersions = true

    @State private var confirmRemoveAll = false

    private var appVersion: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(version) (\(build))"
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Library") {
                    Picker("Sort by", selection: $sortRaw) {
                        ForEach(LibrarySort.allCases) { sort in
                            Text(sort.title).tag(sort.rawValue)
                        }
                    }
                    Toggle("Large tiles", isOn: $largeTiles)
                    Toggle("Show versions", isOn: $showVersions)
                }
                .listRowBackground(Theme.surface)

                Section("Engine") {
                    LabeledContent("Android runtime", value: store.engine.statusText)
                    Text("The hub is ready. Running APKs needs the engine described in the technical plan, which plugs in here once it's built.")
                        .font(.footnote)
                        .foregroundStyle(Theme.textSecondary)
                }
                .listRowBackground(Theme.surface)

                Section("Storage") {
                    LabeledContent("Apps", value: "\(store.apps.count)")
                    LabeledContent("Space used", value: ByteCountFormatter.string(fromByteCount: store.totalSize, countStyle: .file))
                    Button("Remove all apps", role: .destructive) { confirmRemoveAll = true }
                        .disabled(store.apps.isEmpty)
                }
                .listRowBackground(Theme.surface)

                Section("Diagnostics") {
                    NavigationLink("Import log") {
                        ImportLogView()
                    }
                }
                .listRowBackground(Theme.surface)

                Section("About") {
                    LabeledContent("Version", value: appVersion)
                    LabeledContent("By", value: "Larpfx")
                }
                .listRowBackground(Theme.surface)
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Theme.background, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .confirmationDialog("Remove all apps?", isPresented: $confirmRemoveAll, titleVisibility: .visible) {
                Button("Remove all", role: .destructive) { store.deleteAll() }
            } message: {
                Text("Every imported APK and its settings will be deleted from DroidLayer.")
            }
        }
        .tint(Theme.accent)
    }
}

struct ImportLogView: View {
    @EnvironmentObject private var store: LibraryStore

    var body: some View {
        ScrollView {
            if store.importLog.isEmpty {
                Text("Nothing logged yet. Import an APK and its steps appear here.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
            } else {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(store.importLog.reversed().enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(.caption.monospaced())
                            .foregroundStyle(Theme.textPrimary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(16)
            }
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("Import log")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    UIPasteboard.general.string = store.importLog.joined(separator: "\n")
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                .accessibilityLabel("Copy log")
                Button(role: .destructive) {
                    store.clearLog()
                } label: {
                    Image(systemName: "trash")
                }
                .accessibilityLabel("Clear log")
            }
        }
    }
}
