import Foundation

struct StoreIssue: LocalizedError {
    let message: String
    let diagnostic: String?
    let requiresAccountAction: Bool
    var errorDescription: String? { message }
}

enum StoreIssuePresentation {
    static func message(_ message: String, diagnostic: String?, includingDiagnostic: Bool = true) -> String {
        guard includingDiagnostic, let diagnostic else { return message }
        let detail = diagnostic.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !detail.isEmpty else { return message }
        return message + "\n诊断：" + detail
    }
}
