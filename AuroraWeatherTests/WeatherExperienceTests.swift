import Foundation
import SwiftUI
import Testing
import UIKit
@testable import AuroraWeather

@MainActor
struct WeatherExperienceTests {
    @Test("保存済み天気の取得日時は地点の年・月・日を含む")
    func fetchedAtLabelIncludesLocalCalendarDate() throws {
        // UTCでは前年の12月31日、東京では翌年の1月1日になる取得時刻。
        let date = try #require(ISO8601DateFormatter().date(from: "2025-12-31T15:05:00Z"))
        let tokyo = try #require(TimeZone(identifier: "Asia/Tokyo"))
        let utc = try #require(TimeZone(identifier: "UTC"))
        let locale = Locale(identifier: "ja_JP")

        let tokyoLabel = OfflineBanner.fetchedAtLabel(date, timeZone: tokyo, locale: locale)
        let utcLabel = OfflineBanner.fetchedAtLabel(date, timeZone: utc, locale: locale)

        #expect(tokyoLabel.contains("2026年1月1日"))
        #expect(tokyoLabel.contains("0:05"))
        #expect(utcLabel.contains("2025年12月31日"))
        #expect(utcLabel.contains("15:05"))
        #expect(tokyoLabel != utcLabel)
    }

    @Test("英語の取得日時も端末ではなく地点のタイムゾーンで日付を表示する")
    func fetchedAtLabelUsesPlaceTimeZoneInEnglish() throws {
        // UTCでは1月1日、ロサンゼルスではまだ前年の12月31日。
        let date = try #require(ISO8601DateFormatter().date(from: "2026-01-01T00:05:00Z"))
        let losAngeles = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let utc = try #require(TimeZone(identifier: "UTC"))
        let locale = Locale(identifier: "en_US")

        let localLabel = OfflineBanner.fetchedAtLabel(date, timeZone: losAngeles, locale: locale)
        let utcLabel = OfflineBanner.fetchedAtLabel(date, timeZone: utc, locale: locale)

        #expect(localLabel.contains("Dec 31, 2025"))
        #expect(localLabel.contains("4:05"))
        #expect(localLabel.contains("PM"))
        #expect(utcLabel.contains("Jan 1, 2026"))
        #expect(utcLabel.contains("12:05"))
        #expect(utcLabel.contains("AM"))
        #expect(localLabel != utcLabel)
    }

