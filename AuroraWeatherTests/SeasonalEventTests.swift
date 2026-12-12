import Testing
import Foundation
@testable import AuroraWeather

struct SeasonalEventTests {
    @Test("秋の写真風背景は対応する天気と時間帯だけに適用する")
    func novemberPhotoBackgroundSelection() {
        func orb(_ kind: WeatherKind, _ time: TimeOfDay, date: String = "2026-11-03", hemisphere: Hemisphere = .northern, milestone: Bool = false) -> DailyOrb {
            DailyOrb(dateKey: date, kind: kind, tempMax: 20, tempMin: 10, humidity: 50,
                     precipProbability: nil, placeName: "", isMilestone: milestone,
                     timeOfDay: time, hemisphere: hemisphere)
        }
        #expect(NovemberSkyBackground.artwork(for: orb(.rain, .day), enabled: true) == "AutumnRainSky")
        #expect(NovemberSkyBackground.artwork(for: orb(.clear, .night), enabled: true) == "AutumnNightSky")
        #expect(NovemberSkyBackground.artwork(for: orb(.rain, .night), enabled: true) == "AutumnRainNightSky")
        #expect(NovemberSkyBackground.artwork(for: orb(.cloudy, .day), enabled: true) == "AutumnCloudSky")
        #expect(NovemberSkyBackground.artwork(for: orb(.cloudy, .night), enabled: true) == nil)
        #expect(NovemberSkyBackground.artwork(for: orb(.snow, .day), enabled: true) == nil)
        #expect(NovemberSkyBackground.artwork(for: orb(.rain, .day), enabled: false) == nil)
        #expect(NovemberSkyBackground.artwork(for: orb(.rain, .day, date: "2026-10-31"), enabled: true) == nil)
        #expect(NovemberSkyBackground.artwork(for: orb(.rain, .day, hemisphere: .southern), enabled: true) == nil)
        #expect(NovemberSkyBackground.artwork(for: orb(.rain, .day, milestone: true), enabled: true) == nil)
    }
    private func calendar(_ identifier: String, kind: Calendar.Identifier = .gregorian) -> Calendar {
        var calendar = Calendar(identifier: kind)
        calendar.timeZone = TimeZone(identifier: identifier)!
        return calendar
    }

