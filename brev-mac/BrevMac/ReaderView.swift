import SwiftUI
import SwiftMail
import WebKit

/// Høyre kolonne: viser valgt e-post, eller hvor mange som er valgt
struct ReaderContainer: View {
    @EnvironmentObject var mail: MailStore
    @EnvironmentObject var state: MacState

    var body: some View {
        let selected = state.selection.compactMap { mail.item($0) }
        if selected.count == 1, let item = selected.first {
            MacSamtaleView(item: item)
                .id(item.id)
                .overlay(alignment: .bottomLeading) { LenkeStatus(lenke: state.svevendeLenke) }
                .animation(.easeOut(duration: 0.12), value: state.svevendeLenke)
        } else if selected.count > 1 {
            ContentUnavailableView("\(selected.count) e-poster valgt", systemImage: "tray.full",
                                   description: Text("Bruk menyen E-post eller høyreklikk for å arkivere, slette eller feste alle."))
        } else {
            ContentUnavailableView("Ingen e-post valgt", systemImage: "envelope")
        }
    }
}

/// Hvor lenken du holder musa over går, nederst til venstre som i Safari (Tor 3.12.2026)
struct LenkeStatus: View {
    let lenke: String?
    var body: some View {
        if let lenke {
            Text(lenke)
                .font(.callout)
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(.separator))
                .padding(10)
                .frame(maxWidth: 700, alignment: .leading)
                .allowsHitTesting(false)
                .transition(.opacity)
        }
    }
}

struct ReaderView: View {
    let item: MailItem
    /// Åpnet i eget vindu (dobbeltklikk): arkiver/slett lukker vinduet
    var iEgetVindu = false
    /// Del av samtalevisningen (Tor 3.12.2026): ingen egen rulling, emne eller verktøylinje,
    /// HTML-en får full høyde og ruller med resten av samtalen
    var iSamtale = false
    /// I samtalen: verktøylinja hører til den valgte e-posten
    var verktøylinje = true
    /// I samtalen: lukket kort (avsender, dato og første linje); klikk åpner
    var åpen = true
    var onVeksle: (() -> Void)? = nil
    /// I en samtale med flere e-poster: den siterte historikken skjules, som på iPhone (Tor 4.12.2026)
    var skjulHistorikk = false
    @State private var visHistorikk = false
    @Environment(\.dismiss) private var lukkVindu
    @EnvironmentObject var mail: MailStore
    @EnvironmentObject var accounts: AccountStore
    @EnvironmentObject var state: MacState
    @Environment(\.openWindow) private var openWindow
    /// «Send til Fiken» holder på
    @State private var senderFiken = false
    @State private var message: Message?
    @State private var loadError: String?
    /// Alle mottakerne vist (standard: samlet til én linje)
    @State private var visMottakere = false
    @State private var lagerGjøremål = false
    /// Avmeldingslenke trykket i e-posten: spør først, og vis hvordan det gikk (Tor 3.12.2026)
    @State private var avmeldLenke: URL?
    @State private var visAvmeldResultat = false
    @ObservedObject private var avmelder = Unsubscriber.shared
    /// Gjøremålet til e-posten, fra knappen i verktøylinja (Tor 3.12.2026)
    @State private var visGjoremal = false
    @EnvironmentObject var tasks: TaskStore
    /// Raden i samtalen musa står over (viser Svar/Videresend for den e-posten)
    @State private var svevendeDel: MailItem.ID?
    @EnvironmentObject var settings: SettingsStore

    /// Alle e-postene i samtalen denne e-posten hører til (bare denne hvis den står alene)
    /// Med e-poster fra Sendt, så svarene dine (også fra Spark eller Gmail) står i samtalen (Tor 2.12.2026).
    /// Nyeste først.
    private var samtale: [MailItem] {
        let alle = MailStore.collapseThreads(mail.visibleItems).members
        var liste = alle.values.first(where: { $0.contains { $0.id == item.id } }) ?? [item]
        var sett = Set(liste.map { $0.info.messageId?.description ?? $0.id })
        for t in mail.thread(for: item) where sett.insert(t.info.messageId?.description ?? t.id).inserted {
            liste.append(t)
        }
        return liste.sorted { $0.date > $1.date }
    }

    private static func erMin(_ i: MailItem) -> Bool {
        MailItem.egneAdresser.contains(i.senderAddress.lowercased())
    }

    /// Det nyeste i samtalen, når det er nyere enn e-posten du ser på (f.eks. svaret ditt)
    private var nyereISamtalen: MailItem? {
        guard let nyeste = samtale.first, nyeste.id != item.id, nyeste.date > item.date else { return nil }
        return nyeste
    }

