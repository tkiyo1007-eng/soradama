import SwiftUI
import WidgetKit

enum CommuteWidgetDiscovery {
    static let dismissedKey = "soradama.commuteWidgetGuide.dismissed"

    static func matches(kind: String, family: WidgetFamily) -> Bool {
        kind == "AuroraWeatherWidget" && family == .systemMedium
    }

    static func shouldShow(installed: Bool?, dismissed: Bool) -> Bool {
        installed == false && !dismissed
    }

    // iOS 17でも利用できるAPI。確認失敗時は未設置とみなさない。
    static func installationState() async -> Bool? {
        await withCheckedContinuation { continuation in
            WidgetCenter.shared.getCurrentConfigurations { result in
                let widgets = try? result.get()
                continuation.resume(returning: widgets?.contains { matches(kind: $0.kind, family: $0.family) })
            }
        }
    }
}

struct CommuteWidgetHint: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @AppStorage private var dismissed: Bool
    @State private var installed: Bool?
    private let isolated: Bool
    private let open: () -> Void

    init(defaults: UserDefaults, isolated: Bool, open: @escaping () -> Void) {
        _dismissed = AppStorage(wrappedValue: false, CommuteWidgetDiscovery.dismissedKey, store: defaults)
        self.isolated = isolated
        self.open = open
    }

    var body: some View {
        VStack(spacing: 0) {
            if CommuteWidgetDiscovery.shouldShow(installed: installed, dismissed: dismissed) {
                HStack(spacing: 0) {
                    Button {
                        dismissed = true
                        open()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "rectangle.split.3x1")
                                .accessibilityHidden(true)
                            Text("朝と帰りの予報をホーム画面に")
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                            Image(systemName: "chevron.right")
                                .font(.caption2.weight(.bold))
                                .accessibilityHidden(true)
                        }
                        .padding(.leading, 14)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .accessibilityHint("ウィジェットの見本と追加方法を開きます")
                    .accessibilityIdentifier("weather.widgetGuide.open")

                    Button {
                        dismissed = true
                    } label: {
                        Image(systemName: "xmark")
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("ウィジェットの案内を閉じる")
                    .accessibilityIdentifier("weather.widgetGuide.dismiss")
                }
                .font(.footnote.weight(.medium))
                .buttonStyle(SkyPress())
                .foregroundStyle(.white)
                .background(DaylightPalette.ink.opacity(opaque ? 1 : 0.8), in: RoundedRectangle(cornerRadius: 15))
                .padding(.top, 5)
            }
        }
        .task(id: scenePhase) {
            // 復帰のたびに確認。前の確認が遅れて返っても反映しない。
            installed = nil
            guard scenePhase == .active, !dismissed else { return }
            let result = isolated ? false : await CommuteWidgetDiscovery.installationState()
            guard !Task.isCancelled else { return }
            installed = result
        }
    }
}
