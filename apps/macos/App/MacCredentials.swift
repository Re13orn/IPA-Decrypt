import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor struct MacCredentials: View {
    @ObservedObject private var interfaceLanguage = InterfaceLanguagePreferences.shared
    @ObservedObject var model: LocalLab
    @Binding var incomingFile: URL?
    @Binding var selected: UUID?
    let extractLocal: () -> Void
    let extractDevice: () -> Void
    let useCredentials: () -> Void
    var continuationTitle: String? = nil
    @State private var query = ""
    @State private var importing = false
    @State private var pendingFile: URL?
    @State private var status: String?

    private var groups: [CredentialGroup] {
        CredentialGroup.make(records: model.credentials, accounts: model.credentialOwners).compactMap { group in
            guard !query.isEmpty else { return group }
            let accountMatches = group.title.localizedStandardContains(query)
            let records = group.records.filter { accountMatches || $0.displayName.localizedStandardContains(query) || $0.fingerprint.localizedStandardContains(query) }
            return !records.isEmpty || accountMatches ? CredentialGroup(owner: group.owner, records: records) : nil
        }
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L10n.format("{0} 个凭据 · {1} 个账户标签", [L10n.value(model.credentials.count), String(describing: Set(model.credentials.compactMap(\.owner)).count)])).font(.headline)
                    Text(L10n.text("解密时自动按许可证匹配；账户标签用于归类。")).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Menu(L10n.text("获取凭据")) {
                    Button(L10n.text("从这台 Mac 提取模型"), systemImage: "desktopcomputer", action: extractLocal)
                    Button(L10n.text("从越狱设备提取凭据"), systemImage: "iphone.and.arrow.forward", action: extractDevice)
                }
                if !model.credentials.isEmpty { Button(L10n.text(continuationTitle ?? (model.jobs.isEmpty ? "下载或导入 IPA" : "选择 IPA 解密")), systemImage: "lock.open", action: useCredentials) }
                Button(L10n.text("导入已有凭据"), systemImage: "plus") { pendingFile = nil; importing = true }.buttonStyle(.borderedProminent)
            }.padding()
            Divider()
            if model.credentials.isEmpty {
                ContentUnavailableView {
                    Label(L10n.text("获取用于解密的凭据"), systemImage: "key")
                } description: {
                    Text(L10n.text("这台 Mac 已安装商店中的 iPhone / iPad App，可尝试本机提取；有越狱设备可提取 credential.bin。"))
                } actions: {
                    Button(L10n.text("从本机提取"), action: extractLocal).buttonStyle(.borderedProminent)
                    Button(L10n.text("从越狱设备提取"), action: extractDevice)
                }
            } else {
            HSplitView {
                VStack(spacing: 0) {
                    TextField(L10n.text("搜索 Apple ID、名称或指纹"), text: $query).textFieldStyle(.roundedBorder).padding(12)
                    if groups.isEmpty {
                        ContentUnavailableView(L10n.text("没有匹配的凭据"), systemImage: "magnifyingglass", description: Text(L10n.text("尝试其他 Apple ID、名称或指纹。")))
                    }
                    List(selection: $selected) {
                        ForEach(groups) { group in LocalizedScope {
                            Section {
                                if group.records.isEmpty { Text(L10n.text("尚无凭据")).font(.caption).foregroundStyle(.secondary) }
                                ForEach(group.records) { item in LocalizedScope {
                                    VStack(alignment: .leading, spacing: 5) {
                                        Label((item.label?.isEmpty == false ? item.displayName : L10n.text(item.displayName)), systemImage: item.isEnrollment ? "desktopcomputer" : "key")
                                        Text(L10n.text(item.formatName)).font(.caption).foregroundStyle(.secondary)
                                        Text(item.fingerprint).font(.caption.monospaced()).foregroundStyle(.secondary)
                                        if model.credentials.contains(where: { $0.id != item.id && $0.data == item.data }) {
                                            Text(L10n.text("其他归属下也有相同内容")).font(.caption2).foregroundStyle(.secondary)
                                        }
                                    }.padding(.vertical, 5).tag(item.id)
                                 }}
                            } header: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(L10n.text(group.title)).textCase(nil)
                                    Text(L10n.format("{0} 个凭据", [L10n.value(group.records.count)])).font(.caption2)
                                }
                            }
                         }}
                    }.listStyle(.sidebar)
                }.frame(minWidth: 270, idealWidth: 330, maxWidth: 420)
                Group {
                    if let selected, let record = model.credentials.first(where: { $0.id == selected }) {
                        CredentialDetail(model: model, record: record) { status = $0 }
                            .id(record.id)
                    } else {
                        ContentUnavailableView(L10n.text("选择一个凭据"), systemImage: "key", description: Text(L10n.text("左侧按 Apple ID 列出凭据，未绑定的凭据单独显示。")))
                    }
                }.frame(minWidth: 400, maxWidth: .infinity, maxHeight: .infinity)
            }
            }
            if let status { Divider(); Text(L10n.text(status)).font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(10) }
        }
        .sheet(isPresented: $importing, onDismiss: { pendingFile = nil }) {
            CredentialImportSheet(model: model, incoming: pendingFile) { id in selected = id; query = ""; status = "凭据已保存。" }
        }
        .onAppear { if selected == nil { selected = model.credentials.first?.id }; receiveIncoming() }
        .onChange(of: incomingFile) { receiveIncoming() }
        .onChange(of: model.credentials.map(\.id)) {
            if !model.credentials.contains(where: { $0.id == selected }) { selected = model.credentials.first?.id }
        }
    }
    private func receiveIncoming() {
        guard let url = incomingFile else { return }
        pendingFile = url; incomingFile = nil; importing = true
    }
}