    var body: some View {
        Group {
            if iSamtale && !åpen {
                lukketKort
            } else {
                VStack(spacing: 0) {
                    header
                    if !iSamtale { Divider() }
                    content
                }
            }
        }
        .background(iSamtale ? AnyShapeStyle(Color.clear) : AnyShapeStyle(BackgroundStyle()))
        .modifier(BetingetVerktøylinje(vis: verktøylinje) { verktøy })
        .sheet(isPresented: $lagerGjøremål) { MacTaskSheet(item: item, message: message) }
        .overlay(alignment: .bottomLeading) { if iEgetVindu { LenkeStatus(lenke: state.svevendeLenke) } }
        .confirmationDialog("Meld deg av e-poster fra \(item.senderName)?",
                            isPresented: Binding(get: { avmeldLenke != nil }, set: { if !$0 { avmeldLenke = nil } }),
                            titleVisibility: .visible) {
            Button("Meld av") {
                let url = avmeldLenke
                avmeldLenke = nil
                Task {
                    await avmelder.unsubscribe(item, info: item.info, clicked: url)
                    visAvmeldResultat = true
                }
            }
            Button("Åpne avmeldingssiden") {
                if let url = avmeldLenke { openWindow(id: "nettleser", value: url) }
                avmeldLenke = nil
            }
            Button("Avbryt", role: .cancel) { avmeldLenke = nil }
        } message: {
            Text("Brev melder deg av i bakgrunnen, uten å åpne nettsiden.")
        }
        .alert(avmeldTittel, isPresented: $visAvmeldResultat) {
            if case .needsPage(let side) = avmelder.status[item.id] {
                Button("Åpne siden") { openWindow(id: "nettleser", value: side) }
            }
            Button("OK", role: .cancel) {}
        } message: {
            Text(avmeldTekst)
        }
        .task {
            // Sendt hentes (på nytt hvis gammel), så svarene dine står i samtalen
            if !iSamtale || verktøylinje { Task { await mail.preloadSentIfNeeded() } }
            do {
                let loaded = try await mail.message(for: item)
                message = loaded
                await mail.scanIfNeeded(item, loaded)
            } catch {
                loadError = MailStore.describe(error)
            }
        }
    }

