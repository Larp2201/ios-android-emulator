import SwiftUI

/// Full-screen boot screen shown when an app is launched.
struct LaunchView: View {
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.dismiss) private var dismiss

    let app: InstalledApp

    private enum Phase: Equatable {
        case starting
        case failed(String)
    }

    @State private var phase: Phase = .starting
    @State private var pulse = false

    init(app: InstalledApp) {
        self.app = app
    }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            RadialGradient(
                colors: [Theme.accent.opacity(0.16), .clear],
                center: .center,
                startRadius: 10,
                endRadius: 360
            )
            .ignoresSafeArea()

            VStack(spacing: 22) {
                ZStack {
                    Circle()
                        .stroke(Theme.accentGradient, lineWidth: 2)
                        .frame(width: 176, height: 176)
                        .scaleEffect(pulse ? 1.15 : 0.9)
                        .opacity(phase == .starting ? (pulse ? 0 : 0.9) : 0)
                    AppIconView(app: app, image: store.icon(for: app), size: 124)
                        .shadow(color: Theme.accent.opacity(0.3), radius: 24, y: 10)
                }

                Text(app.label)
                    .font(.title.bold())
                    .foregroundStyle(Theme.textPrimary)
                    .multilineTextAlignment(.center)

                switch phase {
                case .starting:
                    HStack(spacing: 10) {
                        ProgressView().tint(Theme.accent)
                        Text("Starting Android runtime…")
                            .foregroundStyle(Theme.textSecondary)
                    }
                case .failed(let message):
                    VStack(spacing: 14) {
                        Text("Can't launch yet")
                            .font(.headline)
                            .foregroundStyle(Theme.textPrimary)
                        Text(message)
                            .font(.subheadline)
                            .foregroundStyle(Theme.textSecondary)
                            .multilineTextAlignment(.center)
                        Button("Back to library") { dismiss() }
                            .buttonStyle(AccentButtonStyle())
                            .frame(maxWidth: 280)
                            .padding(.top, 6)
                    }
                    .transition(.opacity)
                }
            }
            .padding(32)
        }
        .statusBarHidden()
        .onAppear {
            withAnimation(.easeOut(duration: 1.4).repeatForever(autoreverses: false)) {
                pulse = true
            }
        }
        .task {
            store.markLaunched(app.id)
            try? await Task.sleep(nanoseconds: 900_000_000)
            let settings = store.apps.first(where: { $0.id == app.id })?.settings ?? app.settings
            do {
                try store.engine.launch(app: app, apkURL: store.apkURL(for: app), settings: settings)
            } catch {
                withAnimation(.easeInOut(duration: 0.3)) {
                    phase = .failed(error.localizedDescription)
                }
            }
        }
    }
}
