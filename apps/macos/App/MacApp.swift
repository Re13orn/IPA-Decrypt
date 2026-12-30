import AppKit
import AppleAuth
import SwiftUI
import UniformTypeIdentifiers

private let historyPrimaryTint = Color(red: 0.29, green: 0.47, blue: 0.69)

@main struct IPADecryptMac: App {
    @ObservedObject private var interfaceLanguage = InterfaceLanguagePreferences.shared
    @StateObject private var model = LocalLab()
    init() {
        if ProcessInfo.processInfo.arguments.contains("--store-runtime-check") {
            do {
                try StoreRuntime.checkEngine()
                print("mac-store-runtime-check: passed"); fflush(stdout); exit(0)
            } catch {
                print("mac-store-runtime-check: failed " + error.localizedDescription); fflush(stdout); exit(1)
            }
        }
    }
    var body: some Scene {
        WindowGroup(L10n.text("IPA 解密")) {
            MacWorkspace(model: model).frame(minWidth: 980, minHeight: 660)
                .environment(\.locale, interfaceLanguage.locale)
                .task {
                    if ProcessInfo.processInfo.arguments.contains("--launch-check") {
                        print("mac-launch-check: passed"); fflush(stdout)
                        NSApplication.shared.terminate(nil)
                    }
                    if ProcessInfo.processInfo.arguments.contains("--native-runtime-check") {
                        do {
                            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                            defer { try? FileManager.default.removeItem(at: folder) }
                            let runtime = try NativeStoreLogin(directory: folder)
                            defer { runtime.close() }
                            let passed = try await runtime.runtimeCheck(sign: true)
                            print("mac-native-runtime-check: \(passed ? "passed" : "failed")"); fflush(stdout)
                        } catch { print("mac-native-runtime-check: failed \(error.localizedDescription)"); fflush(stdout) }
                    }
                }
        }.defaultSize(width: 1180, height: 790)
        .commands {
            MacWorkspaceCommands()
        }
        Settings {
            Form { AppLanguagePicker() }.formStyle(.grouped)
                .padding().frame(width: 480, height: 210)
                .environment(\.locale, interfaceLanguage.locale)
        }
    }
}

enum MacPage: String, CaseIterable, Identifiable {
    case store = "App Store", beta = "TestFlight", history = "处理记录", credentials = "FairPlay 凭据", enrollment = "本机凭据提取", device = "越狱设备提取"
    var id: String { rawValue }
    var icon: String {
        switch self { case .store: return "square.stack"; case .beta: return "paperplane"; case .history: return "clock"; case .credentials: return "key"; case .enrollment: return "desktopcomputer.and.arrow.down"; case .device: return "iphone.and.arrow.forward" }
    }
}
struct PendingStoreRequest {
    enum Kind { case latest, versions, acquire }
    let app: AppResult
    let kind: Kind
    var replacing: LocalJob? = nil
    var version: String? = nil
}
struct VersionSelection: Identifiable { let app: AppResult; let versions: StoreVersionList; var id: UInt64 { app.id } }
struct MacWebShareChoice: Identifiable { let id = UUID(); let job: LocalJob; let decrypted: URL }

@MainActor struct MacWorkspace: View {
    @ObservedObject private var interfaceLanguage = InterfaceLanguagePreferences.shared
    @ObservedObject var model: LocalLab
    @ObservedObject var queue: MacProcessingQueue
    @ObservedObject private var modalContext = MacCommandContext.shared
    @State private var workspaceVerification = false
    init(model: LocalLab) { self.model = model; self.queue = model.taskQueue }
    @State private var page: MacPage? = .store
    @State private var query = ""
    @State private var results: [AppResult] = []
    @State private var searched = false
    @State private var resultTerm = ""
    @State private var searchProblem: String?
    @State private var searchRequest = LatestViewRequest()
    @State private var searchLoading = false
    @State private var catalogTask: Task<Void, Never>?
    @State private var feedback: String?
    @State private var downloadPreparation: MacDownloadPlan?
    private enum PreparationAction { case credentials(MacDownloadPlan), accounts(MacDownloadPlan) }
    private enum CredentialReturn {
        case download(MacDownloadPlan), job(UUID, String)
        var name: String { switch self { case .download(let plan): return plan.name; case .job(_, let name): return name } }
    }
    @State private var preparationAction: PreparationAction?
    @State private var planAfterLogin: MacDownloadPlan?
    @State private var planAfterVersion: MacDownloadPlan?
    @State private var credentialReturn: CredentialReturn?
    @State private var historyQuery = ""
    @State private var historyFilter: JobListFilter = .all
    @State private var historyPage = 1
    @State private var historyPageSize = 10
    private static let historyPageSizes = [5, 10, 20, 30]
    @State private var testsLoaded = false
    @State private var testsProblem: String?
    @State private var testsNeedReauth = false
    @State private var detail: AppSelection?
    private enum DetailAction { case download(AppResult), versions(AppResult), acquire(AppResult) }
    @State private var detailAction: DetailAction?
    @State private var tests: [Beta] = []
    @State private var login = false
    @State private var loginBeta = false
    @State private var reauthenticationEmail: String?
    @State private var closeLoginOnSuccess = false
    @State private var messageNeedsLogin = false
    @State private var version: VersionSelection?
    @State private var webShareChoice: MacWebShareChoice?
    @State private var webFile: URL?
    @State private var webURL: URL?
    @State private var server: LANShareServer?
    @State private var removing: LocalJob?
    @State private var pendingStoreRequest: PendingStoreRequest?
    @State private var incomingCredential: URL?
    @State private var selectedCredential: UUID?
    @State private var selectedApp: UInt64?
    private enum SearchField: Hashable { case store, history }
    @FocusState private var searchFocus: SearchField?
    @State private var focusStoreOnAppear = false