    /// SORADAMA_RENDER_EXPERIENCE に出力フォルダを指定したときだけ描画する。
    /// 日英は xcodebuild の -testLanguage / -testRegion で別々に実行する。
    /// 保存データや通信に触れず、実際のコンポーネントに固定の表示値を渡す。
    /// これは静止画のレイアウト確認用で、スクロール・再試行の操作検証ではない。
    @Test("初期コレクションと取得失敗の表示を描画する（指定時のみ）")
    func renderWeatherExperience() async throws {
        guard let folder = ProcessInfo.processInfo.environment["SORADAMA_RENDER_EXPERIENCE"],
              !folder.isEmpty else { return }

        let directory = URL(fileURLWithPath: folder, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let language = Locale.current.language.languageCode?.identifier ?? "xx"
        let fetchedAt = try #require(ISO8601DateFormatter().date(from: "2026-10-16T14:05:00Z"))
        let timeZone = try #require(TimeZone(identifier: "Asia/Tokyo"))
        let message = URLError(.notConnectedToInternet).soradamaMessage
        let orb = DailyOrb(
            dateKey: "2026-10-17", kind: .partlyCloudy, tempMax: 20, tempMin: 14,
            humidity: 60, precipProbability: 20, placeName: "", timeOfDay: .day
        )

        for dynamicTypeSize in [DynamicTypeSize.large, .accessibility5] {
            let textSize = dynamicTypeSize == .large ? "standard" : "ax5"
            let prefix = "\(language)-\(textSize)"

            for isLoading in [false, true] {
                let phase = isLoading ? "retrying" : "ready"
                try await write(
                    ScrollView {
                        OfflineBanner(
                            fetchedAt: fetchedAt, timeZone: timeZone,
                            message: message, isLoading: isLoading, retry: {}
                        )
                    }
                    .frame(height: 804),
                    dynamicTypeSize: dynamicTypeSize,
                    captureAllScrollPages: dynamicTypeSize == .accessibility5,
                    to: directory.appendingPathComponent("\(prefix)-saved-weather-\(phase).png")
                )
                try await write(
                    ErrorStateView(message: message, isLoading: isLoading, retry: {})
                        .frame(height: 760),
                    dynamicTypeSize: dynamicTypeSize,
                    captureScrolled: dynamicTypeSize == .accessibility5,
                    to: directory.appendingPathComponent("\(prefix)-no-cache-\(phase).png")
                )
            }

            for orbCount in [0, 1, 3] {
                try await write(
                    ScrollView {
                        OrbRecordingGuide(orbCount: orbCount, returnToWeather: {})
                    }
                    .frame(height: 804),
                    dynamicTypeSize: dynamicTypeSize,
                    captureAllScrollPages: orbCount == 0 && dynamicTypeSize == .accessibility5,
                    to: directory.appendingPathComponent("\(prefix)-guide-\(orbCount).png")
                )
            }

            for recordedCount in [1, 30] {
                let phase = recordedCount == 1 ? "first" : "resumed"
                try await write(
                    ScrollView {
                        TodayOrbCard(
                            orb: orb, streak: 1, recordedCount: recordedCount,
                            isExpanded: true, action: {}
                        )
                    }
                    .frame(height: 804),
                    dynamicTypeSize: dynamicTypeSize,
                    captureAllScrollPages: dynamicTypeSize == .accessibility5,
                    to: directory.appendingPathComponent("\(prefix)-today-orb-\(phase).png")
                )
            }
        }
    }

    /// 実画面と同じ UIHostingController + drawHierarchy で素材を描画する。
    /// ウィンドウは実寸に固定し、長い初回ガイドは重なりのある分割画像で全文を確認する。
    private func write(
        _ content: some View,
        dynamicTypeSize: DynamicTypeSize,
        captureScrolled: Bool = false,
        captureAllScrollPages: Bool = false,
        to output: URL
    ) async throws {
        let width: CGFloat = 390
        let root = VStack(spacing: 0) {
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
        }
        .frame(width: width, height: 844, alignment: .top)
        .environment(\.dynamicTypeSize, dynamicTypeSize)
        .transaction { $0.disablesAnimations = true }
        .environment(\.locale, Locale.current)
        .preferredColorScheme(.dark)

        let host = UIHostingController(rootView: root)
        host.view.backgroundColor = UIColor(red: 0.06, green: 0.08, blue: 0.18, alpha: 1)
        let bounds = CGRect(x: 0, y: 0, width: width, height: 844)
        let window = UIWindow(frame: bounds)
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()

        try await Task.sleep(for: .milliseconds(300))

        try capture(host.view, bounds: bounds, to: output)

        if captureScrolled || captureAllScrollPages {
            let scrollView = try #require(firstScrollView(in: host.view))
            let minimumOffset = -scrollView.adjustedContentInset.top
            let maximumOffset = scrollView.contentSize.height - scrollView.bounds.height
                + scrollView.adjustedContentInset.bottom
            // エラー画面は下端到達を必須とする。外側ScrollViewは全体が収まれば初期画像で完結する。
            if captureScrolled {
                try #require(maximumOffset > minimumOffset + 1)
            } else if maximumOffset <= minimumOffset + 1 {
                return
            }
            var offsets: [CGFloat] = []
            if captureAllScrollPages {
                let step = scrollView.bounds.height * 0.8
                try #require(step.isFinite && step > 0)
                var next = minimumOffset + step
                while next < maximumOffset - 1 {
                    offsets.append(next)
                    next += step
                }
            }
            offsets.append(maximumOffset)

            for (index, offset) in offsets.enumerated() {
                scrollView.setContentOffset(
                    CGPoint(x: scrollView.contentOffset.x, y: offset), animated: false
                )
                host.view.layoutIfNeeded()
                try await Task.sleep(for: .milliseconds(100))
                #expect(abs(scrollView.contentOffset.y - offset) < 1)
                let suffix: String
                if captureAllScrollPages {
                    suffix = "page\(index + 2)" + (index == offsets.count - 1 ? "-bottom" : "")
                } else {
                    suffix = "scrolled"
                }
                let scrolledOutput = output.deletingLastPathComponent().appendingPathComponent(
                    "\(output.deletingPathExtension().lastPathComponent)-\(suffix).png"
                )
                try capture(host.view, bounds: bounds, to: scrolledOutput)
            }
        }
    }

    /// UIKit の公開階層だけをたどる。SwiftUI内部の型名や非公開APIには依存しない。
    private func firstScrollView(in view: UIView) -> UIScrollView? {
        if let scrollView = view as? UIScrollView { return scrollView }
        for subview in view.subviews {
            if let scrollView = firstScrollView(in: subview) { return scrollView }
        }
        return nil
    }

    private func capture(_ view: UIView, bounds: CGRect, to output: URL) throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.opaque = true
        var didDraw = false
        let image = UIGraphicsImageRenderer(bounds: bounds, format: format).image { _ in
            didDraw = view.drawHierarchy(in: bounds, afterScreenUpdates: true)
        }
        try #require(didDraw)
        let data = try #require(image.pngData())
        try data.write(to: output)
    }
}
