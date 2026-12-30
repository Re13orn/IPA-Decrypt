import Foundation

struct StoreIssue: LocalizedError {
    let message: String
    let diagnostic: String?
    let requiresAccountAction: Bool
    let requiresLogin: Bool

    init(message: String, diagnostic: String?, requiresAccountAction: Bool, requiresLogin: Bool = false) {
        self.message = message
        self.diagnostic = diagnostic
        self.requiresAccountAction = requiresAccountAction
        self.requiresLogin = requiresLogin
    }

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