    var body: some View {
        workspaceWithPresentations
        .focusedSceneValue(\.macWorkspaceActions, MacWorkspaceActions(
            navigate: { if !deviceBusy { page = $0 } },
            find: focusSearch, refresh: refreshPage, importIPA: importIPA,
            canNavigate: !deviceBusy && !presentingSheet,
            canRefresh: !presentingSheet && ((page == .store && !searchLoading && !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) || (page == .beta && model.action == nil && model.betaConnected)),
            canImport: !presentingSheet && !deviceBusy))
        .onChange(of: model.accounts.activeBeta) { tests = []; testsLoaded = false; testsProblem = nil; testsNeedReauth = false }
        .onChange(of: model.country) {
            catalogTask?.cancel(); searchRequest.invalidate(); searchLoading = false
            results = []; selectedApp = nil; searched = false; searchProblem = nil
        }
        .onDisappear { catalogTask?.cancel() }
        .onChange(of: model.askingCode) { updateVerificationPresentation() }
        .onChange(of: modalContext.modal) { updateVerificationPresentation() }
        .onChange(of: model.action) { continueWhenIdle() }
        .onChange(of: presentingSheet) { continueWhenIdle() }
        .onOpenURL { url in
            guard ["ipa", "bin"].contains(url.pathExtension.lowercased()) else { return }
            guard !presentingSheet && NSApp.keyWindow?.sheetParent == nil && NSApp.keyWindow?.attachedSheet == nil else {
                model.message = "请先完成或关闭当前窗口，再打开此文件。"; return
            }
            if url.pathExtension.lowercased() == "ipa" {
                queue.enqueueImport(url); showHistory()
                feedback = queue.storageProblem ?? "已加入导入队列。"
            } else if model.action == nil { incomingCredential = url; page = .credentials }
            else { model.message = "请等待当前任务完成后，再打开凭据文件。" }
        }
    }
    private var workspaceLayout: some View {
        NavigationSplitView {
            List(selection: $page) {
                Section(L10n.text("获取与处理")) {
                    ForEach([MacPage.store, .beta, .history]) { item in LocalizedScope { Label(L10n.text(item.rawValue), systemImage: item.icon).tag(item)  }}
                }
                Section(L10n.text("账户与设备")) {
                    ForEach([MacPage.credentials, .enrollment, .device]) { item in LocalizedScope { Label(L10n.text(item.rawValue), systemImage: item.icon).tag(item)  }}
                }
                Section {
                    Button(L10n.text("导入本地 IPA…"), systemImage: "square.and.arrow.down") { importIPA() }
                        .buttonStyle(.plain).disabled(deviceBusy)
                }
            }.disabled(deviceBusy).listStyle(.sidebar).navigationTitle(L10n.text("IPA 解密"))
            .navigationSplitViewColumnWidth(min: 210, ideal: 225, max: 260)
        } detail: {
            Group {
                switch page ?? .store {
                case .store: storeView
                case .beta: betaView
                case .history: historyView
                case .credentials: MacCredentials(model: model, incomingFile: $incomingCredential, selected: $selectedCredential, extractLocal: { page = .enrollment }, extractDevice: { page = .device }, useCredentials: continueWithCredentials, continuationTitle: credentialReturn == nil ? nil : "继续原任务")
                case .enrollment: MacEnrollmentView(model: model, viewCredential: openCredential, useCredentials: continueWithCredentials, continuationTitle: credentialReturn == nil ? nil : "继续原任务")
                case .device: CredentialExtractionView(model: model, viewCredential: openCredential, useCredentials: continueWithCredentials, continuationTitle: credentialReturn == nil ? nil : "继续原任务")
                }
            }.navigationTitle(L10n.text((page ?? .store).rawValue))
            .safeAreaInset(edge: .top, spacing: 0) {
                if let target = credentialReturn {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(L10n.text("继续处理：") + target.name).font(.callout.weight(.medium))
                            Text(L10n.text(model.credentials.isEmpty ? "从本机提取、越狱设备提取或导入已有凭据。" : "凭据已准备，可返回原任务按许可证验证。")).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(L10n.text("继续原任务"), action: continueWithCredentials).buttonStyle(.borderedProminent)
                            .disabled(model.credentials.isEmpty || deviceBusy)
                        Button(L10n.text("取消返回")) { credentialReturn = nil }.buttonStyle(.borderless)
                    }.padding(12).background(.bar)
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if let feedback {
                    HStack(spacing: 10) {
                        Label(L10n.text(feedback), systemImage: "checkmark.circle").font(.callout).textSelection(.enabled)
                        Spacer()
                        Button { self.feedback = nil } label: { Image(systemName: "xmark") }
                            .buttonStyle(.borderless).help(L10n.text("关闭提示")).accessibilityLabel(L10n.text("关闭提示"))
                    }.padding(12).background(.bar)
                }
            }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    if let action = model.action { HStack { ProgressView().controlSize(.small); Text(L10n.text(model.automaticStoreLoginStatus ?? action)).font(.caption) } }
                }
                ToolbarItem {
                    if page == .store || page == .beta {
                        ServiceAccountMenu(model: model, beta: page == .beta, compact: true) {
                            loginBeta = page == .beta; login = true
                        }.menuStyle(.borderlessButton)
                    } else {
                        Button(L10n.text("账户设置…"), systemImage: "person.crop.circle") { loginBeta = false; login = true }
                            .help(L10n.text("管理 App Store 与 TestFlight 账户")).disabled(model.action != nil)
                    }
                }
            }
        }
    }
    private var workspaceWithPresentations: some View {
        workspaceLayout
        .sheet(item: $detail, onDismiss: continueDetailAction) { selected in
            NavigationStack {
                AppDetailView(model: model, selection: selected,
                    onDownload: { detailAction = .download($0); detail = nil },
                    onVersions: { detailAction = .versions($0); detail = nil },
                    onAcquire: { detailAction = .acquire($0); detail = nil })
                    .toolbar { ToolbarItem { Button(L10n.text("关闭")) { detail = nil }.keyboardShortcut(.cancelAction) } }
            }.frame(width: 860, height: 760)
        }
        .sheet(item: $downloadPreparation, onDismiss: continuePreparation) { plan in
            MacDownloadPreparation(model: model, plan: plan, enqueue: { decrypt in
                guard let owner = model.activeProfile(beta: plan.beta)?.owner else { return }
                let added = queue.enqueue(plan.operation(owner: owner, decrypt: decrypt))
                feedback = added ? "已加入任务队列。" : (queue.storageProblem ?? "队列中已有相同任务。")
                credentialReturn = nil; downloadPreparation = nil; showHistory()
            }, credentials: { decrypt in
                var next = plan; next.decryptAfterwards = decrypt
                preparationAction = .credentials(next); downloadPreparation = nil
            }, accounts: { decrypt in
                var next = plan; next.decryptAfterwards = decrypt
                preparationAction = .accounts(next); downloadPreparation = nil
            }, cancel: { downloadPreparation = nil })
        }
        .sheet(isPresented: $login, onDismiss: {
            reauthenticationEmail = nil
            closeLoginOnSuccess = false
            resumeAccountActions()
        }) { MacAccounts(model: model, beta: $loginBeta, initialReauthEmail: reauthenticationEmail) }
        .onChange(of: model.storeConnected) {
            if model.storeConnected && login && (pendingStoreRequest != nil || closeLoginOnSuccess) { login = false }
        }
        .onChange(of: model.storeLoginPrompt) { owner in
            guard let owner else { return }
            model.storeLoginPrompt = nil
            reauthenticationEmail = owner
            closeLoginOnSuccess = true
            loginBeta = false
            login = true
        }
        .sheet(isPresented: $workspaceVerification, onDismiss: { model.finishCode(nil) }) {
            MacVerification(model: model)
        }
        .sheet(item: $version, onDismiss: {
            if let plan = planAfterVersion { planAfterVersion = nil; downloadPreparation = plan }
        }) { selection in
            MacVersionPicker(model: model, selection: selection) { value in
                planAfterVersion = MacDownloadPlan(name: selection.app.trackName, app: selection.app, version: value)
                version = nil
            }
            .sheet(isPresented: Binding(get: { model.askingCode }, set: { if !$0 { model.finishCode(nil) } }),
                   onDismiss: { model.finishCode(nil) }) { MacVerification(model: model) }
        }
        .sheet(isPresented: Binding(get: { webFile != nil }, set: { if !$0 { stopWeb() } })) {
            VStack(alignment: .leading, spacing: 18) {
                Text(L10n.text("网页下载")).font(.title2.bold())
                Text(L10n.text(webFile?.lastPathComponent ?? "")).foregroundStyle(.secondary)
                if let webURL { Text(L10n.text(webURL.absoluteString)).textSelection(.enabled).font(.body.monospaced()); Button(L10n.text("复制地址")) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(webURL.absoluteString, forType: .string) } }
                else { ProgressView(L10n.text("正在开启局域网分享…")) }
                Text(L10n.text("同一局域网的设备可下载此文件；关闭窗口即停止分享。")).font(.caption).foregroundStyle(.secondary)
                Button(L10n.text("停止分享")) { stopWeb() }.keyboardShortcut(.cancelAction)
            }.padding(28).frame(width: 540)
        }
        .sheet(item: $webShareChoice) { choice in
            MacWebShareOptions(choice: choice, onStart: { redact in
                webShareChoice = nil
                if redact { shareRedacted(choice.job) } else { share(choice.decrypted) }
            }, onCancel: { webShareChoice = nil })
        }
        .alert(L10n.text("操作提示"), isPresented: Binding(get: { model.message != nil && !login }, set: {
            if !$0 { model.message = nil; messageNeedsLogin = false }
        })) {
            if messageNeedsLogin {
                Button(L10n.text("重新登录 App Store")) {
                    model.message = nil
                    messageNeedsLogin = false
                    reauthenticationEmail = model.activeProfile(beta: false)?.email
                    closeLoginOnSuccess = true
                    loginBeta = false
                    login = true
                }
            }
            Button(L10n.text("好"), role: .cancel) {
                if messageNeedsLogin { pendingStoreRequest = nil }
                model.message = nil
                messageNeedsLogin = false
            }
        } message: { Text(L10n.text(model.message ?? "")).textSelection(.enabled) }
        .confirmationDialog(L10n.text("删除记录及其 IPA 文件？"), isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button(L10n.text("删除"), role: .destructive) { if let removing { do { try model.removeJob(removing) } catch { model.message = model.friendly(error) } }; removing = nil }
            Button(L10n.text("取消"), role: .cancel) { }
        }
    }
    private var storeView: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                TextField(L10n.text("名称、App ID、Bundle ID 或商店链接"), text: $query)
                    .textFieldStyle(.roundedBorder).focused($searchFocus, equals: .store)
                    .onSubmit(search).accessibilityLabel(L10n.text("搜索 App Store"))
                if searchLoading { ProgressView().controlSize(.small).accessibilityLabel(L10n.text("正在搜索")) }
                Button(L10n.text("搜索"), action: search).disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || searchLoading)
                Menu {
                    Button(L10n.text("自动 · ") + L10n.text(Storefronts.name(model.automaticCountry))) { model.region = "" }
                    Divider()
                    ForEach(Storefronts.regions, id: \.self) { country in LocalizedScope {
                        Button(L10n.text(Storefronts.name(country))) { model.region = country }
                     }}
                } label: { Label(L10n.text(Storefronts.name(model.country)), systemImage: "globe") }
                .disabled(searchLoading)
            }.padding()
            Divider()
            if model.storeNeedsReauth {
                HStack(spacing: 12) {
                    Image(systemName: "person.crop.circle.badge.exclamationmark").foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L10n.text(model.storeNeedsReauth ? (model.canAttemptStoreOperation ? "App Store 会话已过期，将在下次操作时自动重新登录。" : "App Store 会话已失效，需要重新登录后下载。") : "搜索无需登录；下载 IPA 需要先登录 App Store 账户。"))
                        if let pendingStoreRequest { Text(L10n.text("登录后继续：") + L10n.text(pendingStoreRequest.app.trackName)).font(.caption).foregroundStyle(.secondary) }
                    }
                    Spacer()
                    Button(L10n.text(model.storeNeedsReauth ? "重新登录" : "登录 App Store")) { loginBeta = false; login = true }.disabled(model.action != nil)
                }.padding().background(Color.orange.opacity(0.08))
            }
            if let searchProblem {
                HStack(spacing: 12) {
                    Label(L10n.text(searchProblem), systemImage: "exclamationmark.circle").font(.callout).textSelection(.enabled)
                    Spacer()
                    Button(L10n.text("重试"), action: search).disabled(searchLoading)
                }.padding(12).background(Color.orange.opacity(0.08))
            }
            if searchLoading && results.isEmpty { Spacer(); ProgressView(L10n.text("正在搜索 App Store…")); Spacer() }
            else if results.isEmpty { ContentUnavailableView(L10n.text(searched ? "未找到应用" : "查找 App Store 应用"), systemImage: "magnifyingglass", description: Text(L10n.text(searched ? "请尝试其他名称、应用链接或商店地区。" : "输入应用名称、App ID、Bundle ID 或 App Store 链接。")))
                .frame(maxWidth: .infinity, maxHeight: .infinity) }
            else {
                HStack {
                    Text(L10n.format("“{0}” · {1} 个结果", [L10n.value(resultTerm), L10n.value(results.count)])).lineLimit(1).truncationMode(.middle).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Text(L10n.text("点击应用查看详情")).font(.caption).foregroundStyle(.secondary)
                }.padding(.horizontal).padding(.vertical, 8)
                List(results, selection: $selectedApp) { app in
                    HStack(spacing: 14) {
                        Button { detail = AppSelection(app: app, country: model.country) } label: { AppListingLabel(app: app) }
                            .buttonStyle(.plain).accessibilityLabel(L10n.format("查看详情，{0}", [String(describing: app.trackName)]))
                        Button(L10n.text("下载 IPA")) { requestStore(app, kind: .latest) }
                            .help(L10n.format("下载最新版 {0}", [String(describing: app.trackName)]))
                        Menu {

                            Button(L10n.text("最新版本")) { requestStore(app, kind: .latest) }
                            Button(L10n.text("选择历史版本…")) { requestStore(app, kind: .versions) }
                            if app.price == 0 { Button(L10n.text("获取免费授权")) { requestStore(app, kind: .acquire) } }
                        } label: { Image(systemName: "ellipsis.circle") }
                        .menuStyle(.borderlessButton).fixedSize()
                        .accessibilityLabel(L10n.format("更多选项，{0}", [String(describing: app.trackName)])).help(L10n.text("历史版本与免费授权"))
                        .disabled(model.action != nil)
                    }.padding(.vertical, 4).tag(app.id)
                    .contextMenu {
                        Button(L10n.text("查看详情")) { detail = AppSelection(app: app, country: model.country) }
                        Divider()
                        Button(L10n.text("下载最新版本")) { requestStore(app, kind: .latest) }
                        Button(L10n.text("选择历史版本…")) { requestStore(app, kind: .versions) }.disabled(model.action != nil)
                        Button(L10n.text("复制 Bundle ID")) {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(app.bundleId, forType: .string)
                            feedback = "已复制 Bundle ID。"
                        }
                    }
                }
                .onKeyPress(.return) {
                    guard let app = results.first(where: { $0.id == selectedApp }) else { return .ignored }
                    detail = AppSelection(app: app, country: model.country)
                    return .handled
                }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onAppear {
            if focusStoreOnAppear { searchFocus = .store; focusStoreOnAppear = false }
        }
    }
    private var betaView: some View {
        VStack(spacing: 0) {
            HStack {
                Text(L10n.text(testsLoaded ? "\(tests.count) 个 App" : "已加入的测试")).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(L10n.text("刷新"), systemImage: "arrow.clockwise") { loadTests() }.disabled(!model.betaConnected || model.action != nil)
            }.fixedSize(horizontal: false, vertical: true).padding()
            Divider()
            if let testsProblem, !tests.isEmpty {
                HStack {
                    Label(L10n.text(testsProblem), systemImage: "exclamationmark.circle").font(.callout).foregroundStyle(.secondary)
                    Button(L10n.text("账户设置")) { loginBeta = true; login = true }.disabled(model.action != nil)
                }.padding()
            }
            Group {
            if !model.betaConnected {
                ContentUnavailableView {
                    Label(L10n.text("登录 TestFlight"), systemImage: "paperplane")
                } description: {
                    Text(L10n.text("使用已加入测试的 Apple 账户读取应用列表。"))
                } actions: {
                    Button(L10n.text("登录 TestFlight")) { loginBeta = true; login = true }.buttonStyle(.borderedProminent).disabled(model.action != nil)
                }
            } else if model.action == "正在读取测试目录" {
                Spacer(); ProgressView(L10n.text("正在读取测试列表…")); Spacer()
            } else if tests.isEmpty {
                ContentUnavailableView {
                    Label(L10n.text(testsProblem != nil ? "无法读取测试列表" : testsLoaded ? "暂无可用测试" : "读取测试列表"), systemImage: testsProblem != nil ? "exclamationmark.circle" : "paperplane")
                } description: {
                    Text(L10n.text(testsProblem ?? (testsLoaded ? "当前账户未返回可用的测试 App，可更换账户或稍后刷新。" : "刷新列表以查看此账户加入的测试。")))
                } actions: {
                    if testsNeedReauth {
                        Button(L10n.text("重新验证 TestFlight")) { loginBeta = true; login = true }.buttonStyle(.borderedProminent).disabled(model.action != nil)
                    }
                    Button(L10n.text("刷新列表")) { loadTests() }.disabled(model.action != nil)
                    if !testsNeedReauth { Button(L10n.text("账户设置")) { loginBeta = true; login = true }.disabled(model.action != nil) }
                }
            } else {
                List(tests) { app in
                    HStack(spacing: 14) {
                        Image(systemName: "app.badge").font(.title2).foregroundStyle(.secondary).frame(width: 44, height: 44)
                        VStack(alignment: .leading, spacing: 4) { Text(app.name).font(.headline); Text(L10n.text(app.id)).font(.caption).foregroundStyle(.secondary).textSelection(.enabled) }
                        Spacer()
                        Button(L10n.text("下载 IPA")) { downloadPreparation = MacDownloadPlan(name: app.name, bundle: app.id) }
                    }.padding(.vertical, 8)
                }
            }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .task(id: model.accounts.activeBeta) { if model.betaConnected { loadTests() } }
    }
    private var visibleJobs: [LocalJob] { model.jobs.filter { historyFilter.includes($0, query: historyQuery) } }
    private var historyPageCount: Int { max(1, (visibleJobs.count + historyPageSize - 1) / historyPageSize) }
    private var historyCurrentPage: Int { min(max(1, historyPage), historyPageCount) }
    private var historyPageJobs: [LocalJob] {
        let start = (historyCurrentPage - 1) * historyPageSize
        return Array(visibleJobs.dropFirst(start).prefix(historyPageSize))
    }
    private var historyView: some View {
        VStack(spacing: 0) {
            if !queue.operations.isEmpty || queue.storageProblem != nil {
                MacQueuePanel(model: model, queue: queue, prepareCredentials: prepareCredentials, manageAccount: manageQueueAccount)
                Divider()
            }
            HStack(spacing: 12) {
                TextField(L10n.text("搜索名称、版本或 Bundle ID"), text: $historyQuery).textFieldStyle(.roundedBorder)
                    .accessibilityLabel(L10n.text("搜索处理记录")).focused($searchFocus, equals: .history)
                Picker(L10n.text("状态"), selection: $historyFilter) {
                    ForEach(JobListFilter.allCases) { localizedItem in LocalizedScope { Text(L10n.text(localizedItem.rawValue)).tag(localizedItem)  }}
                }.pickerStyle(.segmented).frame(maxWidth: 320)
                Text(L10n.format("{0} 项", [L10n.value(visibleJobs.count)])).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }.padding()
            Divider()
            Group {
            if model.jobs.isEmpty { ContentUnavailableView(L10n.text("尚无处理记录"), systemImage: "tray", description: Text(L10n.text("从商店下载或导入本地 IPA 后，进度与结果会显示在这里。"))) }
            else if visibleJobs.isEmpty {
                ContentUnavailableView {
                    Label(L10n.text("没有匹配的记录"), systemImage: "line.3.horizontal.decrease.circle")
                } description: { Text(L10n.text("尝试其他关键词或切换处理状态。")) } actions: {
                    Button(L10n.text("显示全部记录")) { historyQuery = ""; historyFilter = .all }
                }
            }
            else { List(historyPageJobs) { job in
                HStack(alignment: .top, spacing: 14) {
                    HistoryAppIcon(job: job, cachedIcon: model.appIconURL(for: job), size: 48)
                    VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(job.name).font(.headline)
                        Spacer(minLength: 12)
                        HistoryStatusPill(text: L10n.text(job.state.title), tint: historyStateTint(job.state))
                    }
                    historyMetadata(job, original: model.artifact(job, clear: false))
                    if let progress = model.downloads[job.id] {
                        Text(L10n.text(progress.preparingPackage ? "正在整理 IPA 文件…" : progress.transferring ? "正在下载原包…" : "正在获取下载信息…"))
                            .font(.caption).foregroundStyle(.secondary)
                        ProgressView(value: progress.fraction ?? 0)
                        Text(L10n.text(ByteCountFormatter.string(fromByteCount: progress.received, countStyle: .file) + (progress.total > 0 ? " / " + ByteCountFormatter.string(fromByteCount: progress.total, countStyle: .file) : ""))).font(.caption.monospacedDigit())
                        if model.canCancelDownload(job.id) {
                            Button(L10n.text("取消下载"), role: .destructive) { model.cancelDownload(job.id) }
                                .buttonStyle(.borderless)
                        } else if model.cancellingDownloads.contains(job.id) {
                            Label(L10n.text("正在取消下载…"), systemImage: "hourglass")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    if let note = job.note { Text(L10n.text(note)).font(.callout).foregroundStyle(job.state == .failed ? .red : .secondary).textSelection(.enabled) }
                    if model.artifact(job, clear: false) != nil && model.artifact(job, clear: true) == nil && !model.hasCredentials(for: job) {
                        HStack {
                            Label(L10n.text("导入匹配的 FairPlay 凭据后可解密。"), systemImage: "key").foregroundStyle(.secondary)
                            Button(L10n.text("获取凭据并继续")) { prepareCredentials(job) }
                        }.font(.callout)
                    }
                    historyActions(job)
                    }
                }.padding(.vertical, 12).fixedSize(horizontal: false, vertical: true)
            } }
            }
            if !visibleJobs.isEmpty {
                Divider()
                HStack(spacing: 10) {
                    Text(L10n.format("第 {0} / {1} 页", [L10n.value(historyCurrentPage), L10n.value(historyPageCount)]))
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    Spacer()
                    Button(L10n.text("上一页"), systemImage: "chevron.left") {
                        historyPage = max(1, historyCurrentPage - 1)
                    }.disabled(historyCurrentPage <= 1)
                    Button(L10n.text("下一页"), systemImage: "chevron.right") {
                        historyPage = min(historyPageCount, historyCurrentPage + 1)
                    }.disabled(historyCurrentPage >= historyPageCount)
                    Text(L10n.text("每页")).font(.caption).foregroundStyle(.secondary).padding(.leading, 8)
                    Picker(L10n.text("每页"), selection: $historyPageSize) {
                        ForEach(Self.historyPageSizes, id: \.self) { size in Text("\(size)").tag(size) }
                    }.labelsHidden().frame(width: 64)
                }.padding(.horizontal).padding(.vertical, 10)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .onChange(of: historyQuery) { historyPage = 1 }
            .onChange(of: historyFilter) { historyPage = 1 }
            .onChange(of: historyPageSize) { historyPage = 1 }
            .onChange(of: visibleJobs.count) { historyPage = min(max(1, historyPage), historyPageCount) }
    }
    @ViewBuilder
    private func historyMetadata(_ job: LocalJob, original: URL?) -> some View {
        let actualSize = job.originalDigest?.sizeBytes
            ?? original.flatMap { (try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) }
        let neutral = Color(nsColor: .secondaryLabelColor)
        HistoryTagFlowLayout(spacing: 6) {
            HistoryMetaTag(icon: historySourceIcon(job.source), text: L10n.text(job.source),
                           tint: historySourceTint(job.source),
                           fill: historySourceTint(job.source).opacity(0.11))
            if let version = job.versionTitle {
                HistoryMetaTag(icon: "cube", text: "v" + version, tint: neutral)
                    .accessibilityLabel(L10n.format("App 版本 {0}", [L10n.text(version)]))
            }
            if let version = job.version {
                HistoryMetaTag(icon: "number", text: "ID " + version, tint: neutral)
                    .accessibilityLabel(L10n.format("版本 ID {0}", [L10n.value(version)]))
            }
            if let account = job.credentialOwner {
                HistoryMetaTag(icon: "person.crop.circle", text: L10n.text(account), tint: neutral)
            }
            if let actualSize {
                let formatted = ByteCountFormatter.string(fromByteCount: actualSize, countStyle: .file)
                HistoryMetaTag(icon: "shippingbox", text: formatted, tint: neutral)
                    .accessibilityLabel(L10n.text("原始包大小") + " " + formatted)
            }
        }
        if original != nil {
            if let digest = job.originalDigest {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(verbatim: "SHA-256").font(.caption2.weight(.semibold)).tracking(0.6).foregroundStyle(.tertiary)
                    Text(verbatim: digest.sha256).font(.caption.monospaced()).foregroundStyle(neutral)
                        .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.045), lineWidth: 0.5)
                }
            } else {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(L10n.text("正在计算 SHA-256…")).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
    private func historySourceIcon(_ source: String) -> String {
        switch Flow(rawValue: source) {
        case .store: return "bag"
        case .beta: return "paperplane"
        case .local: return "doc.zipper"
        case nil: return "tray"
        }
    }
    private func historySourceTint(_ source: String) -> Color {
        switch Flow(rawValue: source) {
        case .store: return Color(red: 0.49, green: 0.67, blue: 0.92)
        case .beta: return Color(red: 0.67, green: 0.58, blue: 0.90)
        case .local: return Color(red: 0.44, green: 0.72, blue: 0.69)
        case nil: return .gray
        }
    }
    private func historyStateIcon(_ state: LocalJob.State) -> String {
        switch state {
        case .ready: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.circle.fill"
        case .downloading: return "arrow.down.circle.fill"
        case .decrypting: return "lock.open.fill"
        case .imported: return "doc.zipper"
        }
    }
    private func historyStateTint(_ state: LocalJob.State) -> Color {
        switch state {
        case .ready: return Color(red: 0.44, green: 0.78, blue: 0.62)
        case .failed: return Color(red: 0.90, green: 0.50, blue: 0.52)
        case .downloading, .decrypting: return Color(red: 0.53, green: 0.68, blue: 0.92)
        case .imported: return Color(red: 0.85, green: 0.66, blue: 0.40)
        }
    }
    private func historyActions(_ job: LocalJob) -> some View {
        let original = model.artifact(job, clear: false)
        let decrypted = model.artifact(job, clear: true)
        return HStack(spacing: 10) {
            if let decrypted {
                Button(L10n.text("导出解密版"), systemImage: "square.and.arrow.up") {
                    export(decrypted, allowAccountDataRemoval: true)
                }.buttonStyle(.borderedProminent).tint(historyPrimaryTint).disabled(model.action != nil)
            } else if original != nil {
                if model.hasCredentials(for: job) {
                    Button(L10n.text(job.state == .failed ? "重试解密" : "解密 IPA"), systemImage: "lock.open") { queue.enqueueDecryption(job) }
                        .buttonStyle(.borderedProminent).tint(historyPrimaryTint)
                }
            } else if job.state == .failed, let app = job.storeApp {
                if job.needsStoreLicense && app.price == 0 {
                    Button(L10n.text("获取免费授权并重试")) { requestStore(app, kind: .acquire, replacing: job) }
                } else {
                    Button(L10n.text("重新下载"), systemImage: "arrow.clockwise") { requestStore(app, kind: .latest, replacing: job, version: job.version) }
                }
            } else if job.state == .failed, let bundle = job.retryBetaBundle {
                Button(L10n.text("重新下载"), systemImage: "arrow.clockwise") {
                    downloadPreparation = MacDownloadPlan(name: job.name, bundle: bundle, replacing: job)
                }
            }
            Menu(L10n.text("更多操作")) {
                if let original { Button(L10n.text("导出原始包")) { export(original) } }
                if let decrypted {
                    Button(L10n.text("网页下载…")) { webShareChoice = MacWebShareChoice(job: job, decrypted: decrypted) }
                }
                if original != nil || decrypted != nil { Divider() }
                if let decrypted {
                    Button(L10n.text("在 Finder 中显示解密包")) { NSWorkspace.shared.activateFileViewerSelecting([decrypted]) }
                }
                if let original {
                    Button(L10n.text("在 Finder 中显示原包")) { NSWorkspace.shared.activateFileViewerSelecting([original]) }
                }
                if decrypted != nil, model.hasCredentials(for: job) {
                    Button(L10n.text("重新解密")) { queue.enqueueDecryption(job) }
                }
                Divider()
                Button(L10n.text("管理 FairPlay 凭据")) { prepareCredentials(job) }
                if job.flow == .store || job.flow == .beta {
                    Button(L10n.text("下载账户设置")) { loginBeta = job.flow == .beta; login = true }
                }
                Divider()
                Button(L10n.text("删除记录及文件…"), role: .destructive) { removing = job }
            }.fixedSize().accessibilityLabel(L10n.format("更多操作，{0}", [String(describing: job.name)])).disabled(model.action != nil)
        }.controlSize(.regular)
    }
    private func openCredential(_ id: UUID) { selectedCredential = id; page = .credentials }
    private func continueWithCredentials() {
        switch credentialReturn {
        case .download(let plan): downloadPreparation = plan
        case .job(let id, _):
            if let job = model.jobs.first(where: { $0.id == id }), model.artifact(job, clear: true) == nil { queue.enqueueDecryption(job) }
            credentialReturn = nil; showHistory()
        case nil: if model.jobs.isEmpty { page = .store } else { showHistory() }
        }
    }
    private func prepareCredentials(_ job: LocalJob) { credentialReturn = .job(job.id, job.name); page = .credentials }
    private func continuePreparation() {
        guard let action = preparationAction else { return }
        preparationAction = nil
        switch action {
        case .credentials(let plan): credentialReturn = .download(plan); page = .credentials
        case .accounts(let plan): planAfterLogin = plan; loginBeta = plan.beta; login = true
        }
    }
    private func resumeAccountActions() {
        resumeStoreRequest()
        if let plan = planAfterLogin { planAfterLogin = nil; downloadPreparation = plan }
    }
    private func manageQueueAccount(_ operation: MacQueuedOperation) {
        do { try queue.selectRequiredAccount(operation) } catch { model.message = model.friendly(error) }
        if queue.waitingReason(operation) != nil { loginBeta = operation.kind == .beta; login = true }
    }
    private func showHistory() { historyFilter = .all; historyQuery = ""; historyPage = 1; page = .history }
    private var presentingSheet: Bool {
        login || downloadPreparation != nil || detail != nil || version != nil || webShareChoice != nil || webFile != nil || model.askingCode || removing != nil || model.message != nil
    }
    private var deviceBusy: Bool {
        guard let action = model.action else { return false }
        return ["正在提取本机模型", "正在提取设备凭据", "正在测试设备连接", "正在扫描设备许可证", "正在提取所选许可证", "正在全部提取并去重"].contains(action)
    }
    private func continueDetailAction() {
        guard let action = detailAction else { return }
        detailAction = nil
        switch action {
        case .download(let app): requestStore(app, kind: .latest)
        case .versions(let app): requestStore(app, kind: .versions)
        case .acquire(let app): requestStore(app, kind: .acquire)
        }
    }
    private func requestStore(_ app: AppResult, kind: PendingStoreRequest.Kind, replacing: LocalJob? = nil, version: String? = nil) {
        guard model.action == nil else {
            model.message = "请等待当前任务完成后再选择版本或下载。"
            return
        }
        if case .latest = kind {
            downloadPreparation = MacDownloadPlan(name: app.trackName, app: app, version: version, replacing: replacing)
            return
        }
        let request = PendingStoreRequest(app: app, kind: kind, replacing: replacing, version: version)
        guard model.canAttemptStoreOperation else { pendingStoreRequest = request; loginBeta = false; login = true; return }
        performStoreRequest(request)
    }
    private func resumeStoreRequest() {
        guard let request = pendingStoreRequest else { return }
        pendingStoreRequest = nil
        if model.storeConnected { performStoreRequest(request) }
        else { continueWhenIdle() }
    }
    private func performStoreRequest(_ request: PendingStoreRequest) {
        switch request.kind {
        case .latest: downloadPreparation = MacDownloadPlan(name: request.app.trackName, app: request.app, version: request.version, replacing: request.replacing)
        case .versions: run("正在读取版本", retryAfterLogin: request) { let versions = try await model.versions(for: request.app); version = VersionSelection(app: request.app, versions: versions) }
        case .acquire: run("正在请求授权", retryAfterLogin: request) {
            let alreadyOwned = try await model.acquire(request.app)
            if let job = request.replacing {
                guard let owner = model.activeProfile(beta: false)?.owner else { throw LabError("请先登录 App Store。") }
                let plan = MacDownloadPlan(name: request.app.trackName, app: request.app, version: job.version, replacing: job)
                let added = queue.enqueue(plan.operation(owner: owner, decrypt: true))
                feedback = added ? "已加入任务队列。" : (queue.storageProblem ?? "队列中已有相同任务。")
                showHistory()
            } else {
                feedback = alreadyOwned
                    ? "当前账户已拥有 “\(request.app.trackName)” 的许可证，可以继续下载。"
                    : "已获取 “\(request.app.trackName)” 的免费授权。"
            }
        }
        }
    }
    private func focusSearch() {
        guard !deviceBusy else { return }
        if page == .history { searchFocus = .history }
        else if page == .store { searchFocus = .store }
        else { focusStoreOnAppear = true; page = .store }
    }
    private func refreshPage() {
        if page == .store { search() }
        else if page == .beta { loadTests() }
    }
    private func search() {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty && !searchLoading else { return }
        let country = model.country
        let token = searchRequest.begin()
        searchProblem = nil; searchLoading = true
        catalogTask = Task { @MainActor in
            defer { if searchRequest.finish(token) { searchLoading = false } }
            do {
                let found = try await AppCatalog.search(term, country: country)
                guard searchRequest.contains(token), model.country == country else { return }
                results = found; resultTerm = term; searched = true
                if !found.contains(where: { $0.id == selectedApp }) { selectedApp = nil }
            } catch {
                guard !Task.isCancelled && searchRequest.contains(token), model.country == country else { return }
                searchProblem = model.friendly(error)
            }
        }
    }
    private func loadTests() {
        guard let account = model.accounts.activeBeta, model.action == nil, !presentingSheet else { return }
        model.action = "正在读取测试目录"; testsProblem = nil; testsNeedReauth = false
        Task {
            defer { model.action = nil; continueWhenIdle() }
            do {
                let entries = try await model.betaCatalog()
                guard model.accounts.activeBeta == account else { return }
                tests = entries; testsLoaded = true
            } catch {
                guard model.accounts.activeBeta == account else { return }
                testsProblem = model.friendly(error)
                testsNeedReauth = (error as? BetaCatalogFailure)?.requiresReauthentication == true
            }
        }
    }
    private func run(_ title: String, retryAfterLogin: PendingStoreRequest? = nil,
                     operation: @escaping @MainActor () async throws -> Void) {
        guard model.action == nil else { return }
        if page == .history && (title.contains("下载") || title.contains("解密") || title.contains("导入")) { historyFilter = .all; historyQuery = "" }
        feedback = nil
        model.action = title
        Task {
            defer { model.action = nil; continueWhenIdle() }
            do { try await operation() } catch {
                if let request = retryAfterLogin, model.needsManualStoreLogin(error) {
                    pendingStoreRequest = request
                    messageNeedsLogin = true
                } else {
                    messageNeedsLogin = model.needsManualStoreLogin(error)
                }
                model.message = model.friendly(error)
            }
        }
    }
    private func updateVerificationPresentation() {
        if !model.askingCode { workspaceVerification = false; return }
        guard !workspaceVerification, !login, detail == nil, version == nil,
              downloadPreparation == nil, webFile == nil, removing == nil,
              model.message == nil, !MacCommandContext.hasModal else { return }
        workspaceVerification = true
    }
    private func continueWhenIdle() {
        // An explicitly requested download resumes before queued background work.
        guard model.action == nil, !presentingSheet, pendingStoreRequest == nil, detailAction == nil else { return }
        queue.startIfPossible()
        guard model.action == nil else { return }
        if MacCatalogLoading.shouldLoadBeta(visible: page == .beta, connected: model.betaConnected,
                    busy: false, loaded: testsLoaded, failed: testsProblem != nil) { loadTests() }
    }
    private func importIPA() {
        guard !deviceBusy else { return }; let panel = NSOpenPanel(); panel.allowedContentTypes = [UTType(filenameExtension: "ipa") ?? .data]; panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            guard url.pathExtension.lowercased() == "ipa" else { model.message = "请选择 .ipa 格式的应用包。"; return }
            queue.enqueueImport(url); showHistory()
            feedback = queue.storageProblem ?? "已加入导入队列。"
        }
    }
    private func export(_ url: URL, allowAccountDataRemoval: Bool = false) {
        let panel = NSSavePanel(); panel.nameFieldStringValue = url.lastPathComponent
        let removeAccountData = NSButton(checkboxWithTitle: L10n.text("移除 App Store 账户信息"), target: nil, action: nil)
        removeAccountData.state = .off
        removeAccountData.toolTip = L10n.text("移除 SC_Info，并清除 iTunesMetadata.plist 中的账户标识；原始解密包不变。")
        if allowAccountDataRemoval {
            panel.accessoryView = removeAccountData
        }
        if panel.runModal() == .OK, let destination = panel.url {
            let redact = allowAccountDataRemoval && removeAccountData.state == .on
            run("正在导出 IPA") {
                do {
                    try await Task.detached(priority: .userInitiated) {
                        if redact { try FairPlay.removingAccountData(source: url, destination: destination) }
                        else { try IPAFileExporter.copy(from: url, to: destination) }
                    }.value
                    feedback = redact
                        ? L10n.format("已导出脱敏 IPA “{0}”。", [destination.lastPathComponent])
                        : "已导出 “" + destination.lastPathComponent + "”。"
                } catch { throw LabError("无法导出文件，请检查目标位置和剩余存储。") }
            }
        }
    }
    private func shareRedacted(_ job: LocalJob) {
        run("正在生成脱敏 IPA") {
            let url = try await model.prepareRedacted(job)
            share(url)
        }
    }
    private func share(_ url: URL) {
        do { let share = try LANShareServer(file: url); server = share; webFile = url; share.start { result in DispatchQueue.main.async { switch result { case .success(let value): webURL = value; case .failure(let error): model.message = error.localizedDescription; stopWeb() } } } }
        catch { model.message = error.localizedDescription }
    }
    private func stopWeb() { server?.stop(); server = nil; webFile = nil; webURL = nil }
}

private struct HistoryTagFlowLayout: Layout {
    var spacing: CGFloat = 6
    private struct Row { var indices: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func rows(for subviews: Subviews, width: CGFloat) -> [Row] {
        var result: [Row] = []
        var current = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let proposed = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            if !current.indices.isEmpty && proposed > width {
                result.append(current)
                current = Row()
            }
            current.indices.append(index)
            current.width = current.indices.count == 1 ? size.width : current.width + spacing + size.width
            current.height = max(current.height, size.height)
        }
        if !current.indices.isEmpty { result.append(current) }
        return result
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let available = proposal.width ?? .infinity
        let rows = rows(for: subviews, width: available)
        let height = rows.reduce(CGFloat.zero) { $0 + $1.height } + CGFloat(max(0, rows.count - 1)) * spacing
        let idealWidth = rows.map(\.width).max() ?? 0
        return CGSize(width: available.isFinite ? available : idealWidth, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(for: subviews, width: bounds.width) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), anchor: .topLeading,
                                      proposal: ProposedViewSize(width: size.width, height: size.height))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }
}

private struct HistoryMetaTag: View {
    let icon: String
    let text: String
    let tint: Color
    var fill: Color = Color.primary.opacity(0.055)

    var body: some View {
        Label {
            Text(text).lineLimit(1)
        } icon: {
            Image(systemName: icon).font(.caption2.weight(.semibold))
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(tint)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(fill, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.primary.opacity(0.045), lineWidth: 0.5))
        .fixedSize(horizontal: true, vertical: true)
    }
}

private struct HistoryStatusPill: View {
    let text: String
    let tint: Color

    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(tint.opacity(0.10), in: Capsule())
            .overlay(Capsule().stroke(tint.opacity(0.16), lineWidth: 0.5))
            .fixedSize(horizontal: true, vertical: true)
    }
}

