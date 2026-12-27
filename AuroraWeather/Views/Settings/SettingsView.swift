import SwiftUI
import WidgetKit

/// アプリの設定画面。
/// 以前は雨の通知トグルが都市検索シートの中に埋もれていて見つけにくく、
/// 気温の単位切り替えに至っては UI 自体が無かったため、独立した画面に集約した。
struct SettingsView: View {
    @Bindable var viewModel: WeatherViewModel
    private let orbStore: OrbStore
    private let reloadWidgets: Bool
    private let isIsolatedPresentation: Bool
    private let commuteDefaults: UserDefaults?
    @Environment(\.dismiss) private var dismiss
    @State private var showTipJar = false
    @State private var showBackupExporter = false
    @State private var showBackupImporter = false
    @State private var backupDocument = OrbBackupDocument()
    @State private var backupResultMessage: String?
    @State private var pendingBackupData: Data?
    @State private var pendingBackupPreview: OrbBackupImportResult?
    @State private var pendingBackupRevision: UInt64?
    @State private var showRestoreConfirmation = false
    @State private var isReconfirmingChangedCollection = false

    init(viewModel: WeatherViewModel, orbStore: OrbStore = .shared,
         reloadWidgets: Bool = true, isIsolatedPresentation: Bool = false,
         commuteDefaults: UserDefaults? = UserDefaults(suiteName: SharedStore.appGroupID)) {
        self.viewModel = viewModel
        self.orbStore = orbStore
        self.reloadWidgets = reloadWidgets
        self.isIsolatedPresentation = isIsolatedPresentation
        self.commuteDefaults = commuteDefaults
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker(selection: Binding(
                        get: { viewModel.units },
                        set: { viewModel.setUnits($0) }
                    )) {
                        ForEach(UnitSystem.allCases) { unit in
                            Text(unit.label).tag(unit)
                        }
                    } label: {
                        Label("単位", systemImage: "thermometer.medium")
                    }
                    .pickerStyle(.menu)
                } header: {
                    Text("表示")
                }

                Section {
                    NavigationLink {
                        CommuteEditor(viewModel: viewModel, defaults: commuteDefaults)
                    } label: {
                        Label("行きと帰りの天気", systemImage: "rectangle.split.3x1")
                    }
                    .accessibilityIdentifier("settings.commute")
                    NavigationLink {
                        WidgetGuideView()
                    } label: {
                        Label("ホーム画面に空玉を飾る", systemImage: "rectangle.stack.badge.plus")
                    }
                } header: {
                    Text("ウィジェット")
                } footer: {
                    Text("中サイズで見たい時刻と季節の景色を選べます。小サイズには今日の空玉と連続日数を。")
                        .fixedSize(horizontal: false, vertical: true)
                }

                Section {
                    Button {
                        prepareBackupExport()
                    } label: {
                        Label("空玉をバックアップ", systemImage: "square.and.arrow.up")
                    }
                    Button {
                        showBackupImporter = true
                    } label: {
                        Label("バックアップから復元", systemImage: "square.and.arrow.down")
                    }
                } header: {
                    Text("コレクション")
                } footer: {
                    Text("集めた空玉をJSONファイルに保存できます。復元では、今ある空玉を消さずにバックアップを追加・更新します。")
                }

                Section {
                    Toggle(isOn: Binding(
                        get: { viewModel.rainAlertsEnabled },
                        set: { newValue in Task { await viewModel.setRainAlerts(newValue) } }
                    )) {
                        Label("雨が近づいたら通知", systemImage: "umbrella")
                    }
                    Toggle(isOn: Binding(
                        get: { viewModel.morningAlertsEnabled },
                        set: { newValue in Task { await viewModel.setMorningAlerts(newValue) } }
                    )) {
                        Label("朝7時の傘予報", systemImage: "sunrise")
                    }
                    Toggle(isOn: Binding(
                        get: { viewModel.streakRemindersEnabled },
                        set: { newValue in Task { await viewModel.setStreakReminders(newValue) } }
                    )) {
                        Label("空玉の連続記録リマインド", systemImage: "flame")
                    }
                } header: {
                    Text("通知")
                } footer: {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("雨の通知は、30分より先、12時間より前に始まる、降水確率50%以上の時間帯の約30分前に届きます。")
                            .accessibilityIdentifier("settings.notification.description")
                        Text("「降り始め」は時間ごとの天気から見込んだ時刻です。雨通知の対象時間とはずれることがあります。")
                        Text("朝7時の傘予報では、端末の時刻で7時から19時までの雨や雪の見込みをお知らせします。")
                        Text("現在地の確認に失敗すると、雨通知と朝の傘予報は、地点と予報を確認できるまで一時停止します。")
                        Text("連続3日以上の記録が途切れそうな日の夜8時に、リマインドが届きます。")
                        Text("バックグラウンドでも更新を試みますが、時刻は端末の状態に左右されます。ときどきアプリを開いて最新の予報をご確認ください。")
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }

