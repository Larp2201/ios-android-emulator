import SwiftUI

/// The app's real icon, or a gradient letter tile when the APK has none we can render.
struct AppIconView: View {
    let app: InstalledApp
    let image: UIImage?
    var size: CGFloat = 72

    private var corner: CGFloat { size * 0.225 }

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
            } else {
                Theme.accentGradient
                Text(String(app.label.prefix(1)).uppercased())
                    .font(.system(size: size * 0.42, weight: .heavy, design: .rounded))
                    .foregroundStyle(Theme.background)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .stroke(Color.white.opacity(0.08), lineWidth: 1)
        )
    }
}

struct AppTileView: View {
    let app: InstalledApp
    let image: UIImage?
    let iconSize: CGFloat
    let showVersion: Bool

    var body: some View {
        VStack(spacing: 10) {
            AppIconView(app: app, image: image, size: iconSize)
                .shadow(color: Theme.accent.opacity(0.18), radius: 14, y: 6)
            VStack(spacing: 3) {
                Text(app.label)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                if showVersion {
                    Text(app.versionText)
                        .font(.caption2)
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                }
            }
        }
        .padding(.vertical, 16)
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(alignment: .topTrailing) {
            if !app.isARMCompatible {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(Theme.danger)
                    .padding(10)
            }
        }
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(Theme.stroke, lineWidth: 1))
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}