private struct HistoryAppIcon: View {
    let job: LocalJob
    let cachedIcon: URL?
    var size: CGFloat = 44

    var body: some View {
        if let cachedIcon, let image = NSImage(contentsOf: cachedIcon) {
            Image(nsImage: image).resizable().interpolation(.high).scaledToFill()
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5)
                }
                .accessibilityHidden(true)
        } else if let app = job.storeApp {
            AppArtwork(app: app, size: size)
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                    .fill(LinearGradient(colors: [tint, tint.opacity(0.68)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                Text(verbatim: monogram)
                    .font(.system(size: size * 0.42, weight: .bold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.92))
            }
            .frame(width: size, height: size)
            .overlay {
                RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.5)
            }
            .accessibilityHidden(true)
        }
    }

    private var monogram: String {
        String(job.name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1)).uppercased()
    }

    private var tint: Color {
        let palette: [Color] = [
            Color(red: 0.37, green: 0.34, blue: 0.58),
            Color(red: 0.45, green: 0.35, blue: 0.56),
            Color(red: 0.29, green: 0.40, blue: 0.55),
            Color(red: 0.28, green: 0.45, blue: 0.47)
        ]
        let index = job.name.unicodeScalars.reduce(0) { ($0 + Int($1.value)) % palette.count }
        return palette[index]
    }
}

