import Testing
@testable import AuroraWeather

struct CitySelectionProgressTests {
    @Test func progressBelongsOnlyToTheTappedRow() throws {
        var progress = CitySelectionProgress()
        let rows: [CitySelectionProgress.Row] = [.currentLocation, .searchResult(12), .savedCity("QA")]
        for row in rows {
            let started = progress.begin(row)
            let request = try #require(started)
            #expect(rows.filter { $0 == progress.row } == [row])
            let duplicate = progress.begin(.currentLocation)
            #expect(duplicate == nil)
            let finished = progress.finish(request)
            #expect(finished)
            #expect(progress.row == nil)
        }
    }

    @Test func lateCompletionAfterReopeningCannotFinishANewSelection() throws {
        var progress = CitySelectionProgress()
        let row = CitySelectionProgress.Row.savedCity("QA")
        let started = progress.begin(row)
        let previous = try #require(started)
        progress = CitySelectionProgress()
        let restarted = progress.begin(row)
        let retry = try #require(restarted)
        let lateCompletion = progress.finish(previous)
        #expect(!lateCompletion)
        #expect(progress.row == row)
        let finished = progress.finish(retry)
        #expect(finished)
    }
}