@MainActor private struct CredentialDetail: View {
    @ObservedObject private var interfaceLanguage = InterfaceLanguagePreferences.shared
    @ObservedObject var model: LocalLab
    let record: FairPlayCredential
    let status: (String) -> Void
    @State private var reveal = false
    @State private var name = ""
    @State private var assigning = false
    @State private var deleting = false
    @State private var showMetadata = false
    @State private var showVerification = false

    private var matching: [FairPlayCredential] { model.credentials.filter { $0.id != record.id && $0.data == record.data } }
    var body: some View {
        Form {
            Section {
                Label((record.label?.isEmpty == false ? record.displayName : L10n.text(record.displayName)), systemImage: record.isEnrollment ? "desktopcomputer" : "key.fill").font(.title2.bold())
                Text(L10n.text(record.formatName)).font(.callout).foregroundStyle(.secondary)
                LabeledContent(L10n.text("归属 Apple ID"), value: L10n.text(record.owner ?? "未绑定"))
                Button(L10n.text("更改归属 Apple ID…")) { assigning = true }
                TextField(L10n.text("名称或备注"), text: $name, prompt: Text(L10n.text("例如：常用 App 凭据、测试版凭据")))
                Button(L10n.text("保存名称")) { attempt { try model.renameCredential(record.id, label: name) } }
                    .disabled(name == (record.label ?? ""))
            }
            Section(L10n.text("凭据内容")) {
                if record.isEnrollment {
                    LabeledContent(L10n.text("格式"), value: L10n.text("Mac FairPlay 注册模型"))
                    LabeledContent(L10n.text("大小"), value: L10n.text("\(record.data.count) 字节"))
                    if let selector = record.enrollmentSelector { LabeledContent(L10n.text("许可证 user / key"), value: L10n.text(selector)).font(.callout.monospaced()) }
                    if let app = record.sourceApp { LabeledContent(L10n.text("验证应用"), value: L10n.text(app)) }
                    LabeledContent(L10n.text("明文哈希校验"), value: L10n.text(record.plaintextVerified == true ? "已通过" : "待使用匹配 IPA 验证"))
                    Button(L10n.text("导出本机模型…"), systemImage: "square.and.arrow.up") { export() }
                    Text(L10n.text("模型按实际许可证匹配；Apple ID 仅用于管理归属。模型不是 16 字节 credential.bin，不能转换为该格式使用。")).font(.caption).foregroundStyle(.secondary)
                } else {
                HStack {
                    Text(L10n.text(reveal ? record.hex : "••••••••••••••••••••••••••••••••"))
                        .font(.body.monospaced()).textSelection(.enabled).lineLimit(2)
                    Spacer()
                    Button { reveal.toggle() } label: { Image(systemName: reveal ? "eye.slash" : "eye") }
                        .help(L10n.text(reveal ? "隐藏十六进制" : "查看十六进制"))
                }
                HStack {
                    Button(L10n.text("复制十六进制"), systemImage: "doc.on.doc") {
                        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(record.hex, forType: .string)
                        status("已复制 32 位十六进制凭据。")
                    }
                    Button(L10n.text("导出 credential.bin…"), systemImage: "square.and.arrow.up") { export() }
                }
                Text(L10n.text("16 字节凭据可写成 32 位十六进制字符。这里的文本与 credential.bin 保存的是同一份数据，可用于粘贴导入。")).font(.caption).foregroundStyle(.secondary)
                }
            }
            Section {
                DisclosureGroup(L10n.text("来源与识别信息"), isExpanded: $showMetadata) {
                LabeledContent(L10n.text("SHA-256 短指纹"), value: L10n.text(record.fingerprint)).font(.callout.monospaced())
                Text(L10n.text("短指纹用于识别相同内容，不是凭据本身。")).font(.caption).foregroundStyle(.secondary)
                LabeledContent(L10n.text("来源"), value: L10n.text(record.origin ?? "旧版凭据，来源未记录"))
                if let date = record.addedAt { LabeledContent(L10n.text("添加时间"), value: L10n.text(date.formatted(.dateTime.year().month(.abbreviated).day().hour().minute().locale(L10n.locale)))) }
                else { LabeledContent(L10n.text("添加时间"), value: L10n.text("旧版数据，时间未知")) }
                if !matching.isEmpty {
                    let owners = matching.map { L10n.text($0.owner ?? "未绑定") }.sorted()
                    Text(L10n.format("相同内容也保存在：{0}", [L10n.joined(owners)]))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Text(L10n.text("Apple ID 归属是你设置的管理标签，不能据此判断许可证适用性。同一账户可能需要多个凭据或模型。")).font(.caption).foregroundStyle(.secondary)
            }
            }
            Section {
                DisclosureGroup(L10n.text("许可证校验记录"), isExpanded: $showVerification) {
                if let proofs = record.verifiedLicenses, !proofs.isEmpty {
                    ForEach(Array(proofs.enumerated()), id: \.offset) { _, proof in LocalizedScope {
                        LabeledContent(L10n.text("实际触发 App"), value: L10n.text(proof.appName + " · " + proof.bundleID))
                        LabeledContent(L10n.text("目标许可证"), value: L10n.text("user " + proof.user + " / key " + proof.key)).font(.callout.monospaced())
                        if proof.triggerKey != proof.key { LabeledContent(L10n.text("同账户触发许可证 key"), value: L10n.text(proof.triggerKey)).font(.callout.monospaced()) }
                     }}
                    Text(L10n.text("提取结果已通过以上目标 IPA 的许可证校验。user / key 是许可证选择标识，不是凭据内容。")).font(.caption).foregroundStyle(.secondary)
                } else {
                    Text(L10n.text("尚未记录目标许可证校验。此记录的账户归属为手动标签或旧版数据，不能据此证明实际来源账户。")).foregroundStyle(.secondary)
                }
            }
            }
            Section { Button(L10n.text("删除此凭据…"), systemImage: "trash", role: .destructive) { deleting = true } }
        }.formStyle(.grouped)
        .onAppear { name = record.label ?? "" }
        .onChange(of: record.label) { name = record.label ?? "" }
        .onDisappear { reveal = false }
        .sheet(isPresented: $assigning) { CredentialAssignment(model: model, record: record, status: status) }
        .alert(L10n.text("删除此凭据记录？"), isPresented: $deleting) {
            Button(L10n.text("取消"), role: .cancel) { }
            Button(L10n.text("删除"), role: .destructive) { attempt { try model.removeCredential(record.id) } }
        } message: { Text(L10n.format("将从本机凭据库移除“{0}”（{1}）。", [(record.label?.isEmpty == false ? record.displayName : L10n.text(record.displayName)), record.owner ?? L10n.text("未绑定")])) }
    }
    private func attempt(_ operation: () throws -> Void) { do { try operation(); status("更改已保存。") } catch { status(model.friendly(error)) } }
    private func export() {
        let panel = NSSavePanel(); panel.nameFieldStringValue = (record.isEnrollment ? "fairplay-model-" : "credential-") + String(record.fingerprint.prefix(8)) + ".bin"
        if panel.runModal() == .OK, let url = panel.url {
            attempt { try record.data.write(to: url, options: .atomic); try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path) }
        }
    }
}

