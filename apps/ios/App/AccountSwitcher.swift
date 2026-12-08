import SwiftUI

/// Selects an existing session for one service; adding and reauthentication stay in account management.
@MainActor struct ServiceAccountMenu: View {
    @ObservedObject private var interfaceLanguage = InterfaceLanguagePreferences.shared
    @ObservedObject var model: LocalLab
    let beta: Bool
    let manage: () -> Void
    private var service: String { beta ? "TestFlight" : "App Store" }
    private var profiles: [AppleProfile] { beta ? model.accounts.beta : model.accounts.store }
    private var active: AppleProfile? { model.activeProfile(beta: beta) }

    var body: some View {
        Group {
            if profiles.isEmpty {
                Button(action: manage) { accountLabel }.buttonStyle(.plain)
            } else {
                Menu {
                    ForEach(profiles) { profile in LocalizedScope {
                        Button {
                            do {
                                try model.switchAccount(profile.id, beta: beta)
                                if profile.needsReauth == true { manage() }
                            } catch { model.message = model.friendly(error) }
                        } label: {
                            Label(profile.email + (profile.needsReauth == true ? L10n.text(" · 需重新登录") : ""),
                                  systemImage: active?.id == profile.id ? "checkmark.circle.fill" : "person.crop.circle")
                        }
                     }}
                    Divider()
                    Button(L10n.format("管理 {0} 账户…", [L10n.value(service)]), systemImage: "person.crop.circle.badge.plus", action: manage)
                } label: { accountLabel }
            }
        }
        .disabled(model.action != nil || model.automaticStoreLoginStatus != nil)
        .accessibilityLabel(L10n.format("{0} 下载账户：{1}", [L10n.text(service), active?.email ?? L10n.text("未选择")]))
        .accessibilityHint(L10n.text("切换此服务的账户，不影响另一个服务"))
    }
    private var accountLabel: some View {
        HStack(spacing: 10) {
            Image(systemName: beta ? "paperplane" : "person.crop.circle").foregroundStyle(.secondary).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(L10n.format("{0} 下载账户", [L10n.text(service)])).font(.caption).foregroundStyle(.secondary)
                Text(L10n.text(active?.email ?? "选择或登录账户")).font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 4)
            if active?.needsReauth == true {
                Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange).accessibilityLabel(L10n.text("需要重新登录"))
            }
            #if os(iOS)
            Image(systemName: profiles.isEmpty ? "chevron.right" : "chevron.up.chevron.down").font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
            #endif
        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
    }
}
