import SwiftUI

/// 検索結果とマイシティに同じ都市が並んでも、押した行だけが取得中になる。
struct CitySelectionProgress {
    enum Row: Equatable {
        case currentLocation
        case searchResult(Int)
        case savedCity(String)
    }

    private(set) var row: Row?
    private var requestID: UUID?

    mutating func begin(_ row: Row) -> UUID? {
        guard self.row == nil else { return nil }
        let id = UUID()
        self.row = row
        requestID = id
        return id
    }

    mutating func finish(_ id: UUID) -> Bool {
        guard requestID == id else { return false }
        self = Self()
        return true
    }
}

/// 都市検索 + 保存地点の管理シート
struct CitySearchView: View {
    enum Purpose: Equatable {
        case browse
        case choosePrimary
    }

    @Bindable var viewModel: WeatherViewModel
    /// オンボーディングから開いた場合だけ渡される。
    /// シートを閉じただけでは呼ばず、ホーム地点が確定したときだけ呼ぶ。
    let onPrimaryPlaceSelected: (() -> Void)?
    let purpose: Purpose
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @State private var search: CitySearchModel
    private struct PlaceChoice {
        let place: SavedPlace
        let row: CitySelectionProgress.Row
    }

    @State private var selection = CitySelectionProgress()
    private var isSelecting: Bool { selection.row != nil }
    @State private var locationSelectionTask: Task<Void, Never>?
    @State private var pendingPlaceChoice: PlaceChoice?

    init(
        viewModel: WeatherViewModel,
        purpose: Purpose = .browse,
        onPrimaryPlaceSelected: (() -> Void)? = nil
    ) {
        self.viewModel = viewModel
        self.purpose = purpose
        self.onPrimaryPlaceSelected = onPrimaryPlaceSelected
        #if DEBUG
        if viewModel.isIsolatedForQA {
            if ProcessInfo.processInfo.arguments.contains("-SoradamaQASearchRetry") {
                var attempts = 0
                _search = State(initialValue: CitySearchModel(delay: 350_000_000, lookup: { query in
                    guard query == "TestCity" else { return [] }
                    attempts += 1
                    if attempts == 1 { throw URLError(.notConnectedToInternet) }
                    return [GeoPlace(id: 900001, name: "Test City", latitude: 0, longitude: 0, country: nil, admin1: nil)]
                }))
            } else {
                _search = State(initialValue: CitySearchModel(delay: 0, lookup: { _ in [] }))
            }
        } else {
            _search = State(initialValue: CitySearchModel())
        }
        #else
        _search = State(initialValue: CitySearchModel())
        #endif
    }

