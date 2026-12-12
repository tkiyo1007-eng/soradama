import XCTest
import UIKit
import SwiftUI
@testable import AuroraWeather

@MainActor final class MonthSummaryImageTests: XCTestCase {
    func testShareImageRendersSyntheticMonth() throws {
        let kinds: [WeatherKind] = [.clear, .partlyCloudy, .cloudy, .rain]
        let orbs = (1...28).map { day in
            DailyOrb(dateKey: String(format: "2026-10-%02d", day),
                     kind: kinds[(day - 1) % kinds.count], tempMax: 22, tempMin: 12,
                     humidity: 60, precipProbability: 30, placeName: "Sample", isMilestone: [7, 14, 28].contains(day))
        }
        let month = try XCTUnwrap(orbs.first?.date)
        let summary = MonthSummary(month: month, orbCount: orbs.count, sunnyDays: 14,
                                   rainyDays: 7, hottest: orbs.first, coldest: orbs.first,
                                   milestoneCount: 3, kindCounts: [:])
        for language in ["ja_JP", "en_US"] {
          for size in [DynamicTypeSize.large, .accessibility5] {
            let image = try XCTUnwrap(MonthSummaryView(summary: summary, orbs: orbs)
                .renderShareImage(locale: Locale(identifier: language), dynamicTypeSize: size))
            XCTAssertEqual(image.size.width, 360, accuracy: 1)
            XCTAssertGreaterThan(image.size.height, 100)
            let attachment = XCTAttachment(image: image)
            attachment.name = "synthetic-month-share-\(language)-\(size)"
            attachment.lifetime = .keepAlways
            add(attachment)
          }
        }
    }

    func testFirstSnowCardUsesRecordedDay() throws {
        let snow = DailyOrb(dateKey: "2026-12-03", kind: .snow, tempMax: 3, tempMin: -2,
                            humidity: 80, precipProbability: 85, placeName: "QA")
        let store = OrbStore(qaLegacyOrb: snow)
        let day = try XCTUnwrap(snow.date)
        let summary = try XCTUnwrap(store.summary(forMonthOf: day))
        XCTAssertEqual(summary.highlight, .firstSnow(day))
        let card = MonthSummaryView(summary: summary, orbs: [snow], isolatedUnits: .celsius)
        for language in ["ja_JP", "en_US"] {
            let image = try XCTUnwrap(card.renderShareImage(locale: Locale(identifier: language),
                                                            dynamicTypeSize: .accessibility5))
            XCTAssertEqual(image.size.width, 360, accuracy: 1)
            let shot = XCTAttachment(image: image)
            shot.name = "first-snow-\(language)"
            shot.lifetime = .keepAlways
            add(shot)
        }
    }

    func testMonthUsesRequestedLocale() throws {
        let date = try XCTUnwrap(DailyOrb(dateKey: "2026-10-15", kind: .clear, tempMax: 22, tempMin: 12,
                                          humidity: 60, precipProbability: 30, placeName: "Sample", isMilestone: false).date)
        XCTAssertEqual(MonthSummaryView.monthText(date, locale: Locale(identifier: "ja_JP")), "2026年10月")
        XCTAssertEqual(MonthSummaryView.monthText(date, locale: Locale(identifier: "en_US")), "October 2026")
        XCTAssertEqual(MonthSummaryView.monthTitle(date, locale: Locale(identifier: "ja_JP")), "2026年10月の空")
        XCTAssertEqual(MonthSummaryView.monthTitle(date, locale: Locale(identifier: "en_US")), "The sky over October 2026")
    }

}

