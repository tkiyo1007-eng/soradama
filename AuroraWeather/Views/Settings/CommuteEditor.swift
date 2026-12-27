import SwiftUI

extension CommuteTheme {
    var title: String {
        switch self {
        case .standard: String(localized: "標準")
        case .spring: String(localized: "春霞")
        case .summer: String(localized: "夏の湖")
        case .autumn: String(localized: "夕映え")
        case .winter: String(localized: "薄氷")
        }
    }
}

struct CommuteEditor: View {
    let viewModel: WeatherViewModel
    let defaults: UserDefaults?
    let showsCloseButton: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.scenePhase) private var phase
    @State private var settings: CommutePreferences
    @State private var saveFailed = false
    @State private var installed: Bool?

    init(viewModel: WeatherViewModel, defaults: UserDefaults?, showsCloseButton: Bool = false) {
        self.viewModel = viewModel
        self.defaults = defaults
        self.showsCloseButton = showsCloseButton
        _settings = State(initialValue: .load(from: defaults))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                TimelineView(.everyMinute) { time in
                    preview(at: max(Date.now, time.date))
                }
                let layout = type >= .xxLarge ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))
                layout {
                    clock("行き", key: \.first, except: settings.second, id: "first")
                    clock("commute.return", key: \.second, except: settings.first, id: "second")
                }
                VStack(alignment: .leading, spacing: 10) {
                    Text("季節の景色").font(.headline).accessibilityAddTraits(.isHeader)
                    themes
                }
                if saveFailed {
                    Text("設定を保存できませんでした。もう一度お試しください。")
                        .foregroundStyle(.orange)
                }
                Text("「自分の空」の現地時刻で、近い時刻から並びます。変更は次の更新で中サイズに反映されます。")
                    .font(.footnote).foregroundStyle(Color(red: 0.77, green: 0.83, blue: 0.93))
                Divider()
                if installed == true {
                    Label("中サイズはホーム画面に追加済みです。", systemImage: "checkmark.circle")
                        .accessibilityIdentifier("commute.installed")
                } else {
                    guide
                }
                WeatherAttributionFooter()
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 16)
            .frame(maxWidth: 520)
        }
        .background {
            LinearGradient(colors: [Color(red: 0.11, green: 0.20, blue: 0.34),
                                    Color(red: 0.032, green: 0.065, blue: 0.13)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
                .ignoresSafeArea()
        }
        .navigationTitle("行きと帰りの天気")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if showsCloseButton {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("閉じる") { dismiss() }.accessibilityIdentifier("commute.close")
                }
            }
        }
        .onAppear {
            defaults?.set(true, forKey: CommuteWidgetDiscovery.dismissedKey)
        }
        .task(id: phase) {
            guard phase == .active else { return }
            #if DEBUG
            if viewModel.isIsolatedForQA { installed = false; return }
            #endif
            let result = await CommuteWidgetDiscovery.installationState()
            if !Task.isCancelled { installed = result }
        }
    }

    private func update(_ change: (inout CommutePreferences) -> Void) {
        var next = settings
        change(&next)
        saveFailed = !next.save(to: defaults)
        if !saveFailed { settings = next }
        // 次の通常更新で読み込む。編集を理由に WidgetKit へ天気の再取得を要求しない。
    }

    @ViewBuilder private func preview(at now: Date) -> some View {
        if let home = viewModel.pages.first, !viewModel.needsPrimaryLocation,
           let source = ComparisonForecast.registered(viewModel).first, source.id == home.id,
           source.availability(at: now) == .usable, let weather = source.weather,
           let widget = CommuteWidgetView(weather: weather, now: now, placeName: home.name,
                                          units: viewModel.units, live: true, preferences: settings) {
            widget
                .dynamicTypeSize(...DynamicTypeSize.large)
                .padding(16)
                .frame(maxWidth: 390)
                .frame(height: 162)
                .background(CommuteBackground(theme: settings.theme, weather: weather))
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 24).strokeBorder(.white.opacity(0.22), lineWidth: 0.7))
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("commute.preview")
        } else {
            VStack(spacing: 12) {
                Image(systemName: "clock").font(.title).accessibilityHidden(true)
                Text("「自分の空」の予報を更新すると、ここで見た目を確認できます。")
                    .multilineTextAlignment(.center)
            }
            .padding(20)
            .frame(maxWidth: .infinity, minHeight: 150)
            .background(.black.opacity(0.24), in: RoundedRectangle(cornerRadius: 24))
            .accessibilityIdentifier("commute.unavailable")
        }
    }

    private func clock(_ title: LocalizedStringKey, key: WritableKeyPath<CommutePreferences, Int>,
                       except: Int, id: String) -> some View {
        Menu {
            ForEach(0..<24, id: \.self) { hour in
                Button {
                    update { $0[keyPath: key] = hour }
                } label: {
                    if settings[keyPath: key] == hour {
                        Label { Text(verbatim: clockText(hour)) } icon: { Image(systemName: "checkmark") }
                    } else {
                        Text(verbatim: clockText(hour))
                    }
                }
                .disabled(hour == except)
                .accessibilityIdentifier("commute.hour.\(hour)")
            }
        } label: {
            HStack(spacing: 7) {
                Text(title)
                Text(verbatim: clockText(settings[keyPath: key])).fontWeight(.semibold)
                Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.bold))
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 48)
            .foregroundStyle(.white)
            .background(.white.opacity(0.12), in: Capsule())
        }
        .accessibilityIdentifier("commute.\(id)")
    }

    private func clockText(_ hour: Int) -> String {
        Date(timeIntervalSince1970: Double(hour) * 3600).hourLabel(in: .gmt)
    }

    private var themes: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: type >= .xxLarge ? 2 : 5)
        return LazyVGrid(columns: columns, spacing: 12) {
            ForEach(CommuteTheme.allCases, id: \.self) { theme in
                let selected = theme == settings.theme
                Button {
                    update { $0.theme = theme }
                } label: {
                    VStack(spacing: 7) {
                        Color.clear.frame(height: type >= .xxLarge ? 90 : 54)
                            .background {
                                if let name = theme.artwork {
                                    Image(decorative: name).resizable().scaledToFill()
                                } else {
                                    LinearGradient(colors: [.blue, .indigo], startPoint: .top, endPoint: .bottom)
                                        .overlay(Image(systemName: "cloud.sun.fill"))
                                }
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 15))
                            .overlay(RoundedRectangle(cornerRadius: 15)
                                .strokeBorder(.white.opacity(selected ? 1 : 0.25), lineWidth: selected ? 2 : 0.5))
                            .overlay(alignment: .bottomTrailing) {
                                if selected {
                                    Image(systemName: "checkmark.circle.fill")
                                        .symbolRenderingMode(.palette).foregroundStyle(.black, .white)
                                        .font(.body).padding(4)
                                }
                            }
                        Text(verbatim: theme.title).font(.footnote.weight(.medium))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: theme.title))
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("commute.theme.\(theme.rawValue)")
            }
        }
    }

    private var guide: some View {
        let steps: [LocalizedStringKey] = [
            "ホーム画面の空いた場所を長押し。",
            "「編集」か「＋」で「ウィジェットを追加」へ",
            "「そらだま」を検索。「現在の天気」を横にスワイプし、中サイズを追加します。"
        ]
        return VStack(alignment: .leading, spacing: 12) {
            Text("ホーム画面に追加するには").font(.headline)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("commute.guide")
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: "\(index + 1).circle.fill")
                        .foregroundStyle(Color(red: 0.66, green: 0.83, blue: 1))
                        .accessibilityHidden(true)
                    Text(step).lineLimit(nil).fixedSize(horizontal: false, vertical: true)
                }.font(.subheadline)
            }
        }
    }
}
