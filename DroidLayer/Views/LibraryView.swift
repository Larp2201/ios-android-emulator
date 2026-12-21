import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("librarySort") private var sortRaw = LibrarySort.recent.rawValue
    @AppStorage("largeTiles") private var largeTiles = true
    @AppStorage("showVersions") private var showVersions = true

    @State private var search = ""
    @State private var showImporter = false
    @State private var showSettings = false
    @State private var detailApp: InstalledApp?
    @State private var launchingApp: InstalledApp?
    @State private var pendingDelete: InstalledApp?

    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: largeTiles ? 150 : 104), spacing: 14)]
    }

    private var visibleApps: [InstalledApp] {
        let query = search.trimmingCharacters(in: .whitespaces).lowercased()
        let base = query.isEmpty ? store.apps : store.apps.filter {
            $0.label.lowercased().contains(query) || $0.packageName.lowercased().contains(query)
        }
        switch LibrarySort(rawValue: sortRaw) ?? .recent {
        case .name:
            return base.sorted { $0.label.localizedCaseInsensitiveCompare($1.label) == .orderedAscending }
        case .imported:
            return base.sorted { $0.importedAt > $1.importedAt }
        case .recent:
            return base.sorted { $0.sortDate > $1.sortDate }
        }
    }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                Theme.background.ignoresSafeArea()

                if store.apps.isEmpty {
                    EmptyLibraryView { showImporter = true }
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 18) {
                            summaryBar
                            if visibleApps.isEmpty {
                                Text("No apps match \u{201C}\(search)\u{201D}.")
                                    .foregroundStyle(Theme.textSecondary)
                                    .frame(maxWidth: .infinity)
                                    .padding(.top, 40)
                            } else {
                                LazyVGrid(columns: columns, spacing: 14) {
                                    ForEach(visibleApps) { app in
                                        tile(for: app)
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 90)
                    }
                    .searchable(text: $search, prompt: "Search your apps")
                }

                if let banner = store.banner {
                    ImportBannerView(banner: banner)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 12)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.spring(duration: 0.35), value: store.banner)
            .onChange(of: scenePhase, initial: true) { _, phase in
                if phase == .active {
                    store.scanForIncomingFiles(reason: "app opened")
                }
            }
            .navigationTitle("DroidLayer")
            .toolbarBackground(Theme.background, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showSettings = true } label: {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel("Settings")
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Menu {
                        Picker("Sort by", selection: $sortRaw) {
                            ForEach(LibrarySort.allCases) { sort in
                                Text(sort.title).tag(sort.rawValue)
                            }
                        }
                        Toggle("Large tiles", isOn: $largeTiles)
                    } label: {
                        Image(systemName: "line.3.horizontal.decrease.circle")
                    }
                    .accessibilityLabel("Sort and view")
                    Button { showImporter = true } label: {
                        Image(systemName: "plus.circle.fill")
                    }
                    .accessibilityLabel("Import APK")
                }
            }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.apk], allowsMultipleSelection: true) { result in
                switch result {
                case .success(let urls):
                    store.enqueueImport(urls)
                case .failure(let error):
                    store.showError(error.localizedDescription)
                }
            }
            .sheet(item: $detailApp) { app in
                AppDetailView(appID: app.id) { selected in
                    detailApp = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        launchingApp = selected
                    }
                }
                .environmentObject(store)
            }
            .sheet(isPresented: $showSettings) {
                SettingsView()
                    .environmentObject(store)
            }
            .fullScreenCover(item: $launchingApp) { app in
                LaunchView(app: app)
                    .environmentObject(store)
            }
            .confirmationDialog(
                "Delete this app?",
                isPresented: Binding(
                    get: { pendingDelete != nil },
                    set: { if !$0 { pendingDelete = nil } }
                ),
                titleVisibility: .visible,
                presenting: pendingDelete
            ) { app in
                Button("Delete \(app.label)", role: .destructive) {
                    withAnimation { store.delete(app) }
                }
            } message: { _ in
                Text("The APK and its settings are removed from DroidLayer.")
            }
        }
        .tint(Theme.accent)
    }

    private var summaryBar: some View {
        HStack(spacing: 10) {
            Label("\(store.apps.count) \(store.apps.count == 1 ? "app" : "apps")", systemImage: "square.grid.2x2.fill")
            Text("·")
            Text(ByteCountFormatter.string(fromByteCount: store.totalSize, countStyle: .file))
            Spacer()
            HStack(spacing: 6) {
                Circle()
                    .fill(store.engine.isAvailable ? Theme.accent : Theme.textSecondary)
                    .frame(width: 7, height: 7)
                Text("Engine: \(store.engine.statusText)")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Theme.surfaceRaised, in: Capsule())
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(Theme.textSecondary)
        .padding(.top, 4)
    }

    private func tile(for app: InstalledApp) -> some View {
        AppTileView(
            app: app,
            image: store.icon(for: app),
            iconSize: largeTiles ? 84 : 60,
            showVersion: showVersions
        )
        .onTapGesture { launchingApp = app }
        .contextMenu {
            Button { launchingApp = app } label: {
                Label("Launch", systemImage: "play.fill")
            }
            Button { detailApp = app } label: {
                Label("Details & settings", systemImage: "info.circle")
            }
            Divider()
            Button(role: .destructive) { pendingDelete = app } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }
}

struct EmptyLibraryView: View {
    var onImport: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            ZStack {
                Circle()
                    .fill(Theme.accent.opacity(0.12))
                    .frame(width: 140, height: 140)
                Image(systemName: "shippingbox.fill")
                    .font(.system(size: 54, weight: .semibold))
                    .foregroundStyle(Theme.accentGradient)
            }
            Text("Your library is empty")
                .font(.title2.bold())
                .foregroundStyle(Theme.textPrimary)
            Text("Import an APK from Files, or share one to DroidLayer from another app.")
                .font(.subheadline)
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
            Button(action: onImport) {
                Label("Import APK", systemImage: "plus")
            }
            .buttonStyle(AccentButtonStyle())
            .frame(maxWidth: 260)
            .padding(.top, 6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct ImportBannerView: View {
    let banner: ImportBanner

    var body: some View {
        HStack(spacing: 12) {
            switch banner.kind {
            case .working:
                ProgressView().tint(Theme.accent)
            case .success:
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.accent)
            case .failure:
                Image(systemName: "xmark.octagon.fill").foregroundStyle(Theme.danger)
            }
            Text(banner.message)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(3)
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(Theme.surfaceRaised, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Theme.stroke, lineWidth: 1))
        .shadow(color: .black.opacity(0.4), radius: 16, y: 8)
    }
}