private struct MacWebShareOptions: View {
    let choice: MacWebShareChoice
    let onStart: (Bool) -> Void
    let onCancel: () -> Void
    @State private var removeAccountData = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L10n.text("网页下载")).font(.title2.bold())
            Text(L10n.text(choice.decrypted.lastPathComponent)).foregroundStyle(.secondary)
            Toggle(L10n.text("移除 App Store 账户信息"), isOn: $removeAccountData)
            Text(L10n.text("移除 SC_Info，并清除 iTunesMetadata.plist 中的账户标识；原始解密包不变。"))
                .font(.caption).foregroundStyle(.secondary)
            Text(L10n.text("同一局域网的设备可下载此文件；关闭窗口即停止分享。"))
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button(L10n.text("取消")) { onCancel() }.keyboardShortcut(.cancelAction)
                Button(L10n.text("开启网页下载")) { onStart(removeAccountData) }
                    .buttonStyle(.borderedProminent).tint(historyPrimaryTint).keyboardShortcut(.defaultAction)
            }
        }.padding(28).frame(width: 520)
    }
}

@MainActor struct MacAccounts: View {
    @ObservedObject private var interfaceLanguage = InterfaceLanguagePreferences.shared
    @ObservedObject var model: LocalLab
    @Environment(\.dismiss) private var dismiss
    @Binding var beta: Bool
    let initialReauthEmail: String?
    @State private var email = ""
    @State private var password = ""
    @State private var code = ""
    @State private var reveal = false
    @State private var remember = false
    @State private var native = true
    @State private var sms = false
    @State private var storeSMS = false
    @State private var busy = false
    @State private var problem: String?
    @State private var diagnostic: String?
    @State private var addingAccount = false
    @State private var removingAccount = false
    @State private var success: String?
    private var profiles: [AppleProfile] { beta ? model.accounts.beta : model.accounts.store }
    private var service: String { beta ? "TestFlight" : "App Store" }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L10n.text("Apple 账户")).font(.title2.bold())
                        Text(L10n.text("管理 App Store 与 TestFlight 的登录状态和下载账户。"))
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(L10n.text("完成")) { dismiss() }
                        .keyboardShortcut(.cancelAction).disabled(busy)
                }
                Picker(L10n.text("服务"), selection: $beta) {
                    Text(L10n.text("App Store")).tag(false)
                    Text(L10n.text("TestFlight")).tag(true)
                }.pickerStyle(.segmented).disabled(busy)
            }.padding(.horizontal, 26).padding(.vertical, 22)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    AppLanguagePicker()
                    if addingAccount {
                        HStack {
                            Button { cancelAddAccount() } label: {
                                Label(L10n.text("返回账户列表"), systemImage: "chevron.left")
                            }.buttonStyle(.borderless).disabled(busy)
                            Spacer()
                        }
                        loginSection
                    } else {
                        accountsSection
                        if !beta { preferencesSection }
                    }
                    feedbackSection
                }.padding(.horizontal, 26).padding(.vertical, 22)
            }
        }.frame(width: 620, height: 720)
        .background(Color(nsColor: .windowBackgroundColor))
        .interactiveDismissDisabled(busy)
        .sheet(isPresented: $model.askingCode, onDismiss: { model.finishCode(nil) }) { MacVerification(model: model) }
        .onAppear {
            if let initialReauthEmail {
                prepareLogin(initialReauthEmail)
            } else {
                if email.isEmpty { email = model.activeProfile(beta: beta)?.email ?? "" }
                addingAccount = profiles.isEmpty
            }
        }
        .onChange(of: beta) {
            email = model.activeProfile(beta: beta)?.email ?? ""
            password = ""
            code = ""
            reveal = false
            remember = false
            sms = false
            storeSMS = false
            addingAccount = (beta ? model.accounts.beta : model.accounts.store).isEmpty
            problem = nil
            diagnostic = nil
            success = nil
        }
        .onChange(of: email) { password = ""; code = ""; reveal = false; storeSMS = false; problem = nil; diagnostic = nil; success = nil }
        .onDisappear { password = ""; code = ""; reveal = false }
        .confirmationDialog(L10n.format("移除当前 {0} 账户？", [L10n.text(service)]), isPresented: $removingAccount) {
            Button(L10n.text("移除账户"), role: .destructive) {
                do { try model.signOut(beta: beta); email = model.activeProfile(beta: beta)?.email ?? ""; password = ""; code = ""; addingAccount = false; success = "已移除该服务的账户。" }
                catch { show(error) }
            }
            Button(L10n.text("取消"), role: .cancel) { }
        } message: { Text(L10n.text("将移除此 App 保存的该服务会话；另一服务的账户、已下载 IPA 和凭据不受影响。")) }

    }

    private var accountsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeading(L10n.format("{0} 账户", [L10n.text(service)]),
                           detail: L10n.text("App Store 与 TestFlight 可使用不同账户。"))
            VStack(spacing: 10) {
                ForEach(profiles) { account in LocalizedScope {
                    accountRow(account)
                }}
                Button { prepareLogin("") } label: {
                    Label(L10n.format("添加 {0} 账户", [L10n.text(service)]), systemImage: "person.badge.plus")
                        .frame(maxWidth: .infinity)
                }.buttonStyle(.bordered)
            }
            if model.activeProfile(beta: beta) != nil {
                Button(L10n.text("移除此服务的当前账户…"), role: .destructive) { removingAccount = true }
                    .buttonStyle(.borderless).font(.callout)
            }
        }.disabled(busy || model.action != nil)
    }

    private func accountRow(_ account: AppleProfile) -> some View {
        let current = model.activeProfile(beta: beta)?.id == account.id
        return HStack(spacing: 14) {
            ZStack {
                Circle().fill(Color.accentColor.opacity(current ? 0.18 : 0.09))
                Text(account.email.first.map { String($0).uppercased() } ?? "A")
                    .font(.headline.weight(.semibold)).foregroundStyle(Color.accentColor)
            }.frame(width: 42, height: 42)
            VStack(alignment: .leading, spacing: 3) {
                Text(account.email).font(.body.weight(.medium)).lineLimit(1).truncationMode(.middle)
                Text(L10n.text(account.needsReauth == true ? "需重新登录" : current ? "当前下载账户" : "可切换"))
                    .font(.caption).foregroundStyle(account.needsReauth == true ? Color.orange : .secondary)
            }
            Spacer(minLength: 12)
            if current {
                Label(L10n.text("当前账户"), systemImage: "checkmark.circle.fill")
                    .font(.caption.weight(.medium)).foregroundStyle(.green)
            } else {
                Button(L10n.text("切换")) {
                    do {
                        try model.switchAccount(account.id, beta: beta)
                        addingAccount = false
                        email = account.email
                        password = ""
                        code = ""
                        reveal = false
                        problem = nil
                        diagnostic = nil
                        success = "已切换 \(service) 下载账户。"
                    } catch { show(error) }
                }.buttonStyle(.bordered)
            }
            Button(L10n.text("重新验证")) { prepareLogin(account.email) }.buttonStyle(.borderless)
        }
        .padding(14)
        .background(cardSurface)
    }

    private var loginSection: some View {
        panel {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "person.crop.circle.badge.plus")
                        .font(.title2).foregroundStyle(Color.accentColor).frame(width: 30)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(L10n.format("登录 {0}", [L10n.text(service)])).font(.headline)
                        Text(L10n.text("账户验证完成后，此服务即可用于下载与历史版本操作。"))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Divider()
                if !beta && model.storeNeedsReauth {
                    Label(L10n.text("当前 App Store 会话已失效，请重新登录。"), systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(.orange)
                }
                VStack(alignment: .leading, spacing: 7) {
                    fieldLabel("Apple 账户")
                    TextField("name@example.com", text: $email)
                        .textFieldStyle(.roundedBorder).textContentType(.username)
                }
                VStack(alignment: .leading, spacing: 7) {
                    HStack {
                        fieldLabel("密码")
                        Spacer()
                        if model.savedPassword(for: email) != nil {
                            Button(L10n.text("填入已保存密码")) { password = model.savedPassword(for: email) ?? "" }
                                .buttonStyle(.borderless).font(.caption)
                        }
                    }
                    HStack(spacing: 8) {
                        Group {
                            if reveal { TextField("", text: $password) }
                            else { SecureField("", text: $password) }
                        }.textFieldStyle(.roundedBorder)
                        Button { reveal.toggle() } label: {
                            Image(systemName: reveal ? "eye.slash" : "eye")
                        }.buttonStyle(.borderless)
                    }
                }
                Toggle(L10n.text("在此 Mac 保存密码"), isOn: $remember)
                verificationSection
                VStack(alignment: .leading, spacing: 7) {
                    fieldLabel("已有验证码（可留空）")
                    TextField("123456", text: $code).textFieldStyle(.roundedBorder).textContentType(.oneTimeCode)
                }
                Button { signIn() } label: {
                    HStack(spacing: 8) {
                        if busy { ProgressView().controlSize(.small) }
                        Text(L10n.text(busy ? "正在登录…" : "登录"))
                    }.frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).controlSize(.large)
                .disabled(busy || email.isEmpty || password.isEmpty)
                if beta {
                    Button(L10n.text("重建 TestFlight 会话")) {
                        busy = true
                        Task {
                            defer { busy = false }
                            do { try await model.retryBetaSession(email: email); problem = "会话已建立。" }
                            catch { show(error) }
                        }
                    }.buttonStyle(.borderless).disabled(busy || email.isEmpty)
                }
            }
        }
    }

    private var verificationSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            fieldLabel("验证方式")
            if !beta {
                Picker("", selection: $storeSMS) {
                    Text(L10n.text("受信任设备")).tag(false)
                    Text(L10n.text("短信验证码")).tag(true)
                }.pickerStyle(.segmented).labelsHidden()
            } else {
                Toggle(L10n.text("设备验证登录"), isOn: $native)
                if !native {
                    Picker("", selection: $sms) {
                        Text(L10n.text("自动选择")).tag(false)
                        Text(L10n.text("短信验证码")).tag(true)
                    }.pickerStyle(.segmented).labelsHidden()
                }
            }
        }
    }

    private var preferencesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeading(L10n.text("会话与地区"))
            panel {
                VStack(alignment: .leading, spacing: 14) {
                    Toggle(L10n.text("会话过期后自动重新登录"), isOn: $model.automaticStoreLogin)
                    Text(L10n.text("使用此 Mac 已保存的密码；需要验证码时提示输入，失败后停止自动尝试。"))
                        .font(.caption).foregroundStyle(.secondary)
                    Divider()
                    HStack {
                        Text(L10n.text("搜索地区"))
                        Spacer()
                        Picker("", selection: $model.region) {
                            Text(L10n.text("自动 · ") + L10n.text(Storefronts.name(model.automaticCountry))).tag("")
                            ForEach(Storefronts.regions, id: \.self) { country in
                                Text(L10n.text(Storefronts.name(country))).tag(country)
                            }
                        }.labelsHidden().frame(width: 220)
                    }
                }
            }
        }
    }

    @ViewBuilder private var feedbackSection: some View {
        if let success {
            statusCard(success, icon: "checkmark.circle.fill", color: .green)
        }
        if let problem {
            statusCard(problem, icon: "exclamationmark.triangle.fill", color: .red)
        }
        if let diagnostic, !diagnostic.isEmpty {
            panel {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "waveform.path.ecg").foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(L10n.text("诊断信息")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            Spacer()
                            Button(L10n.text("复制")) {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(diagnostic, forType: .string)
                            }.buttonStyle(.borderless).font(.caption)
                        }
                        Text(diagnostic).font(.caption.monospaced()).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    private func sectionHeading(_ title: String, detail: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(L10n.text(title)).font(.headline)
            if let detail { Text(L10n.text(detail)).font(.caption).foregroundStyle(.secondary) }
        }
    }

    private func fieldLabel(_ text: String) -> some View {
        Text(L10n.text(text)).font(.caption.weight(.medium)).foregroundStyle(.secondary)
    }

    private func statusCard(_ text: String, icon: String, color: Color) -> some View {
        Label(L10n.text(text), systemImage: icon)
            .font(.callout).foregroundStyle(color)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14).background(color.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
    }

    private var cardSurface: some View {
        RoundedRectangle(cornerRadius: 12)
            .fill(Color(nsColor: .controlBackgroundColor))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .stroke(Color(nsColor: .separatorColor).opacity(0.55), lineWidth: 1)
            }
    }

    private func panel<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content().padding(16).background(cardSurface)
    }
    private func prepareLogin(_ account: String) {
        email = account; password = ""; code = ""; reveal = false; remember = false; sms = false; storeSMS = false
        problem = nil; diagnostic = nil; success = nil; addingAccount = true
    }
    private func cancelAddAccount() {
        addingAccount = false
        password = ""
        code = ""
        reveal = false
        sms = false
        storeSMS = false
        problem = nil
        diagnostic = nil
    }
    private func show(_ error: Error) {
        problem = model.friendly(error, includingDiagnostic: false)
        diagnostic = (error as? StoreIssue)?.diagnostic
    }
    private func signIn() {
        let user = email, secret = password, service = beta, save = remember, useNative = native, initial = code, useSMS = sms, useStoreSMS = storeSMS
        busy = true; problem = nil; diagnostic = nil; success = nil
        Task { defer { busy = false }; do { try await model.login(email: user, password: secret, beta: service, initialCode: initial, betaSMS: useSMS, nativeBeta: service && useNative, storeSMS: !service && useStoreSMS); if save { try model.savePassword(secret, for: user) }; password = ""; code = ""; addingAccount = false; success = "\(service ? "TestFlight" : "App Store") 账户已登录。" } catch { show(error) } }
    }
}