    var body: some View {
        NavigationStack {
            List {
                // 現在地
                Section {
                    Button {
                        chooseCurrentLocation()
                    } label: {
                        HStack {
                            Label {
                                VStack(alignment: .leading, spacing: 3) {
                                    if viewModel.primaryLocationMode == .currentLocation {
                                        Text("現在地を確認し直す")
                                    } else {
                                        Text("現在地を使う")
                                        Text("今いる場所を「自分の空」にします")
                                            .font(.footnote)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            } icon: {
                                Image(systemName: "location.fill")
                            }
                                .foregroundStyle(Color.accentColor)
                                // 大きな文字でも1行に押し込まず折り返す
                                .fixedSize(horizontal: false, vertical: true)
                                .multilineTextAlignment(.leading)
                            Spacer()
                            progressIndicator(for: .currentLocation)
                        }
                        // 行の押せる範囲を 44pt 以上にする
                        .frame(minHeight: 44)
                    }
                    .accessibilityValue(progressValue(for: .currentLocation))
                    .disabled(isSelecting)

                    if let message = viewModel.locationSelectionError {
                        Text(message)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .accessibilityLabel(message)
                    }
                }

                // 検索結果
                if !search.results.isEmpty {
                    Section("検索結果") {
                        ForEach(search.results) { result in
                            let saved = isSaved(result)
                            HStack {
                                Button {
                                    select(PlaceChoice(place: result.asSavedPlace, row: .searchResult(result.id)))
                                } label: {
                                    cityRow(result.asSavedPlace, row: .searchResult(result.id))
                                }
                                .buttonStyle(.plain)
                                .accessibilityValue(progressValue(for: .searchResult(result.id)))
                                .accessibilityIdentifier("citySearch.result.\(result.id)")

                                Button {
                                    if viewModel.save(place: result.asSavedPlace) { Haptics.success() }
                                } label: {
                                    Image(systemName: saved ? "checkmark.circle.fill" : "plus.circle")
                                        .font(.title3)
                                        .foregroundStyle(saved ? Color.green : Color.accentColor)
                                        .frame(width: 44, height: 44)
                                }
                                .buttonStyle(.borderless)
                                .disabled(saved)
                                .accessibilityLabel(saved ? Text("\(result.name)は保存済み") : Text("\(result.name)をマイシティに追加"))
                                .accessibilityIdentifier("citySearch.save.\(result.id)")
                            }
                        }
                    }
                } else if search.isSearching {
                    Section {
                        HStack {
                            Spacer()
                            ProgressView("検索中…")
                            Spacer()
                        }
                    }
                } else if search.hasFailed {
                    Section {
                        Text("都市を検索できませんでした。通信状態を確認して、もう一度お試しください。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        Button("再試行") { search.search(query) }
                    }
                } else if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Section {
                        Text("「\(query)」は見つかりませんでした。別の表記や近くの都市名でお試しください。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                if purpose == .browse && query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Section {
                        if ComparisonForecast.registered(viewModel).count >= 2 {
                            NavigationLink {
                                ForecastComparisonView(model: viewModel)
                            } label: {
                                Label("2地点を比べる", systemImage: "arrow.left.arrow.right")
                                    .frame(minHeight: 44)
                            }
                            .accessibilityIdentifier("citySearch.compare")
                        } else {
                            Label("2地点を比べる", systemImage: "arrow.left.arrow.right")
                                .foregroundStyle(.secondary)
                            Text("都市を検索し、＋でマイシティに追加すると、同じ時刻の予報を比べられます。")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                // 保存済みの地点
                if !viewModel.savedPlaces.isEmpty {
                    Section("マイシティ") {
                        ForEach(viewModel.savedPlaces) { place in
                            Button {
                                select(PlaceChoice(place: place, row: .savedCity(place.id)))
                            } label: {
                                cityRow(place, row: .savedCity(place.id))
                            }
                            .accessibilityValue(progressValue(for: .savedCity(place.id)))
                        }
                        .onDelete { offsets in
                            viewModel.removePlaces(at: offsets)
                        }
                    }
                }
                Section {
                    WeatherAttributionFooter(showsCitySource: true)
                }
            }
            .disabled(isSelecting)
            .navigationTitle("地点を選ぶ")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "都市名で検索(例: 大阪、Paris)")
            .onChange(of: query) { _, newValue in
                search.search(newValue)
            }
            .onDisappear {
                search.cancel()
                cancelLocationSelection()
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        cancelLocationSelection()
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.body.weight(.semibold))
                            // 文字のボタンだと押せる範囲が 44pt に満たず、大きな文字では切れる。
                            // シートの標準的な「×」にして、読み上げは「閉じる」のままにする
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("閉じる")
                    .accessibilityIdentifier("citySearch.close")
                }
            }
        }
        .alert("地点を保存できません", isPresented: Binding(
            get: { viewModel.savedPlacesError != nil },
            set: { if !$0 { viewModel.clearSavedPlacesError() } }
        )) {
            Button("閉じる", role: .cancel) { viewModel.clearSavedPlacesError() }
        } message: {
            if let message = viewModel.savedPlacesError { Text(message) }
        }
        .confirmationDialog(
            "この都市をどう使いますか？",
            isPresented: Binding(
                get: { pendingPlaceChoice != nil },
                set: { if !$0 { pendingPlaceChoice = nil } }
            ),
            titleVisibility: .visible,
            presenting: pendingPlaceChoice
        ) { choice in
            Button("自分の空に設定") { selectAsPrimary(choice) }
            Button("この都市の天気を見る") { selectForBrowsing(choice) }
            Button("キャンセル", role: .cancel) {}
        } message: { choice in
            Text("\(choice.place.name)を自分の空にすると、空玉・通知・ウィジェット・Apple Watchもこの都市に変わります。")
        }
    }

    private func isSaved(_ place: GeoPlace) -> Bool {
        let id = place.asSavedPlace.id
        return viewModel.savedPlaces.contains { $0.id == id }
    }

    private func cityRow(_ place: SavedPlace, row: CitySelectionProgress.Row) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(place.name)
                    .font(.body.weight(.medium))
                    .foregroundStyle(.primary)
                if !place.detail.isEmpty {
                    Text(place.detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            progressIndicator(for: row)
        }
        .contentShape(Rectangle())
    }

    @ViewBuilder private func progressIndicator(for row: CitySelectionProgress.Row) -> some View {
        if selection.row == row {
            ProgressView().accessibilityHidden(true)
        }
    }

    private func progressValue(for row: CitySelectionProgress.Row) -> Text {
        selection.row == row ? Text("取得中…") : Text(verbatim: "")
    }

    private func select(_ choice: PlaceChoice) {
        guard !isSelecting else { return }
        if purpose == .browse {
            pendingPlaceChoice = choice
        } else {
            selectAsPrimary(choice)
        }
    }

    private func selectAsPrimary(_ choice: PlaceChoice) {
        startSelection(choice.row, makesPrimary: true) {
            await viewModel.selectPrimaryCity(choice.place)
        }
    }

    private func selectForBrowsing(_ choice: PlaceChoice) {
        startSelection(choice.row, makesPrimary: false) {
            await viewModel.selectSearched(choice.place)
        }
    }

    private func chooseCurrentLocation() {
        startSelection(.currentLocation, makesPrimary: true) {
            await viewModel.useCurrentLocation()
        }
    }

    private func startSelection(_ row: CitySelectionProgress.Row, makesPrimary: Bool,
                                operation: @escaping @MainActor () async -> Bool) {
        guard let id = selection.begin(row) else { return }
        let task = Task {
            guard !Task.isCancelled else { return }
            let succeeded = await operation()
            guard selection.finish(id) else { return }
            locationSelectionTask = nil
            guard succeeded else { return }
            if makesPrimary { onPrimaryPlaceSelected?() }
            dismiss()
        }
        // 測位は閉じたら取り消す。確定した都市の予報はホーム用に取得を続ける。
        if row == .currentLocation { locationSelectionTask = task }
    }

    private func cancelLocationSelection() {
        locationSelectionTask?.cancel()
        locationSelectionTask = nil
        selection = CitySelectionProgress()
    }
}