    /// Lukket e-post i samtalen: avsender, dato og første linje, som i Spark og på iPhone
    private var lukketKort: some View {
        Button { onVeksle?() } label: {
            HStack(alignment: .top, spacing: 10) {
                Avatar(name: item.senderName, key: item.senderAddress.isEmpty ? item.senderName : item.senderAddress, size: 30)
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(Self.erMin(item) ? "Du" : item.senderName)
                            .fontWeight(item.isSeen ? .medium : .bold)
                        if Self.erMin(item) {
                            Image(systemName: "paperplane.fill").font(.caption).foregroundStyle(.green)
                        }
                        Spacer()
                        Text(DateText.list(item.date)).font(.callout).foregroundStyle(.secondary)
                    }
                    Text(item.preview ?? "").font(.callout).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Vis e-posten")
    }

    @ToolbarContentBuilder
    private var verktøy: some ToolbarContent {
            ToolbarItemGroup {
                Button { compose { .reply(item, $0, all: false) } } label: {
                    Label("Svar", systemImage: "arrowshape.turn.up.left")
                }
                .help("Svar (⌘R)")
                Button { compose { .reply(item, $0, all: true) } } label: {
                    Label("Svar alle", systemImage: "arrowshape.turn.up.left.2")
                }
                .help(item.andreMottakere.isEmpty ? "Bare du fikk denne e-posten" : "Svar alle (⇧⌘R)")
                .disabled(item.andreMottakere.isEmpty)
                Button { compose { .forward(item, $0) } } label: {
                    Label("Videresend", systemImage: "arrowshape.turn.up.right")
                }
                .help("Videresend (⇧⌘F)")
            }
            ToolbarSpacer(.fixed)
            ToolbarItemGroup {
                if Fiken.looksLikeInvoice(item) {
                    // Viser at den sender, og at den er sendt (Tor 4.12.2026: ingen respons på knappen)
                    Button {
                        senderFiken = true
                        Task { await mail.sendToFiken(item); senderFiken = false }
                    } label: {
                        let _ = mail.fikenSent
                        Label(senderFiken ? "Sender til Fiken …" : Fiken.sentDate(item) == nil ? "Send til Fiken" : "Sendt til Fiken",
                              systemImage: senderFiken ? "hourglass" : Fiken.sentDate(item) == nil ? "doc.text.magnifyingglass" : "checkmark.circle")
                    }
                    .disabled(senderFiken)
                    .help(senderFiken ? "Henter vedleggene og sender …" : "Send fakturaen til Fiken")
                }
                Button { remove { for i in samtale { await mail.archive(i) } } } label: {
                    Label("Arkiver", systemImage: "archivebox")
                }
                .help("Arkiver (⌃⌘A)")
                Button { remove { for i in samtale { await mail.trash(i) } } } label: {
                    Label("Slett", systemImage: "trash")
                }
                .help("Slett (⌘⌫)")
                Button { Task { await mail.toggleFlag(item) } } label: {
                    Label(item.isFlagged ? "Løsne" : "Fest", systemImage: item.isFlagged ? "pin.slash" : "pin")
                }
                .help(item.isFlagged ? "Løsne" : "Fest")
                Menu {
                    Button("Skriv ut …") { Task { await MacUtskrift.skrivUt(item, message) } }
                        .keyboardShortcut("p")
                    Button("Lagre som PDF …") { Task { await MacUtskrift.lagrePDF(item, message) } }
                } label: {
                    Label("Skriv ut", systemImage: "printer")
                }
                .help("Skriv ut eller lagre som PDF (⌘P)")
                Button { state.ruleBuilderItem = item } label: {
                    Label("Lag regel", systemImage: "wand.and.stars")
                }
                .help("Lag en regel for e-poster som denne – Claude foreslår mønsteret")
                // Har e-posten et gjøremål: oransje knapp med poengene, klikk for å se det (Tor 3.12.2026)
                if let t = tasks.task(for: item) {
                    Button { visGjoremal = true } label: {
                        Label(t.isOpen ? "Gjøremål +\(t.pts ?? 10)" : "Gjøremål (gjort)",
                              systemImage: t.done == true ? "checklist.checked" : "checklist")
                            .labelStyle(.titleAndIcon)
                    }
                    .tint(t.isOpen ? .orange : .green)
                    .buttonStyle(.borderedProminent)
                    .help(t.t)
                    .popover(isPresented: $visGjoremal, arrowEdge: .bottom) {
                        MacGjoremalPopover(task: t, kanArkivere: t.isOpen && t.gjentar != true && item.folder == "INBOX") {
                            visGjoremal = false
                            state.fjern(samtale.filter { $0.folder == "INBOX" }.isEmpty ? [item] : samtale.filter { $0.folder == "INBOX" }) { await mail.archive($0) }
                        }
                    }
                } else {
                    Button { lagerGjøremål = true } label: {
                        Label("Gjøremål", systemImage: "checklist")
                    }
                    .help("Lag et gjøremål i gjørelista fra denne e-posten")
                }
                Menu {
                    if mail.snoozeDate(for: item) != nil {
                        Button("Avbryt utsettelse") { mail.unsnooze(item) }
                    } else {
                        ForEach(SnoozeOption.options()) { option in
                            Button("\(option.title) (\(option.whenText))") {
                                mail.snooze(item, until: option.date)
                                state.selection = []
                            }
                        }
                    }
                } label: {
                    Label("Utsett", systemImage: "clock")
                }
                .help("Utsett")
            }
        }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !iSamtale {
                Text(item.subject)
                    .font(.title2.weight(.semibold))
                    .textSelection(.enabled)
            }
            // Øverst og godt synlig: har du (eller noen andre) svart etter denne? (Tor 2.12.2026)
            // I samtalevisningen står svarene under hverandre, så der trengs den ikke.
            if !iSamtale, let nyere = nyereISamtalen {
                Button { state.selection = [nyere.id] } label: {
                    HStack(spacing: 10) {
                        Image(systemName: Self.erMin(nyere) ? "arrowshape.turn.up.left.circle.fill" : "envelope.badge.fill")
                            .font(.title2)
                            .foregroundStyle(Self.erMin(nyere) ? Color.green : Theme.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(Self.erMin(nyere) ? "Du svarte \(DateText.list(nyere.date))" : "Nyere svar fra \(nyere.senderName) \(DateText.list(nyere.date))")
                                .font(.callout.weight(.semibold))
                            Text(nyere.preview ?? nyere.subject).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                        }
                        Spacer()
                        Text("Vis").font(.callout.weight(.medium)).foregroundStyle(Theme.accent)
                    }
                    .padding(10)
                    .background((Self.erMin(nyere) ? Color.green : Theme.accent).opacity(0.12),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            HStack(alignment: .top, spacing: 10) {
                Avatar(name: item.senderName, key: item.senderAddress.isEmpty ? item.senderName : item.senderAddress, size: 38)
                    .onTapGesture { onVeksle?() }
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        MacSenderName(item: item)
                        Text(item.senderAddress).foregroundStyle(.secondary)
                    }
                    .textSelection(.enabled)
                    .contextMenu { if let fra = item.sender { PersonMeny(adresse: fra, nyEpost: nyEpost) } }
                    // Mottakerne er samlet til én linje som standard, som i Mail; klikk for å se alle (Tor 3.12.2026).
                    // Hvert navn kan da klikkes: kopier adressen, ny e-post, legg til i Kontakter.
                    let til = MailItem.all(item.info.toAddresses)
                    let kopi = MailItem.all(item.info.ccAddresses)
                    if visMottakere {
                        if !til.isEmpty { MacMottakerLinje(etikett: "Til", adresser: til, nyEpost: nyEpost) }
                        if !kopi.isEmpty { MacMottakerLinje(etikett: "Kopi", adresser: kopi, nyEpost: nyEpost) }
                        Button("Skjul mottakere") { withAnimation(.snappy) { visMottakere = false } }
                            .buttonStyle(.link).font(.callout)
                    } else if !til.isEmpty || !kopi.isEmpty {
                        Button { withAnimation(.snappy) { visMottakere = true } } label: {
                            HStack(spacing: 4) {
                                Text(mottakerSammendrag(til + kopi))
                                    .foregroundStyle(item.andreMottakere.isEmpty ? Color.secondary : Theme.accent)
                                    .fontWeight(item.andreMottakere.isEmpty ? .regular : .medium)
                                Image(systemName: "chevron.down").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
                            }
                            .lineLimit(1)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .font(.callout)
                        .help("Vis alle mottakerne")
                    }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                    Text(DateText.long.string(from: item.date)).font(.callout).foregroundStyle(.secondary)
                    if let acc = accounts.account(item.accountID), accounts.active.count > 1 {
                        Label(acc.label, systemImage: "circle.fill")
                            .font(.caption)
                            .foregroundStyle(acc.color)
                    }
                }
            }
            MacUnsubscribeRow(item: item)
            // Navnet stemmer ikke med signaturen (Tor 5.12.2026)
            if let message {
                SignaturVarsel(item: item) { message.textBody ?? message.htmlBody.map(HTMLText.plain) ?? "" }
            }
            if let invitation {
                MacInvitationCard(item: item, invitation: invitation)
            } else if let suggestion = mail.suggestion(for: item.id) {
                MacSuggestionCard(item: item, suggestion: suggestion)
            }
        }
        .padding(20)
    }

    /// «Til deg og 14 andre» / «Til Kristian Wolner» – kort, som i Mail
    private func mottakerSammendrag(_ alle: [EmailAddress]) -> String {
        let egne = MailItem.egneAdresser
        let meg = alle.contains { egne.contains($0.address.lowercased()) }
        let andre = alle.filter { !egne.contains($0.address.lowercased()) }
        func navn(_ a: EmailAddress) -> String { a.name?.isEmpty == false ? a.name! : a.address }
        if meg {
            return andre.isEmpty ? "Til deg" : "Til deg og \(andre.count) \(andre.count == 1 ? "annen" : "andre")"
        }
        guard let første = andre.first else { return "" }
        return andre.count == 1 ? "Til \(navn(første))" : "Til \(navn(første)) og \(andre.count - 1) \(andre.count == 2 ? "annen" : "andre")"
    }

    /// Vedleggene nederst, etter teksten (Tor 3.12.2026)
    @ViewBuilder
    private var vedleggNederst: some View {
        if let message {
            let filer = vedlegg(message)
            if !filer.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    Divider()
                    MacAttachmentsRow(parts: filer)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 12)
                }
            }
        }
    }

    private var content: some View {
        // HTML-e-post ruller i sin egen visning, så vedleggene ligger rett under den.
        // Ren tekst: vedleggene kommer etter teksten, før svarknappene.
        VStack(spacing: 0) {
            innhold
            if let message, Self.visning(item.id, message) != nil { vedleggNederst }
        }
    }

    /// Svar / Svar alle / Videresend helt nederst i e-posten, etter teksten, som i Spark (Tor 2.12.2026).
    /// De ruller med teksten og dekker aldri tekst eller lenker. «Svar alle» bare når andre også fikk den.
    private var svarKnapper: some View {
        HStack(spacing: 8) {
            Button { compose { .reply(item, $0, all: false) } } label: {
                Label("Svar", systemImage: "arrowshape.turn.up.left")
            }
            if !item.andreMottakere.isEmpty {
                Button { compose { .reply(item, $0, all: true) } } label: {
                    Label("Svar alle", systemImage: "arrowshape.turn.up.left.2")
                }
            }
            Button { compose { .forward(item, $0) } } label: {
                Label("Videresend", systemImage: "arrowshape.turn.up.right")
            }
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
    }

    /// Samme knapper inne i HTML-e-posten (WKWebView ruller selv, så de må ligge i siden)
    private var svarKnapperHTML: String {
        var k: [(String, String)] = []
        if skjulHistorikk && !visHistorikk, let html = message?.htmlBody, Historikk.finnes(i: html) {
            k.append(("historikk", "Vis historikk"))
        }
        k.append(("svar", "↩︎ Svar"))
        if !item.andreMottakere.isEmpty { k.append(("svaralle", "↩︎↩︎ Svar alle")) }
        k.append(("videresend", "↪︎ Videresend"))
        return "<div class=\"brev-svar\">" + k.map { "<a href=\"brev-handling:\($0.0)\">\($0.1)</a>" }.joined() + "</div>"
    }

    private var avmeldTittel: String {
        switch avmelder.status[item.id] {
        case .done: "Meldt av"
        case .needsPage: "Siden må bekreftes"
        case .failed: "Kunne ikke melde av"
        default: "Melder av …"
        }
    }

    private var avmeldTekst: String {
        switch avmelder.status[item.id] {
        case .done(let t): t
        case .needsPage: "Avsenderen vil at du bekrefter på nettsiden deres."
        case .failed(let t): t
        default: ""
        }
    }

    @ViewBuilder
    private var innhold: some View {
        if let message, let html = Self.visning(item.id, message) {
            MacHTMLView(html: html, bunn: svarKnapperHTML, fullHøyde: iSamtale,
                        skjulHistorikk: skjulHistorikk && !visHistorikk,
                        onHover: { state.svevendeLenke = $0 }) { url in
                if url.scheme == "brev-handling" {
                    switch url.absoluteString.replacingOccurrences(of: "brev-handling:", with: "") {
                    case "historikk": visHistorikk = true
                    case "svar": compose { .reply(item, $0, all: false) }
                    case "svaralle": compose { .reply(item, $0, all: true) }
                    default: compose { .forward(item, $0) }
                    }
                    return true
                }
                // Avmeldingslenker håndteres i bakgrunnen, som på iPhone
                if Unsubscriber.isUnsubscribe(url, info: item.info) {
                    avmeldLenke = url
                    return true
                }
                // Nettsider åpnes i Brev, så du kan gjøre ting uten å forlate appen (Tor 3.12.2026)
                if Nettleser.skalApnesIBrev(url) {
                    openWindow(id: "nettleser", value: url)
                    return true
                }
                return false
            }
        } else if let message {
            let tekst = VStack(spacing: 0) {
                Text(RenTekst.lenket(message.textBody ?? ""))
                    .textSelection(.enabled)
                    .environment(\.openURL, OpenURLAction { url in
                        guard Nettleser.skalApnesIBrev(url) else { return .systemAction }
                        openWindow(id: "nettleser", value: url)
                        return .handled
                    })
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(20)
                vedleggNederst
                svarKnapper
            }
            if iSamtale { tekst } else { ScrollView { tekst } }
        } else if let loadError {
            ContentUnavailableView("Kunne ikke hente e-posten", systemImage: "exclamationmark.triangle",
                                   description: Text(loadError))
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var invitation: Invitation? {
        guard let message else { return nil }
        let part = message.attachments.first { Self.erKalender($0) }
        guard let data = part?.decodedData(), let text = String(data: data, encoding: .utf8) else { return nil }
        return Invitation.parse(text)
    }

    private static func erKalender(_ part: MessagePart) -> Bool {
        part.contentType.lowercased().contains("calendar") || (part.filename ?? "").lowercased().hasSuffix(".ics")
    }

    /// Vedleggene, uten kalenderfilen (den vises som invitasjonskortet) og uten bilder inne i teksten
    /// HTML som skal vises. Bilder i e-posten vises med en gang, som i Spark (Tor 2.12.2026):
    /// cid:-bilder legges inn i teksten, og bilder som ikke står noe sted i teksten (f.eks. kvitteringer tatt
    /// med mobilen) vises i full bredde under teksten. Ren tekst med bilder gjøres om til HTML. nil = ren tekst uten bilder.
    /// Mellomlagret per e-post, så bildene ikke kodes på nytt hver gang visningen tegnes (f.eks. ved musepekeren)
    @MainActor private static var visningCache: [String: String?] = [:]
    @MainActor static func visning(_ id: String, _ message: Message) -> String? {
        if let ferdig = visningCache[id] { return ferdig }
        let html = visningsHTML(message)
        if visningCache.count > 30 { visningCache.removeAll() }
        visningCache[id] = html
        return html
    }

    static func visningsHTML(_ message: Message) -> String? {
        let html = message.htmlBody.flatMap { $0.isEmpty ? nil : $0 }
        let bilder = message.attachments.filter { $0.contentType.lowercased().hasPrefix("image/") }
        var brukt = Set<String>()
        var ut = html ?? ""
        if html != nil, ut.contains("cid:") {
            for part in bilder + message.cids {
                guard let raw = part.contentId, let data = part.decodedData() else { continue }
                let id = raw.trimmingCharacters(in: CharacterSet(charactersIn: "<> "))
                guard ut.contains("cid:" + id) else { continue }
                let type = part.contentType.split(separator: ";").first.map(String.init) ?? "image/png"
                ut = ut.replacingOccurrences(of: "cid:" + id, with: "data:\(type);base64," + data.base64EncodedString())
                brukt.insert(id)
            }
        }
        let løse = bilder.filter { part in
            guard let id = part.contentId?.trimmingCharacters(in: CharacterSet(charactersIn: "<> ")) else { return true }
            return !brukt.contains(id)
        }
        guard html != nil || !løse.isEmpty else { return nil }
        if html == nil {
            let tekst = RenTekst.ryddet(message.textBody ?? "")
                .replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
            ut = "<div style=\"white-space: pre-wrap\">\(tekst)</div>"
        }
        for part in løse {
            guard let data = part.decodedData() else { continue }
            let type = part.contentType.split(separator: ";").first.map(String.init) ?? "image/jpeg"
            ut += "<div class=\"brev-bilde\"><img src=\"data:\(type);base64,\(data.base64EncodedString())\"></div>"
        }
        return ut
    }

    private func vedlegg(_ message: Message) -> [MessagePart] {
        message.attachments.filter { !Self.erKalender($0) && ($0.filename != nil || $0.disposition?.lowercased() == "attachment") }
    }

    private func nyEpost(_ adresse: String) {
        compose { _ in
            var c = ComposeContext.new(accountID: item.accountID)
            c.to = adresse
            return c
        }
    }

    private func compose(_ make: @escaping (Message?) -> ComposeContext) {
        åpneSvar(make(message), for: item)
    }

    /// I hovedvinduet står svaret under e-posten (som i Gmail); i et eget e-postvindu åpnes et skrivevindu
    private func åpneSvar(_ context: ComposeContext, for del: MailItem) {
        if iEgetVindu || context.replyItem == nil && context.subject.isEmpty && context.body.isEmpty {
            openWindow(id: "compose", value: state.newCompose(context))
        } else {
            withAnimation(.snappy) { state.svarInline(context, itemID: del.id, openWindow: openWindow) }
        }
    }

    /// Svar på en annen e-post i samme tråd (henter innholdet først, så sitatet blir riktig)
    private func svarPå(_ del: MailItem, alle: Bool) {
        Task {
            let m = del.id == item.id ? message : try? await mail.message(for: del)
            åpneSvar(.reply(del, m, all: alle), for: del)
        }
    }

    private func videresend(_ del: MailItem) {
        Task {
            let m = del.id == item.id ? message : try? await mail.message(for: del)
            åpneSvar(.forward(del, m), for: del)
        }
    }

    private func remove(_ action: @escaping () async -> Void) {
        if iEgetVindu {
            Task { await action() }
            lukkVindu()
            return
        }
        // Gå til neste e-post i lista, som i Apple Mail
        let next = mail.neighbor(after: item)
        state.selection = next.map { [$0.id] } ?? []
        Task { await action() }
    }
}

/// HTML-e-post. Lenker åpnes i nettleseren, ikke i appen. Skript er slått av.
struct MacHTMLView: NSViewRepresentable {
    let html: String
    /// HTML som legges til helt nederst (svar-knappene)
    var bunn: String = ""
    /// I samtalevisningen: hele e-posten vises uten egen rulling, og rullingen går til samtalen
    var fullHøyde = false
    /// Skjul den siterte historikken under svaret (se Historikk)
    var skjulHistorikk = false
    @State private var høyde: CGFloat = 200
    /// Klikk på lenke: true = håndtert her (f.eks. avmelding), false = åpnes i nettleseren
    /// Lenken musa er over (nil når den går av), så den kan vises nederst i vinduet
    var onHover: (String?) -> Void = { _ in }
    var onLink: (URL) -> Bool = { _ in false }
    @Environment(\.colorScheme) private var scheme

    func makeCoordinator() -> Coordinator { Coordinator() }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: WKWebView, context: Context) -> CGSize? {
        guard fullHøyde else { return nil }
        return CGSize(width: proposal.width ?? 600, height: høyde)
    }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        // Appens eget skript (e-postens skript er av): melder hvilken lenke musa er over
        let js = """
        document.addEventListener('mouseover', e => { const a = e.target.closest && e.target.closest('a[href]');
          window.webkit.messageHandlers.lenke.postMessage(a ? a.href : ''); });
        document.addEventListener('mouseleave', () => window.webkit.messageHandlers.lenke.postMessage(''));
        """
        config.userContentController.addUserScript(WKUserScript(source: js, injectionTime: .atDocumentEnd,
                                                                forMainFrameOnly: true, in: .defaultClient))
        config.userContentController.add(LenkeMottaker(context.coordinator), contentWorld: .defaultClient, name: "lenke")
        let view = SamtaleWebView(frame: .zero, configuration: config)
        view.sendRullingVidere = fullHøyde
        context.coordinator.høyde = { h in if abs(h - høyde) > 1 { høyde = h } }
        view.navigationDelegate = context.coordinator
        view.setValue(false, forKey: "drawsBackground")
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        context.coordinator.onLink = onLink
        context.coordinator.onHover = onHover
        let side = Self.wrap(html, bunn: bunn, skjul: skjulHistorikk)
        guard context.coordinator.loaded != side else { return }
        context.coordinator.loaded = side
        view.loadHTMLString(side, baseURL: nil)
    }

    private static func wrap(_ html: String, bunn: String, skjul: Bool) -> String {
        """
        <!doctype html><html><head>
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <style>
          :root { color-scheme: light; }
          body { font: -apple-system-body; font-size: 14px; margin: 20px; word-wrap: break-word; background: #fff; color: #111; }
          .brev-svar { all: initial; display: flex !important; justify-content: center; gap: 8px; margin: 28px 0 12px !important;
                       clear: both; font: 13px -apple-system, sans-serif; }
          .brev-svar a { all: unset; cursor: pointer; padding: 6px 14px; border-radius: 999px; font: 500 13px -apple-system, sans-serif;
                         color: #0a63d6 !important; background: rgba(10, 99, 214, 0.10); }
          .brev-svar a:hover { background: rgba(10, 99, 214, 0.18); }
          img { max-width: 100% !important; height: auto !important; }
          .brev-bilde { margin: 16px 0 !important; }
          .brev-bilde img { display: block; width: 100%; border-radius: 8px; }
          table { max-width: 100% !important; }
          blockquote { border-left: 3px solid #ccd; margin-left: 0; padding-left: 10px; color: #556; }
          \(skjul ? Historikk.skjulCSS : "")
        </style></head><body>\(html)\(bunn)</body></html>
        """
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var onHover: (String?) -> Void = { _ in }
        var loaded: String?
        var onLink: (URL) -> Bool = { _ in false }
        var høyde: ((CGFloat) -> Void)?

        /// Måler hele siden (skript fra appen kjører selv om e-postens egne skript er slått av)
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard (webView as? SamtaleWebView)?.sendRullingVidere == true else { return }
            for forsinkelse in [0.0, 0.4, 1.5] {   // bilder kan laste etterpå
                DispatchQueue.main.asyncAfter(deadline: .now() + forsinkelse) { [weak self, weak webView] in
                    webView?.evaluateJavaScript(Historikk.målJS) { svar, _ in
                        if let h = svar as? Double { self?.høyde?(CGFloat(h)) }
                    }
                }
            }
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
            if action.navigationType == .linkActivated, let url = action.request.url {
                if !onLink(url) { NSWorkspace.shared.open(url) }
                decisionHandler(.cancel)
            } else {
                decisionHandler(.allow)
            }
        }
    }
}


