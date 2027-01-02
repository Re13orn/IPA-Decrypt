import Foundation

struct Beta: Identifiable {
    let id, name: String

    static func catalog(_ data: Data) throws -> [Beta] {
        var found: [String: Beta] = [:]
        func visit(_ value: Any, appID: String? = nil, name: String? = nil) {
            if let list = value as? [Any] { for item in list { visit(item, appID: appID, name: name) }; return }
            guard let info = value as? [String: Any] else { return }
            let localID = ["appAdamId", "adamId", "appId"].compactMap { key -> String? in
                guard let value = info[key] else { return nil }
                if let string = value as? String, !string.isEmpty { return string }
                return (value as? NSNumber)?.stringValue
            }.first
            let ownID = localID ?? appID
            let ownName = ["appName", "name", "title"].compactMap { info[$0] as? String }.first
            let title = localID != nil || appID == nil ? ownName ?? name : name ?? ownName
            if let bundle = (info["bundleId"] ?? info["bundleIdentifier"]) as? String,
               bundle.range(of: #"^[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+$"#, options: .regularExpression) != nil, ownID != nil {
                found[bundle] = Beta(id: bundle, name: title ?? bundle)
            }
            for child in info.values { visit(child, appID: ownID, name: title) }
        }
        visit(try JSONSerialization.jsonObject(with: data))
        return found.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

struct TestFlightDownloadDiagnosis: Equatable {
    let message: String
    let diagnostic: String
}

enum TestFlightDownloadFailure {
    static func text(_ raw: String, code: Int32) -> String {
        let result = diagnose(raw, code: code)
        return result.message + "\n诊断：" + result.diagnostic
    }

    static func diagnose(_ raw: String, code: Int32) -> TestFlightDownloadDiagnosis {
        let lower = raw.lowercased()
        let status = httpStatus(raw)
        let statusSuffix = status.map { " HTTP \($0)" } ?? ""
        if lower.contains("session creation rejected") || lower.contains("request rejected") {
            if status == 401 || status == 403 {
                return TestFlightDownloadDiagnosis(
                    message: "TestFlight 会话已失效，请在账户设置中重新验证。",
                    diagnostic: "testflight-download/session HTTP \(status ?? 401)")
            }
            return TestFlightDownloadDiagnosis(
                message: "TestFlight 下载请求未完成，请稍后重试。",
                diagnostic: "testflight-download/request" + statusSuffix)
        }
        if lower.contains("reported an api error") {
            return TestFlightDownloadDiagnosis(
                message: "TestFlight 拒绝了下载请求，请确认当前账户仍可访问该测试版本。",
                diagnostic: "testflight-download/api")
        }
        if lower.contains("no available ios build") {
            return TestFlightDownloadDiagnosis(
                message: "当前账户没有可下载的未过期 iOS 测试版本。",
                diagnostic: "testflight-download/no-build")
        }
        if lower.contains("incomplete install metadata") {
            return TestFlightDownloadDiagnosis(
                message: "TestFlight 返回的安装信息不完整，可能受 Apple 服务调整影响。",
                diagnostic: "testflight-download/install-metadata")
        }
        if lower.contains("dpinfo88") || lower.contains("transport unwrap requires hardware20") {
            return TestFlightDownloadDiagnosis(
                message: "TestFlight 返回的传输参数格式不受支持，可能受 Apple 服务调整影响。",
                diagnostic: "testflight-download/dp-info")
        }
        if lower.contains("does not produce an ipa") {
            return TestFlightDownloadDiagnosis(
                message: "TestFlight 测试包校验失败。",
                diagnostic: "testflight-download/transport-invalid")
        }
        if lower.contains("ipa download failed") || lower.contains("ipa download rejected") ||
            lower.contains("invalid ipa transfer size") || lower.contains("ipa download size differs") {
            let network = networkErrorCode(raw).map { " network \($0)" } ?? ""
            return TestFlightDownloadDiagnosis(
                message: "下载 TestFlight 测试包失败，请检查网络后重试。",
                diagnostic: "testflight-download/cdn" + statusSuffix + network)
        }
        if lower.contains("cannot create") || lower.contains("cannot write") ||
            lower.contains("cannot open") || lower.contains("cannot finalize") ||
            lower.contains("cannot read") || lower.contains("output already exists") ||
            lower.contains("cannot move") {
            return TestFlightDownloadDiagnosis(
                message: "无法在设备上保存 TestFlight 下载文件，请检查可用存储后重试。",
                diagnostic: "testflight-download/storage")
        }
        if lower.contains("bundle differs") || lower.contains("sinf") ||
            lower.contains("ipa member") || lower.contains("ipa manifest") ||
            lower.contains("ipa executable") || lower.contains("invalid ipa") ||
            lower.contains("zip") || lower.contains("apple zip") {
            return TestFlightDownloadDiagnosis(
                message: "TestFlight 测试包结构校验失败。",
                diagnostic: "testflight-download/package")
        }
        return TestFlightDownloadDiagnosis(
            message: "TestFlight 下载未完成。",
            diagnostic: "testflight-download/failure \(code)")
    }

    private static func httpStatus(_ text: String) -> Int? {
        guard let match = text.range(of: #"\bHTTP ([1-5][0-9]{2})\b"#, options: .regularExpression) else { return nil }
        let value = text[match].split(separator: " ").last.map(String.init) ?? ""
        return Int(value)
    }

    private static func networkErrorCode(_ text: String) -> Int? {
        guard let match = text.range(of: #"\bnetwork error (-?[0-9]{1,6})\b"#, options: .regularExpression) else { return nil }
        let value = text[match].split(separator: " ").last.map(String.init) ?? ""
        return Int(value)
    }
}