@MainActor struct MacVerification: View {
    @ObservedObject private var interfaceLanguage = InterfaceLanguagePreferences.shared
    @ObservedObject var model: LocalLab
    @State private var code = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(spacing: 12) {
                Image(systemName: "lock.shield").font(.system(size: 38, weight: .light)).foregroundStyle(.tint)
                Text(L10n.text("双重认证")).font(.title2.bold())
                Text(L10n.text(model.pickingBetaPhone ? "选择用于接收验证码的受信任号码。" : "输入受信任设备上显示或短信收到的 6 位验证码。"))
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }.frame(maxWidth: .infinity)
            if model.pickingBetaPhone {
                Text(L10n.text("选择短信接收号码"))
                ForEach(Array(model.codePhones.enumerated()), id: \.element.id) { index, phone in LocalizedScope { Button(L10n.text(phone.displayNumber.isEmpty ? "受信任号码 \(index + 1)" : phone.displayNumber)) { model.selectBetaPhone(phone.id) }  }}
                if model.betaCanUseTrustedDevice { Button(L10n.text("改用受信任设备")) { model.selectBetaPhone(0) } }
            } else {
                VerificationCodeField(code: $code, submit: submitCode)
                    .frame(maxWidth: .infinity).disabled(model.codeDeliveryBusy)
                Button(action: submitCode) { Text(L10n.text("继续")).frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                    .disabled(code.count != 6 || model.codeDeliveryBusy).keyboardShortcut(.defaultAction)
            }
            if model.storeCodeDelivery {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let wait = max(0, Int(ceil(model.nextCodeRequest.timeIntervalSince(context.date))))
                    VStack(alignment: .leading, spacing: 10) {
                        Text(L10n.text("如需短信验证码，请取消本次验证，返回账户设置并开启「使用短信验证码」后重新登录。"))
                            .font(.caption).foregroundStyle(.secondary)
                        Button(L10n.text("重新发送到受信任设备")) { model.requestStoreCode(method: .trustedDevice) }
                        if wait > 0 { Text(L10n.format("{0} 秒后可重发", [L10n.value(wait)])).font(.caption) }
                    }.disabled(model.codeDeliveryBusy || wait > 0)
                }
                if model.codeDeliveryBusy { ProgressView(L10n.text("正在请求验证码…")).controlSize(.small) }
                if let message = model.codeDeliveryMessage {
                    Text(L10n.text(message)).font(.caption).foregroundStyle(model.codeDeliveryFailed ? Color.red : Color.secondary)
                }
            }
            Button(L10n.text("取消")) { model.finishCode(nil) }.keyboardShortcut(.cancelAction).frame(maxWidth: .infinity)
        }.padding(32).frame(width: 420)
    }
    private func submitCode() {
        guard code.count == 6, code.allSatisfy({ $0.isASCII && $0.isNumber }), !model.codeDeliveryBusy else { return }
        model.finishCode(code)
    }
}

