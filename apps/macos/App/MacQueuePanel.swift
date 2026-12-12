import SwiftUI

@MainActor struct MacQueuePanel: View {
    @ObservedObject private var interfaceLanguage = InterfaceLanguagePreferences.shared
    @ObservedObject var model: LocalLab
    @ObservedObject var queue: MacProcessingQueue
    let prepareCredentials: (LocalJob) -> Void
    let manageAccount: (MacQueuedOperation) -> Void
    @State private var expanded = true

    private var title: String {
        let failed = queue.operations.filter { $0.state == .failed }.count
        if queue.pendingCount > 0 {
            let pending = L10n.format("任务队列 · {0} 项待执行", [L10n.value(queue.pendingCount)])
            return failed > 0 ? pending + L10n.format(" · {0} 项需处理", [L10n.value(failed)]) : pending
        }
        return queue.activeID != nil
            ? L10n.text("任务队列 · 正在处理")
            : L10n.format("任务队列 · {0} 项需处理", [L10n.value(failed)])
    }
    private func status(_ operation: MacQueuedOperation) -> String {
        if let message = operation.problem ?? queue.waitingReason(operation) { return message }
        let stage = operation.state == .running
            ? L10n.text(operation.stage)
            : L10n.format("排队 · {0}", [L10n.text(operation.stage)])
        guard operation.kind != .decrypt else { return stage }
        return operation.decryptAfterwards
            ? L10n.format("{0} → 解密", [stage])
            : L10n.format("{0} · 仅保存原包", [stage])
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                DisclosureGroup(isExpanded: $expanded) { EmptyView() } label: {
                    Text(L10n.text(title)).font(.headline)
                }.fixedSize()
                Spacer()
                Button(L10n.text(queue.paused ? "继续队列" : "暂停队列"), systemImage: queue.paused ? "play" : "pause") {
                    queue.setPaused(!queue.paused)
                }.help(L10n.text("暂停后，当前步骤完成并保存文件；其他任务等待继续。"))
            }
            if let problem = queue.storageProblem { Label(L10n.text(problem), systemImage: "exclamationmark.circle").foregroundStyle(.red) }
            if expanded {
                ScrollView {
                    VStack(spacing: 12) {
                        ForEach(queue.operations) { operation in LocalizedScope {
                            HStack(spacing: 12) {
                                if operation.state == .running { ProgressView().controlSize(.small) }
                                else { Image(systemName: operation.state == .failed ? "exclamationmark.circle" : "clock").foregroundStyle(.secondary) }
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(operation.name).font(.callout.weight(.medium)).lineLimit(1)
                                    Text(L10n.text(status(operation)))
                                        .font(.caption).foregroundStyle(operation.state == .failed ? .red : .secondary).lineLimit(2)
                                        .help(L10n.text(operation.problem ?? queue.waitingReason(operation) ?? operation.stage)).textSelection(.enabled)
                                    if let owner = operation.owner { Text(L10n.text(operation.stage) + L10n.text(" · ") + L10n.text(owner)).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }
                                }
                                Spacer()
                                if operation.state == .failed {
                                    if operation.kind == .decrypt, let id = operation.jobID, let job = model.jobs.first(where: { $0.id == id }) {
                                        Button(L10n.text("更换凭据")) { prepareCredentials(job) }
                                    }
                                    Button(L10n.text("重试")) { queue.retry(operation.id) }
                                }
                                if operation.state == .running, operation.kind == .store {
                                    if model.canCancelActiveDownload {
                                        Button(L10n.text("取消下载"), role: .destructive) { model.cancelActiveDownload() }
                                    } else {
                                        Label(L10n.text("正在取消下载…"), systemImage: "hourglass")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                if operation.state == .pending, queue.waitingReason(operation) != nil {
                                    if operation.kind == .decrypt, let jobID = operation.jobID, let job = model.jobs.first(where: { $0.id == jobID }) {
                                        Button(L10n.text("获取凭据")) { prepareCredentials(job) }
                                    } else { Button(L10n.text("选择账户…")) { manageAccount(operation) }.disabled(model.action != nil) }
                                }
                                if operation.state != .running {
                                    Button(L10n.text(operation.state == .failed ? "移除" : "取消")) { queue.remove(operation.id) }
                                        .help(L10n.text("仅移除队列项，保留已保存的 IPA 和处理记录。"))
                                } else if operation.kind != .decrypt && operation.decryptAfterwards {
                                    Button(L10n.text("停止后续解密")) { queue.stopFollowingDecryption(operation.id) }
                                        .help(L10n.text("当前下载或导入仍会完成，原包会保留。"))
                                }
                            }
                            if operation.id != queue.operations.last?.id { Divider() }
                         }}
                    }.padding(.vertical, 4)
                }.frame(height: min(CGFloat(queue.operations.count) * 76, 210))
            }
        }.padding(16).background(.bar)
    }
}