@MainActor final class HumidityRenderingTests: XCTestCase {
    func testHumidityRendersZeroAndMissing() throws {
        for (name, value) in [("zero", 0.0), ("missing", Double.nan)] {
            let view = HumidityView(value: value)
                .padding()
                .background(Color(red: 0.1, green: 0.12, blue: 0.25))
            let renderer = ImageRenderer(content: view)
            renderer.proposedSize = ProposedViewSize(width: 200, height: nil)
            renderer.scale = 2
            let image = try XCTUnwrap(renderer.uiImage)
            let attachment = XCTAttachment(image: image)
            attachment.name = "synthetic-humidity-\(name)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }
}

@MainActor final class UVRenderingTests: XCTestCase {
    func testUVRendersZeroAndMissing() throws {
        for (name, value) in [("zero", Optional(0.0)), ("missing", nil)] {
            let view = UVGaugeView(value: value)
                .padding()
                .background(Color(red: 0.1, green: 0.12, blue: 0.25))
            let renderer = ImageRenderer(content: view)
            renderer.proposedSize = ProposedViewSize(width: 200, height: nil)
            renderer.scale = 2
            let attachment = XCTAttachment(image: try XCTUnwrap(renderer.uiImage))
            attachment.name = "synthetic-uv-\(name)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }
}

@MainActor final class SunArcRenderingTests: XCTestCase {
    func testSunTimesRenderAtStandardAndLargestText() throws {
        let sunrise = Date(timeIntervalSince1970: 1_783_444_800)
        let sunset = sunrise.addingTimeInterval(12 * 3_600)
        let zone = try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo"))
        for size in [DynamicTypeSize.large, .accessibility5] {
            let view = SunArcView(sunrise: sunrise, sunset: sunset, now: sunrise, timeZone: zone)
                .environment(\.dynamicTypeSize, size)
                .padding()
                .background(Color(red: 0.1, green: 0.12, blue: 0.25))
            let renderer = ImageRenderer(content: view)
            renderer.proposedSize = ProposedViewSize(width: 200, height: nil)
            renderer.scale = 2
            let attachment = XCTAttachment(image: try XCTUnwrap(renderer.uiImage))
            attachment.name = "synthetic-sun-times-\(size)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        let unusual = SunArcView(sunrise: sunset, sunset: sunrise, now: sunrise, timeZone: zone)
            .padding().background(Color(red: 0.1, green: 0.12, blue: 0.25))
        let unusualRenderer = ImageRenderer(content: unusual)
        unusualRenderer.proposedSize = ProposedViewSize(width: 200, height: nil)
        unusualRenderer.scale = 2
        let unusualShot = XCTAttachment(image: try XCTUnwrap(unusualRenderer.uiImage))
        unusualShot.name = "synthetic-sun-reversed-times"
        unusualShot.lifetime = .keepAlways
        add(unusualShot)
        for language in ["ja_JP", "en_US"] {
            for size in [DynamicTypeSize.large, .accessibility5] {
                let staleView = SunArcView(sunrise: sunrise, sunset: sunset, now: sunrise.addingTimeInterval(86_400), timeZone: zone)
                    .environment(\.locale, Locale(identifier: language))
                    .environment(\.dynamicTypeSize, size)
                    .padding().background(Color(red: 0.1, green: 0.12, blue: 0.25))
                let staleRenderer = ImageRenderer(content: staleView)
                staleRenderer.proposedSize = ProposedViewSize(width: 200, height: nil)
                staleRenderer.scale = 2
                let staleShot = XCTAttachment(image: try XCTUnwrap(staleRenderer.uiImage))
                staleShot.name = "synthetic-sun-previous-\(language)-\(size)"
                staleShot.lifetime = .keepAlways
                add(staleShot)
            }
        }
    }
}

@MainActor final class OrbSingleShareRenderingTests: XCTestCase {
    func testSyntheticOrbShareIncludesForecastNote() throws {
        let orb = DailyOrb(dateKey: "2026-10-15", kind: .rain, tempMax: 18, tempMin: 9,
                           humidity: 65, precipProbability: 40, placeName: "Sample", isMilestone: false)
        for size in [DynamicTypeSize.large, .accessibility5] {
            let renderer = ImageRenderer(content: OrbCollectionView().singleOrbShareCard(orb, decoration: nil, locale: .current, novemberAccent: false)
                .environment(\.locale, .current)
                .environment(\.dynamicTypeSize, size))
            renderer.proposedSize = ProposedViewSize(width: 360, height: nil)
            renderer.scale = 2
            let image = try XCTUnwrap(renderer.uiImage)
            XCTAssertEqual(image.size.width, 360, accuracy: 1)
            let attachment = XCTAttachment(image: image)
            attachment.name = "synthetic-orb-share-forecast-note-\(size)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }
}

@MainActor final class WeatherFailureRenderingTests: XCTestCase {
    func testOfflineBannerAtStandardAndLargestText() throws {
        let dataTime = Date(timeIntervalSince1970: 1_793_500_200)
        let timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo"))
        let locale = Locale.current
        let localeID = locale.identifier
        let message = WeatherServiceError.currentTimeMismatch.soradamaMessage
            for size in [DynamicTypeSize.large, .accessibility5] {
                let banner = OfflineBanner(fetchedAt: dataTime, timeZone: timeZone, message: message, isLoading: false, retry: {})
                    .environment(\.locale, locale)
                    .environment(\.dynamicTypeSize, size)
                    .padding(16)
                    .background(Color(red: 0.07, green: 0.09, blue: 0.22))
                let bannerRenderer = ImageRenderer(content: banner)
                bannerRenderer.proposedSize = ProposedViewSize(width: 320, height: nil)
                let bannerImage = try XCTUnwrap(bannerRenderer.uiImage)
                let bannerAttachment = XCTAttachment(image: bannerImage)
                bannerAttachment.name = "synthetic-saved-weather-\(localeID)-\(size)"
                bannerAttachment.lifetime = .keepAlways
                add(bannerAttachment)

            }
    }
}