/// WKWebView som sender rullingen videre til samtalen rundt (i stedet for å svelge den)
final class SamtaleWebView: WKWebView {
    var sendRullingVidere = false
    override func scrollWheel(with event: NSEvent) {
        if sendRullingVidere { nextResponder?.scrollWheel(with: event) } else { super.scrollWheel(with: event) }
    }
}

/// Verktøylinja bare på den valgte e-posten i samtalen
struct BetingetVerktøylinje<Innhold: ToolbarContent>: ViewModifier {
    let vis: Bool
    @ToolbarContentBuilder let innhold: () -> Innhold
    func body(content: Content) -> some View {
        if vis { content.toolbar { innhold() } } else { content }
    }
}

/// Hele samtalen etter hverandre, eldste øverst og den nyeste åpen nederst, som i Spark og på iPhone
/// (Tor 3.12.2026). Klikk på en lukket e-post for å åpne den, på avataren for å lukke den.
struct MacSamtaleView: View {
    let item: MailItem
    @EnvironmentObject var mail: MailStore
    @EnvironmentObject var state: MacState
    @State private var åpne: Set<String> = []

    /// Samtalen med svarene dine fra Sendt, eldste først
    private var samtale: [MailItem] {
        let alle = MailStore.collapseThreads(mail.visibleItems).members
        var liste = alle.values.first(where: { $0.contains { $0.id == item.id } }) ?? [item]
        var sett = Set(liste.map { $0.info.messageId?.description ?? $0.id })
        for t in mail.thread(for: item) where sett.insert(t.info.messageId?.description ?? t.id).inserted {
            liste.append(t)
        }
        return liste.sorted { $0.date < $1.date }
    }