@MainActor struct MacVersionPicker: View {
    @ObservedObject private var interfaceLanguage = InterfaceLanguagePreferences.shared
    @ObservedObject var model: LocalLab
    let selection: VersionSelection
    let download: (String?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var selected = ""
    @State private var manual = ""
    @State private var query = ""
    @State private var names: [String: String] = [:]
    @State private var nameRequest = LatestViewRequest()
    @State private var nameRequestTarget: String?
    @State private var loading = false
    @State private var problem: String?
    private var ids: [String] { selection.versions.ids.filter { query.isEmpty || $0.contains(query) || (names[$0]?.localizedCaseInsensitiveContains(query) ?? false) } }
    private var target: String? {
        let value = manual.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty { return selected.isEmpty ? nil : selected }
        return value.allSatisfy { $0.isASCII && $0.isNumber } ? value : nil
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            AppListingLabel(app: selection.app)
            Text(L10n.text("历史版本")).font(.title2.bold())
            TextField(L10n.text("筛选版本号或版本 ID"), text: $query).textFieldStyle(.roundedBorder)
            List(ids, id: \.self) { id in
                Button { selected = id; manual = "" } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 5) {
                            if let name = names[id] { Text(L10n.text("版本 ") + L10n.text(name)).font(.headline) }
                            Text(L10n.text("版本 ID ") + L10n.text(id)).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if id == selection.versions.latest { Text(L10n.text("最新版")).font(.caption).foregroundStyle(.secondary) }
                        if selected == id { Image(systemName: "checkmark.circle.fill").foregroundStyle(.blue) }
                    }.padding(.vertical, 4).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }.frame(minHeight: 200)
            TextField(L10n.text("或输入版本 ID"), text: $manual).textFieldStyle(.roundedBorder)
            if !manual.isEmpty && target == nil { Text(L10n.text("版本 ID 只能包含数字。")).font(.caption).foregroundStyle(.red) }
            if loading { ProgressView(L10n.text("正在读取版本号…")) }
            if let problem { Text(L10n.text(problem)).font(.callout).foregroundStyle(.red) }
            HStack {
                Button(L10n.text("取消")) { dismiss() }.keyboardShortcut(.cancelAction); Spacer()
                Button(L10n.text("读取版本号")) { if let target { Task { await readName(target) } } }.disabled(target == nil || loading)
                Button(L10n.text("下载所选版本")) { if let target { download(target) } }.disabled(target == nil || loading).buttonStyle(.borderedProminent)
            }
        }.padding(24).frame(width: 560, height: 640)
        .task {
            if let latest = selection.versions.latest, let name = selection.app.version,
               Storefronts.country(for: model.activeProfile(beta: false)?.storefront) == model.country { names[latest] = name }
        }
        .task(id: selected) { if !selected.isEmpty && names[selected] == nil { await readName(selected) } }
        .onChange(of: target) {
            if nameRequestTarget != target { nameRequest.invalidate(); loading = false; problem = nil }
        }
        .onDisappear { nameRequest.invalidate() }
    }
    private func readName(_ id: String) async {
        let token = nameRequest.begin()
        nameRequestTarget = id
        loading = true; problem = nil
        defer { if nameRequest.finish(token) { loading = false } }
        do {
            let name = try await model.versionName(id, for: selection.app)
            guard !Task.isCancelled && nameRequest.contains(token) && target == id else { return }
            if let name, !name.isEmpty { names[id] = name }
            else { problem = "此版本暂未提供版本号。" }
        } catch {
            if !Task.isCancelled && nameRequest.contains(token) && target == id { problem = model.friendly(error) }
        }
    }
}