@MainActor private struct CredentialAssignment: View {
    @ObservedObject private var interfaceLanguage = InterfaceLanguagePreferences.shared
    @ObservedObject var model: LocalLab
    let record: FairPlayCredential
    let status: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var selected: String?
    @State private var custom = ""
    @State private var problem: String?
    private var target: String? {
        let typed = custom.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return typed.isEmpty ? selected : typed
    }
    private var duplicate: Bool { model.credentials.contains { $0.id != record.id && $0.owner == target && $0.data == record.data } }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L10n.text("更改凭据归属")).font(.title2.bold())
            Text((record.label?.isEmpty == false ? record.displayName : L10n.text(record.displayName))).foregroundStyle(.secondary)
            Picker(L10n.text("Apple ID"), selection: $selected) {
                Text(L10n.text("未绑定")).tag(nil as String?)
                ForEach(model.credentialOwners, id: \.self) { localizedItem in LocalizedScope { Text(L10n.text(localizedItem)).tag(Optional(localizedItem))  }}
            }
            TextField(L10n.text("或输入其他 Apple ID"), text: $custom).textFieldStyle(.roundedBorder)
            if duplicate { Text(L10n.text("目标账户已保存相同内容。保存后合并这两条重复记录，保留目标账户现有记录。")).font(.callout).foregroundStyle(.orange) }
            if let problem { Text(L10n.text(problem)).foregroundStyle(.red) }
            HStack { Button(L10n.text("取消")) { dismiss() }.keyboardShortcut(.cancelAction); Spacer(); Button(L10n.text(duplicate ? "确认合并归属" : "保存归属")) {
                do {
                    if let target, target.contains(where: \.isWhitespace) { throw LabError("Apple ID 不能包含空格。") }
                    try model.moveCredential(record.id, to: target)
                    status(duplicate ? "重复内容已合并到目标账户。" : "凭据归属已更新。")
                    dismiss()
                } catch { problem = model.friendly(error) }
            }.buttonStyle(.borderedProminent) }
        }.padding(24).frame(width: 500).onAppear { selected = record.owner }
    }
}