                Section {
                    Link(destination: AppStoreLinks.writeReview) {
                        Label("レビューを書く", systemImage: "star")
                    }
                    ShareLink(
                        item: AppStoreLinks.app,
                        subject: Text(SoradamaShareContent.subject),
                        message: Text(SoradamaShareContent.message)
                    ) {
                        Label("友だちに教える", systemImage: "square.and.arrow.up")
                    }
                    if TipJar.isEnabled && !isIsolatedPresentation {
                        Button {
                            showTipJar = true
                        } label: {
                            Label("作者を応援する", systemImage: "heart")
                        }
                    }
                } header: {
                    Text("応援")
                } footer: {
                    if TipJar.isEnabled && !isIsolatedPresentation {
                        Text("応援は任意です。払わなくても、すべての機能をそのまま使えます。")
                    }
                }

                Section {
                    LabeledContent("バージョン", value: Self.appVersion)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("バージョン")
                        .accessibilityValue(Text(verbatim: Self.appVersion))
                    Link(destination: Self.privacyURL) {
                        Label("プライバシーポリシー", systemImage: "hand.raised")
                    }
                    NavigationLink {
                        DataAttributionView()
                    } label: {
                        Label("データの出典と利用条件", systemImage: "info.circle")
                    }
                    .accessibilityIdentifier("settings.attribution")
                } header: {
                    Text("このアプリについて")
                } footer: {
                    Text("天気データ: Open-Meteo.com\n雨雲レーダー: 出典 気象庁ホームページ（高解像度降水ナウキャスト）\nhttps://www.jma.go.jp/bosai/nowc/")
                }
            }
            .navigationTitle("設定")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("閉じる") { dismiss() }
                }
            }
            .sheet(isPresented: $showTipJar) {
                TipJarView()
            }
            .fileExporter(
                isPresented: $showBackupExporter,
                document: backupDocument,
                contentType: .json,
                defaultFilename: Self.backupFilename
            ) { result in
                switch result {
                case .success:
                    backupResultMessage = String(localized: "空玉のバックアップを書き出しました。")
                case let .failure(error):
                    if (error as? CocoaError)?.code != .userCancelled {
                        backupResultMessage = String(localized: "バックアップを書き出せませんでした。")
                    }
                }
            }
            .fileImporter(
                isPresented: $showBackupImporter,
                allowedContentTypes: [.json],
                allowsMultipleSelection: false
            ) { result in
                importBackup(from: result)
            }
            .confirmationDialog(
                restoreConfirmationTitle,
                isPresented: $showRestoreConfirmation,
                titleVisibility: .visible
            ) {
                Button("追加・更新して復元", role: .destructive) {
                    completeBackupImport()
                }
                Button("キャンセル", role: .cancel) {
                    clearPendingBackup()
                }
            } message: {
                if let preview = pendingBackupPreview {
                    Text("追加 \(preview.insertedCount)個、更新 \(preview.replacedCount)個。今ある別の日の空玉は削除されません。")
                }
            }
            .alert(
                "空玉バックアップ",
                isPresented: Binding(
                    get: { backupResultMessage != nil },
                    set: { if !$0 { backupResultMessage = nil } }
                )
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(backupResultMessage ?? "")
            }
        }
    }

    private func prepareBackupExport() {
        do {
            backupDocument = OrbBackupDocument(data: try orbStore.exportBackupData())
            showBackupExporter = true
        } catch OrbBackupError.invalidOrbData {
            backupResultMessage = String(localized: "空玉の一部がバックアップ形式に対応していないため、作成できませんでした。記録は変更されていません。")
        } catch OrbBackupError.inconsistentDateKey {
            backupResultMessage = String(localized: "空玉の一部がバックアップ形式に対応していないため、作成できませんでした。記録は変更されていません。")
        } catch {
            backupResultMessage = String(localized: "バックアップを作成できませんでした。")
        }
    }

    private func importBackup(from result: Result<[URL], Error>) {
        guard case let .success(urls) = result, let url = urls.first else {
            if case let .failure(error) = result,
               (error as? CocoaError)?.code != .userCancelled {
                backupResultMessage = String(localized: "バックアップを読み込めませんでした。")
            }
            return
        }

        Task {
            let readResult = await Task.detached(priority: .userInitiated) {
                Result<Data, Error> {
                    let hasAccess = url.startAccessingSecurityScopedResource()
                    defer { if hasAccess { url.stopAccessingSecurityScopedResource() } }
                    let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
                    guard values.isRegularFile == true else {
                        throw CocoaError(.fileReadUnsupportedScheme)
                    }
                    if let fileSize = values.fileSize,
                       fileSize > OrbBackupCodec.maximumDataSize {
                        throw OrbBackupError.fileTooLarge
                    }
                    return try OrbBackupCodec.readData(from: url)
                }
            }.value

            do {
                let data = try readResult.get()
                let preview = try orbStore.previewBackupImport(data)
                guard preview.insertedCount > 0 || preview.replacedCount > 0 else {
                    backupResultMessage = String(localized: "復元する変更はありませんでした。")
                    return
                }
                pendingBackupData = data
                pendingBackupPreview = preview
                pendingBackupRevision = orbStore.revision
                isReconfirmingChangedCollection = false
                showRestoreConfirmation = true
            } catch {
                backupResultMessage = Self.backupErrorMessage(for: error)
            }
        }
    }

    private func completeBackupImport() {
        guard let data = pendingBackupData else {
            clearPendingBackup()
            return
        }
        do {
            let imported = try orbStore.importBackupData(
                data,
                expectedRevision: pendingBackupRevision
            )
            if reloadWidgets { WidgetCenter.shared.reloadAllTimelines() }
            backupResultMessage = String(
                localized: "空玉を復元しました（追加: \(imported.insertedCount)個、更新: \(imported.replacedCount)個）。"
            )
            clearPendingBackup()
        } catch OrbBackupError.collectionChanged {
            do {
                let preview = try orbStore.previewBackupImport(data)
                guard preview.insertedCount > 0 || preview.replacedCount > 0 else {
                    backupResultMessage = String(localized: "復元する変更はありませんでした。")
                    clearPendingBackup()
                    return
                }
                pendingBackupPreview = preview
                pendingBackupRevision = orbStore.revision
                isReconfirmingChangedCollection = true
                showRestoreConfirmation = false
                Task { @MainActor in
                    await Task.yield()
                    showRestoreConfirmation = true
                }
            } catch {
                backupResultMessage = Self.backupErrorMessage(for: error)
                clearPendingBackup()
            }
        } catch {
            backupResultMessage = Self.backupErrorMessage(for: error)
            clearPendingBackup()
        }
    }

    private func clearPendingBackup() {
        pendingBackupData = nil
        pendingBackupPreview = nil
        pendingBackupRevision = nil
        isReconfirmingChangedCollection = false
        showRestoreConfirmation = false
    }

    private var restoreConfirmationTitle: LocalizedStringKey {
        isReconfirmingChangedCollection
            ? "復元内容をもう一度確認してください"
            : "バックアップを復元しますか？"
    }

    static func backupErrorMessage(for error: Error) -> String {
        switch error {
        case OrbBackupError.fileTooLarge:
            return String(localized: "バックアップのファイルサイズが大きすぎます。")
        case OrbBackupError.unsupportedSchemaVersion:
            return String(localized: "このバージョンでは読み込めないバックアップです。")
        case OrbBackupError.tooManyOrbs,
             OrbBackupError.inconsistentDateKey,
             OrbBackupError.invalidOrbData:
            return String(localized: "バックアップまたは現在の空玉に、復元できないデータがあります。記録は変更されていません。")
        case OrbBackupError.persistenceFailed:
            return String(localized: "バックアップを保存できませんでした。")
        default:
            return String(localized: "バックアップを読み込めませんでした。")
        }
    }

    private static var appVersion: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "-"
        return version
    }

    private static var backupFilename: String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return "Soradama-Orbs-\(formatter.string(from: Date()))"
    }

    private static var privacyURL: URL {
        let filename = Locale.current.language.languageCode?.identifier == "ja"
            ? "privacy.html"
            : "privacy-en.html"
        return URL(string: "https://tkiyo1007-eng.github.io/soradama/\(filename)")!
    }
}