    /// 指定タイムゾーンでの壁時計の時刻を Date にする。
    private func date(_ text: String, in identifier: String) -> Date {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: identifier)
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.date(from: text)!
    }

    @Test("9月30日と10月1日の境界", arguments: ["Asia/Tokyo", "America/Los_Angeles", "UTC"])
    func startBoundary(zone: String) {
        let calendar = calendar(zone)
        #expect(SeasonalEvent.active(at: date("2026-09-30 23:59:59", in: zone), calendar: calendar) == nil)
        #expect(SeasonalEvent.active(at: date("2026-10-01 00:00:00", in: zone), calendar: calendar) == .halloween2026)
    }

    @Test("10月31日と11月1日の境界", arguments: ["Asia/Tokyo", "America/Los_Angeles", "UTC"])
    func endBoundary(zone: String) {
        let calendar = calendar(zone)
        #expect(SeasonalEvent.active(at: date("2026-10-31 23:59:59", in: zone), calendar: calendar) == .halloween2026)
        #expect(SeasonalEvent.active(at: date("2026-11-01 00:00:00", in: zone), calendar: calendar) == nil)
    }

    @Test("年の指定があり、他の年の10月には開催しない")
    func otherYearsAreInactive() {
        let calendar = calendar("Asia/Tokyo")
        for year in [2025, 2027, 2030] {
            #expect(SeasonalEvent.active(at: date("\(year)-10-15 12:00:00", in: "Asia/Tokyo"), calendar: calendar) == nil)
        }
        #expect(SeasonalEvent.active(at: date("2026-10-15 12:00:00", in: "Asia/Tokyo"), calendar: calendar) == .halloween2026)
    }

    @Test("同じ瞬間でも端末のタイムゾーンの日付で判定する")
    func timeZoneBoundary() {
        // 東京の10月1日0:30 = UTCの9月30日15:30
        let start = date("2026-10-01 00:30:00", in: "Asia/Tokyo")
        #expect(SeasonalEvent.active(at: start, calendar: calendar("Asia/Tokyo")) == .halloween2026)
        #expect(SeasonalEvent.active(at: start, calendar: calendar("UTC")) == nil)
        #expect(SeasonalEvent.active(at: start, calendar: calendar("America/Los_Angeles")) == nil)

        // UTCの11月1日2:00 = ロサンゼルスの10月31日19:00
        let end = date("2026-11-01 02:00:00", in: "UTC")
        #expect(SeasonalEvent.active(at: end, calendar: calendar("UTC")) == nil)
        #expect(SeasonalEvent.active(at: end, calendar: calendar("Asia/Tokyo")) == nil)
        #expect(SeasonalEvent.active(at: end, calendar: calendar("America/Los_Angeles")) == .halloween2026)
    }

    @Test("和暦・仏暦の端末でもグレゴリオ暦の日付で判定する")
    func nonGregorianDeviceCalendar() {
        for kind in [Calendar.Identifier.japanese, .buddhist] {
            let calendar = calendar("Asia/Tokyo", kind: kind)
            #expect(SeasonalEvent.active(at: date("2026-10-15 12:00:00", in: "Asia/Tokyo"), calendar: calendar) == .halloween2026)
            #expect(SeasonalEvent.active(at: date("2026-11-01 00:00:00", in: "Asia/Tokyo"), calendar: calendar) == nil)
            #expect(SeasonalEvent.dayKey(for: date("2026-10-15 12:00:00", in: "Asia/Tokyo"), calendar: calendar) == "2026-10-15")
        }
    }

    @Test("飾りは開催中の今日の玉だけ。ずかんの見本や過去の記録には付けない")
    func onlyTodaysOrbIsDecorated() {
        let calendar = calendar("Asia/Tokyo")
        let now = date("2026-10-20 09:00:00", in: "Asia/Tokyo")
        #expect(SeasonalEvent.decoratesOrb(dateKey: "2026-10-20", at: now, calendar: calendar))
        // 空玉ずかんの秋の見本は2000年10月15日のキーを使う
        #expect(!SeasonalEvent.decoratesOrb(dateKey: "2000-10-15", at: now, calendar: calendar))
        // 同じ期間中でも別の日の記録は対象外
        #expect(!SeasonalEvent.decoratesOrb(dateKey: "2026-10-05", at: now, calendar: calendar))
        #expect(!SeasonalEvent.decoratesOrb(dateKey: "2025-10-20", at: now, calendar: calendar))

        // 期間後は10月の記録も今日の記録も通常表示に戻る
        let after = date("2026-11-01 00:00:00", in: "Asia/Tokyo")
        #expect(!SeasonalEvent.decoratesOrb(dateKey: "2026-10-31", at: after, calendar: calendar))
        #expect(!SeasonalEvent.decoratesOrb(dateKey: "2026-11-01", at: after, calendar: calendar))
    }

    @Test("日付キーは空玉の保存キーと同じ形式")
    func dayKeyMatchesStoredOrbKey() {
        let now = Date()
        #expect(SeasonalEvent.dayKey(for: now) == DailyOrb.key(for: now))
        let context = SeasonalContext.live(now: now)
        #expect(context.todayKey == DailyOrb.key(for: now))
    }

    @Test("11月の演出から12月の冬ホームへ切り替わる")
    func novemberAccentBoundaries() {
        let zone = "Asia/Tokyo"
        let cal = calendar(zone)
        func context(_ stamp: String) -> SeasonalContext {
            SeasonalContext.live(now: date(stamp, in: zone), calendar: cal)
        }
        #expect(!context("2026-10-31 23:59:59").isNovemberAccent)
        #expect(context("2026-11-01 00:00:00").isNovemberAccent)
        #expect(context("2026-11-30 23:59:59").isNovemberAccent)
        #expect(!context("2026-12-01 00:00:00").isNovemberAccent)
        #expect(context("2026-12-01 00:00:00").isWinterHome)
    }

    @Test("画面用の状態は既定で開催なし")
    func defaultContextIsInactive() {
        let orb = DailyOrb(
            dateKey: DailyOrb.key(for: Date()),
            kind: .clear, tempMax: 20, tempMin: 10, humidity: 50,
            precipProbability: nil, placeName: ""
        )
        #expect(!SeasonalContext.none.decorates(orb))
        #expect(!SeasonalContext.none.isHalloween)

        let calendar = calendar("Asia/Tokyo")
        let during = SeasonalContext.live(now: date("2026-10-10 08:00:00", in: "Asia/Tokyo"), calendar: calendar)
        #expect(during.isHalloween)
        #expect(during.todayKey == "2026-10-10")
        let after = SeasonalContext.live(now: date("2026-11-01 08:00:00", in: "Asia/Tokyo"), calendar: calendar)
        #expect(!after.isHalloween)
    }

    @Test("詳細を開いたまま日付が変わると、共有画像の再生成キーが変わる")
    func shareImageKeyFollowsDayChange() {
        let calendar = calendar("Asia/Tokyo")
        func orb(_ key: String) -> DailyOrb {
            DailyOrb(dateKey: key, kind: .clear, tempMax: 20, tempMin: 10, humidity: 50,
                     precipProbability: nil, placeName: "")
        }
        func context(_ text: String) -> SeasonalContext {
            .live(now: date(text, in: "Asia/Tokyo"), calendar: calendar)
        }

        // 10月31日の玉: 当日は飾り付き、11月1日0時に期間が終わると飾りなし
        let lastDay = orb("2026-10-31")
        let before = OrbShareImageKey(orb: lastDay, seasonal: context("2026-10-31 23:59:59"))
        let after = OrbShareImageKey(orb: lastDay, seasonal: context("2026-11-01 00:00:00"))
        #expect(before.decoration == .halloween2026)
        #expect(after.decoration == nil)
        #expect(before != after)

        // 期間中の通常の日付変更: 前日の玉は「今日の玉」でなくなり飾りが外れる
        let fifth = orb("2026-10-05")
        #expect(OrbShareImageKey(orb: fifth, seasonal: context("2026-10-05 23:59:00"))
                != OrbShareImageKey(orb: fifth, seasonal: context("2026-10-06 00:00:00")))

        // 状態が同じなら作り直さない。別の日の玉へ切り替えたときは作り直す
        let now = context("2026-10-20 09:00:00")
        #expect(OrbShareImageKey(orb: orb("2026-10-20"), seasonal: now)
                == OrbShareImageKey(orb: orb("2026-10-20"), seasonal: now))
        #expect(OrbShareImageKey(orb: orb("2026-10-20"), seasonal: now)
                != OrbShareImageKey(orb: orb("2026-10-19"), seasonal: now))

        // 11月の空の画像を適用する期間が終われば、開いている詳細の共有画像も更新する。
        let novemberOrb = orb("2026-11-15")
        #expect(OrbShareImageKey(orb: novemberOrb, seasonal: context("2026-11-30 23:59:59"))
                != OrbShareImageKey(orb: novemberOrb, seasonal: context("2026-12-01 00:00:00")))
    }

    @Test("12月は冬ホームだけを表示し、今日の空玉と共有画像に行事の飾りを付けない",
          arguments: [1, 24, 25, 26, 31])
    func winterHomeWithoutEventDecoration(day: Int) {
        let key = String(format: "2026-12-%02d", day)
        let now = date(key + " 12:00:00", in: "Asia/Tokyo")
        let cal = calendar("Asia/Tokyo")
        let context = SeasonalContext.live(now: now, calendar: cal)
        let orb = DailyOrb(dateKey: key, kind: .snow, tempMax: 5, tempMin: -1,
                           humidity: 70, precipProbability: nil, placeName: "")
        #expect(context.isWinterHome && context.event == nil)
        #expect(context.decoration(for: orb) == nil)
        #expect(OrbShareImageKey(orb: orb, seasonal: context).decoration == nil)
    }
}