    var body: some View {
        let deler = samtale
        let nyeste = deler.last?.id
        let ider = Set(deler.compactMap { $0.info.messageId?.description })
        let utgående = mail.outgoing(inThreadWith: ider, except: ider)
        ScrollViewReader { rull in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(item.subject)
                        .font(.title2.weight(.semibold))
                        .textSelection(.enabled)
                        .padding(.horizontal, 20)
                        .padding(.top, 20)
                        .padding(.bottom, 8)
                    ForEach(deler) { del in
                        let åpen = del.id == nyeste || !del.isSeen || åpne.contains(del.id)
                        ReaderView(item: del, iSamtale: true, verktøylinje: del.id == item.id,
                                   åpen: åpen,
                                   onVeksle: {
                                       withAnimation(.snappy) {
                                           if åpne.contains(del.id) { åpne.remove(del.id) } else { åpne.insert(del.id) }
                                       }
                                   },
                                   skjulHistorikk: deler.count > 1)
                            .id(del.id)
                        Divider().padding(.horizontal, 20)
                    }
                    // Svaret ditt står i samtalen med en gang, før det er hentet fra Sendt (Tor 2.12.2026)
                    ForEach(utgående) { e in
                        HStack(spacing: 10) {
                            Image(systemName: e.delivered == true ? "paperplane.fill" : "clock").foregroundStyle(.green)
                            Text("Du").fontWeight(.semibold)
                            Text(e.textBody.replacingOccurrences(of: "\n", with: " ")).foregroundStyle(.secondary).lineLimit(1)
                            Spacer()
                            Text(e.delivered == true ? "Sendt" : (e.scheduled == true ? "Planlagt" : "Sendes …"))
                                .foregroundStyle(.secondary)
                        }
                        .font(.callout)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 12)
                    }
                    // Svaret skrives her, under samtalen, som i Gmail (Tor 3.12.2026)
                    if let svar = state.inlineSvar, deler.contains(where: { $0.id == svar.itemID }),
                       let ctx = state.composeContexts[svar.id] {
                        MacComposeView(windowID: svar.id, initial: ctx, inline: true)
                            .id(svar.id)
                            .frame(minHeight: 420)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.separator))
                            .padding(.horizontal, 20)
                            .padding(.vertical, 16)
                            .transition(.opacity.combined(with: .move(edge: .bottom)))
                    }
                    Color.clear.frame(height: 1).id("bunn")
                }
            }
            .background(.background)
            .onChange(of: state.inlineSvar) { _, ny in
                guard ny != nil else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    withAnimation(.snappy) { rull.scrollTo("bunn", anchor: .bottom) }
                }
            }
            .onAppear {
                guard deler.count > 1, let nyeste else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { rull.scrollTo(nyeste, anchor: .top) }
            }
        }
    }
}


/// Tar imot «musa er over denne lenken» fra e-posten. Svak, så e-postvisningen kan frigjøres.
@MainActor
private final class LenkeMottaker: NSObject, WKScriptMessageHandler {
    weak var mål: MacHTMLView.Coordinator?
    init(_ mål: MacHTMLView.Coordinator) { self.mål = mål }
    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
        let tekst = message.body as? String ?? ""
        mål?.onHover(tekst.isEmpty || tekst.hasPrefix("brev-handling:") ? nil : Self.vis(tekst))
    }
    /// Viser lenken uten sporingsinnpakning når den kan pakkes ut (samme rens som i teksten)
    static func vis(_ lenke: String) -> String {
        RenTekst.ekteAdresse(lenke)
    }
}
