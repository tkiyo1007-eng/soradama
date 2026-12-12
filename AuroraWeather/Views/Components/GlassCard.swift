import SwiftUI

/// 「そらだま」ブランドのカード。
/// Apple 純正「天気」アプリの均一な白フチ磨りガラスとは異なり、
/// 空色から藍色へ移る細い縁取りと、文字が沈まない濃紺の地を使う。
struct GlassCard<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// String ではなく LocalizedStringKey で受ける。
    /// String だと呼び出し側のリテラルが翻訳対象として拾われず、
    /// 英語版でもカード見出しだけ日本語のまま残ってしまう。
    var title: LocalizedStringKey?
    var systemImage: String?
    @ViewBuilder var content: Content

    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 21, style: .continuous)
        let solid = opaque || contrast == .increased
        VStack(alignment: .leading, spacing: 13) {
            if let title {
                HStack(spacing: 7) {
                    if let systemImage, !dynamicTypeSize.isAccessibilitySize {
                        Image(systemName: systemImage)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Color(red: 0.53, green: 0.89, blue: 1))
                            .accessibilityHidden(true)
                    }
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .kerning(dynamicTypeSize.isAccessibilitySize ? 0 : 0.35)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                }
                .foregroundStyle(Color(red: 0.87, green: 0.95, blue: 1))
            }
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            // Bounded indigo ink keeps white values readable over pale snow.
            // A single fill replaces the per-card live backdrop filter.
            shape.fill(LinearGradient(colors: [
                Color(red: 0.076, green: 0.204, blue: 0.32),
                Color(red: 0.083, green: 0.125, blue: 0.257)
            ], startPoint: .topLeading, endPoint: .bottomTrailing))
            .opacity(solid ? 1 : 0.92)
        }
        .overlay {
            shape.strokeBorder(LinearGradient(colors: [
                Color(red: 0.40, green: 0.82, blue: 0.98).opacity(0.68),
                Color.indigo.opacity(0.16), Color.indigo.opacity(0.53)
            ], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: solid ? 1.2 : 0.8)
        }
    }
}

#Preview {
    ZStack {
        LinearGradient(colors: [.blue, .cyan], startPoint: .top, endPoint: .bottom)
            .ignoresSafeArea()
        GlassCard(title: "時間ごとの予報", systemImage: "clock") {
            Text("コンテンツ")
                .foregroundStyle(.white)
        }
        .padding()
    }
}
