import SwiftUI

// Shared look for the Mac app: roomy buttons, glass cards and a soft glow behind everything.

struct FolioButtonStyle: ButtonStyle {
    var prominent = false
    var tint: Color = Color.gold
    func makeBody(configuration: Configuration) -> some View {
        FolioButtonBody(configuration: configuration, prominent: prominent, tint: tint)
    }
}

private struct FolioButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let prominent: Bool
    let tint: Color
    @Environment(\.isEnabled) private var enabled
    @State private var hover = false

    private var fill: Color {
        if prominent { return hover ? tint.opacity(0.9) : tint }
        return Color.white.opacity(configuration.isPressed ? 0.18 : (hover ? 0.13 : 0.08))
    }

    var body: some View {
        let destructive = configuration.role == .destructive
        configuration.label
            .font(.system(size: 14, weight: .medium))
            .lineLimit(1)
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .foregroundStyle(prominent ? Color.black.opacity(0.88) : (destructive ? Color.red : Color.primary))
            .background(fill, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(Color.white.opacity(prominent ? 0 : 0.13), lineWidth: 1))
            .shadow(color: Color.black.opacity(prominent ? 0.25 : 0), radius: 4, y: 2)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(enabled ? 1 : 0.4)
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .onHover { hover = $0 }
            .animation(.easeOut(duration: 0.12), value: hover)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == FolioButtonStyle {
    static var folio: FolioButtonStyle { FolioButtonStyle() }
    static var folioProminent: FolioButtonStyle { FolioButtonStyle(prominent: true) }
}

/// A square icon button with a comfortable click target.
struct IconBtn: View {
    let systemName: String
    var help: String = ""
    var tint: Color = Color.primary
    var size: CGFloat = 34
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: size, height: size)
                .background(Color.white.opacity(hover ? 0.15 : 0.06), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(help)
        .onHover { hover = $0 }
    }
}

extension View {
    /// Translucent card with a light edge, like the glass cards on Android.
    func glassCard(_ corner: CGFloat = 14) -> some View {
        self
            .background(
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .fill(LinearGradient(colors: [Color.white.opacity(0.10), Color.white.opacity(0.035)], startPoint: .top, endPoint: .bottom))
            )
            .overlay(
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .strokeBorder(LinearGradient(colors: [Color.white.opacity(0.30), Color.white.opacity(0.05), Color.gold.opacity(0.18)],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.22), radius: 8, y: 3)
    }
}

struct AmbientBackground: View {
    var body: some View {
        ZStack {
            Color.graphite
            RadialGradient(colors: [Color.gold.opacity(0.13), Color.clear], center: .topTrailing, startRadius: 0, endRadius: 560)
            RadialGradient(colors: [Color(red: 0.36, green: 0.49, blue: 0.69).opacity(0.10), Color.clear], center: .bottomLeading, startRadius: 0, endRadius: 600)
        }
        .ignoresSafeArea()
    }
}

let ratingTints: [Color] = [Color(red: 0.85, green: 0.35, blue: 0.33), Color.orange, Color.gold, Color(red: 0.35, green: 0.70, blue: 0.40)]