@MainActor private struct CredentialImportSheet: View {
    @ObservedObject private var interfaceLanguage = InterfaceLanguagePreferences.shared
    @ObservedObject var model: LocalLab
    let incoming: URL?
    let saved: (UUID) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var owner: String?
    @State private var hex = ""
    @State private var label = ""
    @State private var reading = false
    @State private var problem: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L10n.text("导入 FairPlay 凭据")).font(.title2.bold())
            Picker(L10n.text("归属 Apple ID"), selection: $owner) {
                Text(L10n.text("未绑定")).tag(nil as String?)
                ForEach(model.credentialOwners, id: \.self) { localizedItem in LocalizedScope { Text(L10n.text(localizedItem)).tag(Optional(localizedItem))  }}
            }
            TextField(L10n.text("名称或备注（可选）"), text: $label).textFieldStyle(.roundedBorder)
            Button(L10n.text(incoming == nil
                             ? "选择 credential.bin 或本机模型…"
                             : L10n.format("导入收到的 {0}", [incoming!.lastPathComponent])),
                   systemImage: "doc.badge.plus") {
                if let incoming { importFile(incoming) }
                else { let panel = NSOpenPanel(); panel.allowedContentTypes = [.data]; if panel.runModal() == .OK, let url = panel.url { importFile(url) } }
            }.disabled(reading)
            Divider()
            Text(L10n.text("或粘贴 32 位十六进制凭据")).font(.headline)
            SecureField(L10n.text("支持 0x 前缀与空格"), text: $hex).textFieldStyle(.roundedBorder)
            Text(L10n.text("credential.bin 为 16 字节，对应 32 个十六进制字符。Mac 本机模型请通过文件导入。")).font(.caption).foregroundStyle(.secondary)
            if let problem { Text(L10n.text(problem)).foregroundStyle(.red) }
            if reading { ProgressView(L10n.text("正在读取…")) }
            HStack {
                Button(L10n.text("取消")) { dismiss() }.disabled(reading).keyboardShortcut(.cancelAction)
                Spacer()
                Button(L10n.text("保存十六进制凭据")) {
                    do { let id = try model.addCredential(hex: hex, owner: owner); finish(id: id) }
                    catch { problem = model.friendly(error) }
                }.buttonStyle(.borderedProminent).disabled(reading || hex.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(24).frame(width: 540)
        .onAppear { owner = model.activeProfile(beta: false)?.owner ?? model.activeProfile(beta: true)?.owner }
    }
    private func finish(id: UUID) {
        guard let record = model.credentials.first(where: { $0.id == id }) else { return }
        do {
            if !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { try model.renameCredential(record.id, label: label) }
            saved(record.id); hex = ""; dismiss()
        } catch { problem = model.friendly(error) }
    }
    private func importFile(_ url: URL) {
        reading = true
        Task {
            defer { reading = false }
            do {
                let data = try await Task.detached {
                    let access = url.startAccessingSecurityScopedResource(); defer { if access { url.stopAccessingSecurityScopedResource() } }
                    if (try url.resourceValues(forKeys: [.fileSizeKey])).fileSize == 16 { return try CredentialFileReader.read(url) }
                    let data = try MacEnrollment.readModel(url); _ = try MacEnrollment.inspect(data, resources: MacEnrollment.resources()); return data
                }.value
                let id = data.count == 16 ? try model.addCredential(data, owner: owner) : try model.addEnrollmentModel(data, owner: owner, origin: "模型文件导入")
                finish(id: id)
            }
            catch { problem = model.friendly(error) }
        }
    }
}
