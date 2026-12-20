import SwiftUI

struct AppDetailView: View {
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.dismiss) private var dismiss

    let appID: UUID
    var onLaunch: (InstalledApp) -> Void

    @State private var settings = AppLaunchSettings()
    @State private var loaded = false
    @State private var confirmDelete = false

    init(appID: UUID, onLaunch: @escaping (InstalledApp) -> Void) {
        self.appID = appID
        self.onLaunch = onLaunch
    }

    private var app: InstalledApp? { store.apps.first { $0.id == appID } }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.background.ignoresSafeArea()
                if let app {
                    content(for: app)
                } else {
                    Text("This app was removed.")
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Theme.background, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .tint(Theme.accent)
        .onAppear {
            if !loaded, let app {
                settings = app.settings
                loaded = true
            }
        }
        .onChange(of: settings) { _, newValue in
            guard loaded else { return }
            store.updateSettings(newValue, for: appID)
        }
    }

    private func content(for app: InstalledApp) -> some View {
        ScrollView {
            VStack(spacing: 16) {
                header(for: app)

                Button { onLaunch(app) } label: {
                    Label("Launch", systemImage: "play.fill")
                }
                .buttonStyle(AccentButtonStyle())

                Card {
                    sectionTitle("About")
                    InfoRow(title: "Version", value: app.versionText)
                    InfoRow(title: "Requires", value: app.requiresText)
                    if let target = app.targetSdk {
                        InfoRow(title: "Built for", value: "Android \(AndroidVersions.name(forAPI: target))")
                    }
                    InfoRow(title: "Size", value: ByteCountFormatter.string(fromByteCount: app.fileSize, countStyle: .file))
                    InfoRow(title: "Native code", value: app.abiText)
                    InfoRow(title: "Added", value: app.importedAt.formatted(date: .abbreviated, time: .shortened))
                    if let last = app.lastLaunchedAt {
                        InfoRow(title: "Last launched", value: last.formatted(date: .abbreviated, time: .shortened))
                    }
                }

                Card {
                    HStack(spacing: 10) {
                        Image(systemName: app.isARMCompatible ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(app.isARMCompatible ? Theme.accent : Theme.danger)
                        Text(app.compatibilityText)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Theme.textPrimary)
                    }
                }

                Card {
                    sectionTitle("Launch settings")
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Resolution").font(.subheadline).foregroundStyle(Theme.textSecondary)
                        Picker("Resolution", selection: $settings.resolutionScale) {
                            Text("50%").tag(0.5)
                            Text("75%").tag(0.75)
                            Text("100%").tag(1.0)
                        }
                        .pickerStyle(.segmented)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Frame rate cap").font(.subheadline).foregroundStyle(Theme.textSecondary)
                        Picker("Frame rate cap", selection: $settings.fpsCap) {
                            Text("30").tag(30)
                            Text("60").tag(60)
                            Text("120").tag(120)
                        }
                        .pickerStyle(.segmented)
                    }
                    Stepper(value: $settings.ramBudgetMB, in: 1024...6144, step: 512) {
                        HStack {
                            Text("RAM budget").foregroundStyle(Theme.textPrimary)
                            Spacer()
                            Text("\(settings.ramBudgetMB) MB").foregroundStyle(Theme.textSecondary)
                        }
                    }
                    Toggle(isOn: $settings.showNavPill) {
                        Text("Floating back button").foregroundStyle(Theme.textPrimary)
                    }
                }

                Button(role: .destructive) { confirmDelete = true } label: {
                    Label("Delete from library", systemImage: "trash")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.danger)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .confirmationDialog("Delete \(app.label)?", isPresented: $confirmDelete, titleVisibility: .visible) {
                    Button("Delete", role: .destructive) {
                        store.delete(app)
                        dismiss()
                    }
                }
            }
            .padding(16)
        }
    }

    private func header(for app: InstalledApp) -> some View {
        VStack(spacing: 12) {
            AppIconView(app: app, image: store.icon(for: app), size: 104)
                .shadow(color: Theme.accent.opacity(0.25), radius: 20, y: 8)
            Text(app.label)
                .font(.title2.bold())
                .foregroundStyle(Theme.textPrimary)
                .multilineTextAlignment(.center)
            Text(app.packageName)
                .font(.caption.monospaced())
                .foregroundStyle(Theme.textSecondary)
                .textSelection(.enabled)
        }
        .padding(.top, 8)
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.caption.weight(.bold))
            .foregroundStyle(Theme.accent)
            .tracking(1.2)
    }
}

struct InfoRow: View {
    let title: String
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .foregroundStyle(Theme.textSecondary)
            Spacer(minLength: 16)
            Text(value)
                .foregroundStyle(Theme.textPrimary)
                .multilineTextAlignment(.trailing)
        }
        .font(.subheadline)
    }
}
