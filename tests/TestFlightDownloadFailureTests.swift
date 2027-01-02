import Foundation

@main struct TestFlightDownloadFailureTests {
    static func main() {
        let secret = "private-account@example.invalid cookie=SECRET"
        let cases: [(String, Int32, String, String)] = [
            ("TestFlight request rejected (HTTP 403) " + secret, -5, "session HTTP 403", "重新验证"),
            ("TestFlight session creation rejected (HTTP 503) " + secret, -8, "request HTTP 503", "稍后重试"),
            ("TestFlight reported an API error " + secret, -6, "api", "仍可访问该测试版本"),
            ("TestFlight returned no available iOS build " + secret, -4, "no-build", "没有可下载的未过期 iOS 测试版本"),
            ("TestFlight returned incomplete install metadata " + secret, -7, "install-metadata", "安装信息不完整"),
            ("Transport unwrap requires hardware20 and dpInfo88 " + secret, -3, "dp-info", "传输参数格式不受支持"),
            ("Transport metadata does not produce an IPA " + secret, -3, "transport-invalid", "测试包校验失败"),
            ("IPA download failed (HTTP 403, network error -1009) " + secret, -2, "cdn HTTP 403 network -1009", "检查网络"),
            ("IPA bundle differs from the requested application " + secret, -3, "package", "结构校验失败"),
            ("Cannot write the IPA to disk " + secret, -9, "storage", "可用存储"),
        ]
        for (raw, code, diagnostic, messagePart) in cases {
            let result = TestFlightDownloadFailure.diagnose(raw, code: code)
            precondition(result.diagnostic == "testflight-download/" + diagnostic, "\(raw): \(result.diagnostic)")
            precondition(result.message.contains(messagePart), "\(raw): \(result.message)")
            precondition(!result.message.contains("example.invalid") && !result.message.contains("SECRET"))
            precondition(!result.diagnostic.contains("example.invalid") && !result.diagnostic.contains("SECRET"))
        }
        let unknown = TestFlightDownloadFailure.diagnose(secret, code: -12)
        precondition(unknown.diagnostic == "testflight-download/failure -12")
        precondition(unknown.message == "TestFlight 下载未完成。")
        precondition(!unknown.message.contains(secret))
        print("PASS TestFlight download diagnostics: stage mapping and raw error exclusion")
    }
}
