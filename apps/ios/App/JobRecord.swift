import Foundation
import CryptoKit

enum Flow: String, CaseIterable, Identifiable {
    case store = "App Store", beta = "TestFlight", local = "本地 IPA"
    var id: String { rawValue }
}

struct DownloadProgress: Equatable {
    var received: Int64 = 0
    var total: Int64 = 0
    var transferring = false
    var preparingPackage = false

    var fraction: Double? {
        guard total > 0 else { return nil }
        return min(1, Double(received) / Double(total))
    }

    /// Parallel transfers may report staged bytes before falling back to a
    /// contiguous resume point. Keep the display monotonic for the same file
    /// and keep the finishing state from flashing back to "fetching info".
    static func reconciled(received rawReceived: Int64, total rawTotal: Int64,
                           transferring rawTransferring: Bool, preparingPackage rawPreparing: Bool,
                           previous: DownloadProgress?) -> DownloadProgress {
        let rawReceived = max(0, rawReceived)
        let rawTotal = max(0, rawTotal)
        let total = rawTotal > 0 ? rawTotal : previous?.total ?? 0
        var received = rawReceived

        if total > 0, previous?.total == total {
            received = max(received, previous?.received ?? 0)
        }

        let finishing = previous?.transferring == true && !rawTransferring && !rawPreparing && total > 0
        let wasPreparing = previous?.preparingPackage == true && total > 0
        let complete = total > 0 && received >= total
        let preparing = rawPreparing || finishing || wasPreparing || complete
        if total > 0 { received = min(received, total) }

        return DownloadProgress(received: received, total: total,
                                transferring: rawTransferring && !preparing,
                                preparingPackage: preparing)
    }
}

struct PackageDigest: Codable, Equatable, Sendable {
    let sizeBytes: Int64
    let sha256: String

    static func compute(at url: URL) throws -> PackageDigest {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        var sizeBytes: Int64 = 0
        while true {
            let chunk = try handle.read(upToCount: 1_048_576) ?? Data()
            if chunk.isEmpty { break }
            sizeBytes += Int64(chunk.count)
            hasher.update(data: chunk)
        }
        let sha256 = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        return PackageDigest(sizeBytes: sizeBytes, sha256: sha256)
    }
}

struct LocalJob: Codable, Identifiable {
    let id: UUID
    let name: String
    let source: String
    var state: State
    var note: String?
    var credentialOwner: String?
    var version: String?
    var storeApp: AppResult?
    var betaBundle: String?
    var originalComplete: Bool?
    var appVersion: String? = nil
    var buildVersion: String? = nil
    var originalDigest: PackageDigest? = nil

    var flow: Flow? { Flow(rawValue: source) }
    var versionTitle: String? {
        guard let appVersion else { return nil }
        return buildVersion.map { "\(appVersion) (\($0))" } ?? appVersion
    }
    var needsStoreLicense: Bool {
        flow == .store && note?.hasPrefix("当前账户没有此 App 的授权。") == true
    }
    var retryBetaBundle: String? {
        guard flow == .beta else { return nil }
        return betaBundle ?? (Self.isBundleID(name) ? name : nil)
    }

    static func isBundleID(_ value: String) -> Bool {
        value.range(of: #"^[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+$"#, options: .regularExpression) != nil
    }

    // Compatibility: legacy records gain a marker after inspecting the local ZIP directory.
    func recovered(originalIsComplete: Bool) -> LocalJob {
        var copy = self
        copy.originalComplete = originalIsComplete
        if state == .downloading || state == .decrypting {
            copy.state = .failed
            copy.note = originalIsComplete
                ? "上次任务中断，完整原包已保留，可以继续解密。"
                : "上次下载或导入中断，原包不完整，请重新下载或导入。"
        }
        return copy
    }

    enum State: String, Codable {
        case downloading, imported, decrypting, ready, failed
        var title: String {
            switch self {
            case .downloading: return "下载中"
            case .imported: return "原始 IPA 已保存"
            case .decrypting: return "解密中"
            case .ready: return "解密完成"
            case .failed: return "处理未完成"
            }
        }
    }
}


enum JobListFilter: String, CaseIterable, Identifiable {
    case all = "全部", active = "进行中", pending = "待处理", completed = "已完成"
    var id: String { rawValue }
    func includes(_ job: LocalJob, query: String = "") -> Bool {
        let stateMatches: Bool
        switch self {
        case .all: stateMatches = true
        case .active: stateMatches = job.state == .downloading || job.state == .decrypting
        case .pending: stateMatches = job.state == .imported || job.state == .failed
        case .completed: stateMatches = job.state == .ready
        }
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return stateMatches && (term.isEmpty || [job.name, job.source, job.appVersion ?? "", job.buildVersion ?? "",
            job.version ?? "", job.storeApp?.bundleId ?? "", job.betaBundle ?? ""].contains { $0.localizedStandardContains(term) })
    }
}
