import Testing
import WidgetKit
@testable import AuroraWeather

struct CommuteWidgetDiscoveryTests {
    @Test("「現在の天気」の中サイズだけが案内の対象")
    func matchesOnlyMediumWeather() {
        let kind = "AuroraWeatherWidget"
        #expect(CommuteWidgetDiscovery.matches(kind: kind, family: .systemMedium))
        #expect(!CommuteWidgetDiscovery.matches(kind: kind, family: .systemSmall))
        #expect(!CommuteWidgetDiscovery.matches(kind: kind, family: .accessoryRectangular))
        #expect(!CommuteWidgetDiscovery.matches(kind: TodayOrbWidgetDiscovery.widgetKind, family: .systemMedium))
    }

    @Test("未設置の確認が取れた時のみ表示し、閉じた後は案内しない")
    func showsOnlyUntilDismissed() {
        #expect(CommuteWidgetDiscovery.shouldShow(installed: false, dismissed: false))
        #expect(!CommuteWidgetDiscovery.shouldShow(installed: true, dismissed: false))
        #expect(!CommuteWidgetDiscovery.shouldShow(installed: nil, dismissed: false))
        #expect(!CommuteWidgetDiscovery.shouldShow(installed: false, dismissed: true))
        #expect(CommuteWidgetDiscovery.dismissedKey != TodayOrbWidgetDiscovery.dismissedKey)
    }
}
