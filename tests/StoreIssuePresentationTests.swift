import Foundation

@main struct StoreIssuePresentationTests {
    static func main() {
        let base = "Apple 未完成此请求。"
        let diagnostic = "acquire/request Apple 2059"
        let issue = StoreIssue(message: base, diagnostic: diagnostic, requiresAccountAction: false)
        precondition(!issue.requiresLogin)
        precondition(StoreIssue(message: base, diagnostic: diagnostic, requiresAccountAction: false, requiresLogin: true).requiresLogin)
        let shown = StoreIssuePresentation.message(issue.message, diagnostic: issue.diagnostic)
        precondition(shown == base + "\n诊断：" + diagnostic)
        precondition(shown.hasSuffix("\n诊断：" + diagnostic))
        precondition(!shown.contains("example.invalid") && !shown.contains("token"))
        precondition(StoreIssuePresentation.message(base, diagnostic: diagnostic, includingDiagnostic: false) == base)
        precondition(StoreIssuePresentation.message(base, diagnostic: nil) == base)
        precondition(StoreIssuePresentation.message(base, diagnostic: "  \n ") == base)
        print("PASS store issue presentation: visible redacted diagnostic, no duplicate inline rendering")
    }
}
