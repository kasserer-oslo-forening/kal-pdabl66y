import SwiftUI

/// Innholdet i «Utsett»-menyen (kontekstmeny og meny i e-posten)
struct SnoozeMenuItems: View {
    let item: MailItem
    var after: () -> Void = {}
    @EnvironmentObject var mail: MailStore

    var body: some View {
        if mail.snoozeDate(for: item) != nil {
            Button { mail.unsnooze(item); after() } label: {
                Label("Avbryt utsettelse", systemImage: "clock.badge.xmark")
            }
        } else {
            ForEach(SnoozeOption.options()) { option in
                Button { mail.snooze(item, until: option.date); after() } label: {
                    Label("\(option.title) (\(option.whenText))", systemImage: option.icon)
                }
            }
        }
    }
}

/// Spør når e-posten skal utsettes til (etter sveip)
struct SnoozeDialog: ViewModifier {
    @Binding var item: MailItem?
    @EnvironmentObject var mail: MailStore

    func body(content: Content) -> some View {
        content.confirmationDialog("Utsett til", isPresented: Binding(
            get: { item != nil }, set: { if !$0 { item = nil } }), titleVisibility: .visible, presenting: item
        ) { target in
            ForEach(SnoozeOption.options()) { option in
                Button("\(option.title) – \(option.whenText)") {
                    mail.snooze(target, until: option.date)
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                }
            }
            Button("Avbryt", role: .cancel) {}
        }
    }
}
