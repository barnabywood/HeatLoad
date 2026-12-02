import SwiftUI
import MessageUI

struct DiagnosticReport: Identifiable {
    let id = UUID()
    let url: URL
}

struct DiagnosticReportView: View {
    let report: DiagnosticReport
    @Environment(\.dismiss) private var dismiss
    @State private var showingMail = false
    @State private var mailError = false
    private let supportEmail = "app.inventory.me@gmail.com"

    private var previewText: String {
        String(((try? String(contentsOf: report.url, encoding: .utf8)) ?? "").prefix(24_000))
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AppTheme.iOSBackground.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        HStack(spacing: 12) {
                            Image(systemName: "flame.fill")
                                .font(.system(size: 30))
                                .foregroundStyle(AppTheme.ember)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Sauna Log")
                                    .font(AppTheme.titleFont(24))
                                Text(L10n.string("diagnostics.title"))
                                    .font(AppTheme.accentFont(14))
                                    .foregroundStyle(AppTheme.sand.opacity(0.8))
                            }
                        }
                        Text(L10n.string("diagnostics.description"))
                            .font(AppTheme.bodyFont(15))
                            .fixedSize(horizontal: false, vertical: true)

                        VStack(alignment: .leading, spacing: 14) {
                            Label(L10n.string("diagnostics.privacy_title"), systemImage: "hand.raised.fill")
                                .font(AppTheme.accentFont(15))
                                .foregroundStyle(AppTheme.steam)
                            Text(L10n.string("diagnostics.privacy"))
                                .font(AppTheme.bodyFont(13))
                                .foregroundStyle(AppTheme.sand.opacity(0.85))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(AppTheme.card, in: RoundedRectangle(cornerRadius: 16))

                        if MFMailComposeViewController.canSendMail() {
                            Button { showingMail = true } label: {
                                Label(L10n.string("diagnostics.email"), systemImage: "envelope.fill")
                                    .font(AppTheme.accentFont(15))
                                    .frame(maxWidth: .infinity)
                                    .padding(16)
                                    .background(AppTheme.ember, in: RoundedRectangle(cornerRadius: 14))
                            }
                            .buttonStyle(.plain)
                        }
                        ShareLink(item: report.url, subject: Text("Sauna Log diagnostics"), message: Text("Sauna Log support: \(supportEmail)")) {
                            Label(L10n.string("diagnostics.share"), systemImage: "square.and.arrow.up")
                                .font(AppTheme.accentFont(15))
                                .frame(maxWidth: .infinity)
                                .padding(16)
                                .background(AppTheme.steam.opacity(0.25), in: RoundedRectangle(cornerRadius: 14))
                        }
                        .buttonStyle(.plain)
                        Text(supportEmail)
                            .font(AppTheme.bodyFont(12))
                            .foregroundStyle(AppTheme.sand.opacity(0.8))
                            .textSelection(.enabled)
                        if mailError {
                            Text(L10n.string("diagnostics.mail_failed"))
                                .font(AppTheme.bodyFont(13))
                                .foregroundStyle(AppTheme.sand)
                        }
                        DisclosureGroup(L10n.string("diagnostics.preview")) {
                            Text(L10n.string("diagnostics.preview_note"))
                                .font(AppTheme.bodyFont(12))
                                .foregroundStyle(AppTheme.sand.opacity(0.75))
                            Text(previewText)
                                .font(.caption.monospaced())
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .font(AppTheme.accentFont(14))
                        .padding(16)
                        .background(AppTheme.card, in: RoundedRectangle(cornerRadius: 16))
                    }
                    .padding(20)
                }
            }
            .foregroundStyle(AppTheme.sand)
            .tint(AppTheme.steam)
            .toolbarBackground(AppTheme.charcoal, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.string("diagnostics.close")) { dismiss() }
                        .font(AppTheme.accentFont(15))
                        .tint(AppTheme.sand)
                }
            }
            .sheet(isPresented: $showingMail) {
                DiagnosticMailComposer(report: report, recipient: supportEmail) { failed in
                    mailError = failed
                    showingMail = false
                }
            }
        }
    }
}

private struct DiagnosticMailComposer: UIViewControllerRepresentable {
    let report: DiagnosticReport
    let recipient: String
    let completed: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(completed: completed) }
    func makeUIViewController(context: Context) -> MFMailComposeViewController {
        let composer = MFMailComposeViewController()
        composer.mailComposeDelegate = context.coordinator
        composer.setToRecipients([recipient])
        composer.setSubject("Sauna Log diagnostic report")
        composer.setMessageBody("Please describe what happened and what you were doing:\n\n", isHTML: false)
        if let data = try? Data(contentsOf: report.url) {
            composer.addAttachmentData(data, mimeType: "text/plain", fileName: report.url.lastPathComponent)
        }
        return composer
    }
    func updateUIViewController(_ controller: MFMailComposeViewController, context: Context) {}
    final class Coordinator: NSObject, MFMailComposeViewControllerDelegate {
        let completed: (Bool) -> Void
        init(completed: @escaping (Bool) -> Void) { self.completed = completed }
        func mailComposeController(_ controller: MFMailComposeViewController, didFinishWith result: MFMailComposeResult, error: Error?) {
            completed(error != nil || result == .failed)
        }
    }
}
