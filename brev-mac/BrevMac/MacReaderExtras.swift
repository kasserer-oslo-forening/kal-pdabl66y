import SwiftUI
import SwiftMail
import UniformTypeIdentifiers
import WebKit
import PDFKit

// Det iPhone-appen har over e-posten, nå også på Macen (Tor 2.12.2026: «gjør den feature complete»):
// invitasjoner med svar og kalenderdagen, kalenderforslag, vedlegg, avmelding og gjøremål.

// MARK: - Invitasjon

struct MacInvitationCard: View {
    let item: MailItem
    let invitation: Invitation
    @EnvironmentObject var accounts: AccountStore
    @EnvironmentObject var calendar: CalendarStore
    @State private var sending: Invitation.Response?
    @State private var result: String?
    @State private var answered: Invitation.Response?

    private static let when: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "nb_NO")
        f.dateFormat = "EEEE d. MMMM yyyy 'kl.' HH:mm"
        return f
    }()
    private static let day: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "nb_NO")
        f.dateFormat = "EEEE d. MMMM yyyy"
        return f
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: invitation.isCancelled ? "calendar.badge.exclamationmark" : "calendar")
                    .font(.title2)
                    .foregroundStyle(invitation.isCancelled ? .red : Theme.accent)
                VStack(alignment: .leading, spacing: 3) {
                    Text(invitation.isCancelled ? "Avlyst: \(invitation.title)" : invitation.title)
                        .font(.headline)
                    // Året vises alltid, så du ser om møtet alt har vært (Tor 2.12.2026)
                    Text(whenText.capitalizedFirst)
                        .foregroundStyle(invitation.end < Date() ? .red : .primary)
                    if invitation.end < Date() {
                        Text("Dette møtet har allerede vært").font(.caption).foregroundStyle(.red)
                    }
                    if let location = invitation.location, !location.isEmpty {
                        Label(location, systemImage: "mappin.and.ellipse").font(.callout).foregroundStyle(.secondary)
                    }
                    if let organizer = invitation.organizer, !organizer.isEmpty {
                        Text("Fra \(organizer)").font(.callout).foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }
            if invitation.canReply {
                HStack(spacing: 8) {
                    ForEach([Invitation.Response.accepted, .tentative, .declined], id: \.self) { response in
                        Button {
                            Task { await svar(response) }
                        } label: {
                            HStack(spacing: 4) {
                                if sending == response { ProgressView().controlSize(.small) }
                                Text(response.title)
                            }
                            .frame(minWidth: 70)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint((answered ?? invitation.savedResponse) == response ? Theme.accent : .gray.opacity(0.5))
                        .disabled(sending != nil)
                    }
                    Spacer()
                }
            }
            if let result { Text(result).font(.callout).foregroundStyle(.secondary) }
            if !invitation.isCancelled {
                MacCalendarDay(date: invitation.start, highlight: invitation.title, highlightStart: invitation.start)
            }
        }
        .padding(12)
        .background(Theme.accent.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
    }

    private var whenText: String {
        invitation.allDay ? Self.day.string(from: invitation.start) : Self.when.string(from: invitation.start)
    }

    private func svar(_ response: Invitation.Response) async {
        sending = response
        defer { sending = nil }
        do {
            try await InvitationReply.send(invitation, response: response, item: item, accounts: accounts)
            answered = response
            invitation.saveResponse(response)
            switch try await calendar.applyInvitation(invitation, response: response, sourceItemID: item.id,
                                                      accountID: item.accountID,
                                                      attendee: InvitationReply.attendee(for: invitation, item: item, accounts: accounts)) {
            case .added(let name): result = "Svaret er sendt og møtet er lagt i «\(name)»."
            case .alreadyThere(let name): result = "Svaret er sendt. Møtet står allerede i «\(name)»."
            case .removed(let name): result = "Svaret er sendt og møtet er tatt ut av «\(name)»."
            case .nothing: result = "Svaret er sendt."
            }
        } catch {
            result = "Det gikk ikke: " + MailStore.describe(error)
        }
    }
}

// MARK: - Kalenderdagen (bare dine egne kalendere)

/// Hva som står i dine egne kalendere den dagen, så du har kontekst. Delte kalendere (f.eks. «Leder Foreningen»)
/// er ikke med (Tor 2.12.2026).
struct MacCalendarDay: View {
    let date: Date
    var highlight: String
    var highlightStart: Date
    @EnvironmentObject var calendar: CalendarStore

    private static let time: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "nb_NO"); f.dateFormat = "HH:mm"; return f
    }()

    private var events: [CalEvent] {
        calendar.events(on: date).filter { calendar.isOwn($0.calendarKey) }.sorted { $0.start < $1.start }
    }

    /// Står forslaget/møtet alt i kalenderen (samme start, eller lik tittel samme dag)?
    private var existing: CalEvent? {
        let t = highlight.lowercased().trimmingCharacters(in: .whitespaces)
        return events.first {
            abs($0.start.timeIntervalSince(highlightStart)) < 60
                || $0.title.lowercased().trimmingCharacters(in: .whitespaces) == t
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let existing {
                Label("Står alt i kalenderen: «\(existing.title)»", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .font(.callout.weight(.semibold))
            }
            Text(events.isEmpty ? "Ingenting annet i kalenderen din den dagen" : "I kalenderen din den dagen:")
                .font(.caption).foregroundStyle(.secondary)
            ForEach(events) { e in
                HStack(spacing: 8) {
                    Circle().fill(calendar.calendar(e.calendarKey)?.color ?? .gray).frame(width: 7, height: 7)
                    Text(e.allDay ? "Hele dagen" : Self.time.string(from: e.start))
                        .monospacedDigit().foregroundStyle(.secondary)
                        .frame(width: 70, alignment: .leading)
                    Text(e.title).lineLimit(1)
                }
                .font(.callout)
            }
        }
        .task(id: date) { await calendar.ensureLoaded(around: date) }
    }
}

// MARK: - Kalenderforslag fra e-posten

struct MacSuggestionCard: View {
    let item: MailItem
    let suggestion: EventSuggestion
    @EnvironmentObject var mail: MailStore
    @EnvironmentObject var calendar: CalendarStore
    @State private var adding = false
    @State private var result: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "calendar.badge.plus").foregroundStyle(Theme.accent).font(.title3)
                VStack(alignment: .leading, spacing: 2) {
                    Text(suggestion.title).fontWeight(.semibold)
                    Text(suggestion.whenText + (suggestion.location.isEmpty ? "" : " · " + suggestion.location))
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                if result == nil {
                    Button {
                        Task { await leggTil() }
                    } label: {
                        if adding { ProgressView().controlSize(.small) } else { Text("Legg i kalender") }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(adding)
                    Button("Nei takk") { mail.dismissSuggestion(item.id) }
                }
            }
            if let result { Text(result).font(.callout).foregroundStyle(.secondary) }
            MacCalendarDay(date: suggestion.start, highlight: suggestion.title, highlightStart: suggestion.start)
        }
        .padding(12)
        .background(Theme.accent.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
    }

    /// Legger hendelsen rett i hovedkalenderen til kontoen e-posten kom til, uten skjema (som på iPhone)
    private func leggTil() async {
        adding = true
        defer { adding = false }
        await calendar.loadCalendarsIfNeeded()
        let target = calendar.writableCalendars.first { $0.accountID == item.accountID && $0.primary }
            ?? calendar.defaultCalendar
        guard let target else { result = "Fant ingen kalender å legge den i."; return }
        var draft = suggestion.draft(from: item.id, subject: item.subject, sender: item.senderName)
        if draft.allDay { draft.end = draft.start }
        do {
            _ = try await calendar.save(draft, in: target, scope: .this, send: false)
            result = "Lagt i «\(target.name)»."
            mail.dismissSuggestion(item.id)
        } catch {
            result = "Kom ikke i kalenderen: " + MailStore.describe(error)
        }
    }
}

// MARK: - Vedlegg

struct MacAttachmentsRow: View {
    let parts: [MessagePart]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                    Button { åpne(part) } label: {
                        HStack(spacing: 6) {
                            Image(systemName: ikon(part))
                            Text(navn(part)).lineLimit(1)
                            if let data = part.decodedData() {
                                Text(ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .font(.callout)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(.quaternary, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("Klikk for å åpne. Høyreklikk for å lagre.")
                    .contextMenu {
                        Button("Åpne") { åpne(part) }
                        Button("Lagre som …") { lagre(part) }
                    }
                }
            }
        }
    }

    private func navn(_ part: MessagePart) -> String {
        part.filename ?? part.suggestedFilename
    }

    private func ikon(_ part: MessagePart) -> String {
        let ext = (navn(part) as NSString).pathExtension.lowercased()
        switch ext {
        case "pdf": return "doc.richtext"
        case "jpg", "jpeg", "png", "heic", "gif": return "photo"
        case "doc", "docx", "txt", "rtf": return "doc.text"
        case "xls", "xlsx", "csv": return "tablecells"
        case "zip": return "doc.zipper"
        default: return "paperclip"
        }
    }

    private func åpne(_ part: MessagePart) {
        guard let data = part.decodedData() else { return }
        let mappe = FileManager.default.temporaryDirectory.appendingPathComponent("Brev-vedlegg", isDirectory: true)
        try? FileManager.default.createDirectory(at: mappe, withIntermediateDirectories: true)
        let url = mappe.appendingPathComponent(navn(part))
        guard (try? data.write(to: url)) != nil else { return }
        NSWorkspace.shared.open(url)
    }

    private func lagre(_ part: MessagePart) {
        guard let data = part.decodedData() else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = navn(part)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? data.write(to: url)
    }
}

// MARK: - Avmelding

struct MacUnsubscribeRow: View {
    let item: MailItem
    @ObservedObject private var unsubscriber = Unsubscriber.shared

    var body: some View {
        let links = Unsubscriber.headerLinks(item.info)
        if let status = unsubscriber.status[item.id] {
            HStack(spacing: 8) {
                switch status {
                case .working:
                    ProgressView().controlSize(.small)
                    Text("Melder deg av …").foregroundStyle(.secondary)
                case .done(let text):
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text(text)
                case .needsPage(let url):
                    Image(systemName: "exclamationmark.circle").foregroundStyle(.orange)
                    Text("Siden må bekreftes").foregroundStyle(.secondary)
                    Button("Åpne siden") { NSWorkspace.shared.open(url) }
                case .failed(let text):
                    Image(systemName: "xmark.circle").foregroundStyle(.red)
                    Text(text).foregroundStyle(.secondary)
                }
                Spacer()
            }
            .font(.callout)
        } else if !links.https.isEmpty || !links.mailto.isEmpty {
            HStack {
                Spacer()
                Button {
                    Task { await unsubscriber.unsubscribe(item, info: item.info, clicked: nil) }
                } label: {
                    Label("Meld av", systemImage: "envelope.badge.minus")
                }
                .buttonStyle(.link)
                .help("Melder deg av i bakgrunnen, uten å åpne nettleseren")
            }
            .font(.callout)
        }
    }
}

// MARK: - Gjøremål fra e-posten

struct MacTaskSheet: View {
    let item: MailItem
    let message: Message?
    @EnvironmentObject var tasks: TaskStore
    @EnvironmentObject var accounts: AccountStore
    @Environment(\.dismiss) private var dismiss
    @State private var draft = TaskDraft()
    @State private var hasDue = false
    @State private var due = Date()
    @State private var saving = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Form {
                TextField("Gjøremål", text: $draft.title)
                TextField("Beskrivelse", text: $draft.description, axis: .vertical).lineLimit(3...6)
                if !tasks.projects.isEmpty {
                    Picker("Prosjekt", selection: $draft.project) {
                        ForEach(tasks.projects) { Text($0.n).tag($0.k) }
                    }
                }
                Toggle("Frist", isOn: $hasDue)
                if hasDue { DatePicker("Dato", selection: $due, displayedComponents: .date) }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("Avbryt", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Legg i gjørelista") { Task { await lagre() } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(draft.title.trimmingCharacters(in: .whitespaces).isEmpty || saving)
            }
            .padding()
        }
        .frame(minWidth: 460, minHeight: 360)
        .task {
            await tasks.loadSetupIfNeeded()
            draft.title = item.subject
            let body = message?.textBody ?? ""
            if let forslag = await TaskDrafter.draft(subject: item.subject, body: body, sender: item.senderName,
                                                   received: item.date, projects: tasks.projects) {
                draft = forslag
                if let d = forslag.due { hasDue = true; due = d }
            }
        }
    }

    private func lagre() async {
        saving = true
        defer { saving = false }
        draft.due = hasDue ? due : nil
        do {
            try await tasks.create(draft, from: item, account: accounts.account(item.accountID))
            dismiss()
        } catch {
            self.error = MailStore.describe(error)
        }
    }
}

// MARK: - Hvor navnet kommer fra

/// Klikk på avsendernavnet: se hvor navnet kommer fra og gi adressen ditt eget navn (som på iPhone)
struct MacSenderName: View {
    let item: MailItem
    @State private var viser = false
    @State private var nytt = ""
    @State private var oppdater = 0

    var body: some View {
        let _ = oppdater
        Button { nytt = item.senderName; viser = true } label: {
            Text(item.senderName).fontWeight(.semibold)
        }
        .buttonStyle(.plain)
        .help("Hvor kommer navnet fra?")
        .popover(isPresented: $viser, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 10) {
                Text(kilde).font(.callout).foregroundStyle(.secondary)
                TextField("Navn", text: $nytt).textFieldStyle(.roundedBorder).frame(width: 260)
                HStack {
                    if NameBook.name(for: item.senderAddress) != nil {
                        Button("Bruk navnet fra e-posten") {
                            NameBook.set(nil, for: item.senderAddress)
                            oppdater += 1
                            viser = false
                        }
                    }
                    Spacer()
                    Button("Lagre") {
                        NameBook.set(nytt, for: item.senderAddress)
                        oppdater += 1
                        viser = false
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }
            .padding(14)
        }
    }

    private var kilde: String {
        if NameBook.name(for: item.senderAddress) != nil { return "Ditt eget navn på \(item.senderAddress)." }
        if let s = item.sender, NameBook.headerName(s) != nil {
            return "Navnet står i e-posten, slik avsenderen (eller adresseboka deres) har skrevet det. Gi adressen ditt eget navn her, så brukes det overalt i Brev."
        }
        return "E-posten har bare adressen, uten navn. Gi den et navn her."
    }
}

// MARK: - Skriv ut og lagre som PDF


/// Lager en PDF av e-posten (med Fra/Til/Dato øverst) i en usynlig nettleser (Tor 2.12.2026)
@MainActor
final class MacUtskrift: NSObject, WKNavigationDelegate {
    private var web: WKWebView?
    private var ferdig: CheckedContinuation<Void, Never>?

    static func pdf(_ item: MailItem, _ message: Message?) async -> Data? {
        let u = MacUtskrift()
        return await u.lag(Utskrift.html(item, message))
    }

    private func lag(_ html: String) async -> Data? {
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        // A4-bredde i punkter, så sidebruddene blir riktige
        let view = WKWebView(frame: NSRect(x: 0, y: 0, width: 595, height: 842), configuration: config)
        view.navigationDelegate = self
        web = view
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            ferdig = c
            view.loadHTMLString(html, baseURL: nil)
        }
        let data = try? await view.pdf(configuration: WKPDFConfiguration())
        web = nil
        // WKWebView lager én lang side; del den i A4-sider
        guard let data, let doc = PDFDocument(data: data) else { return data }
        return Self.iSider(doc) ?? data
    }

    private static func iSider(_ doc: PDFDocument) -> Data? {
        guard let side = doc.page(at: 0) else { return nil }
        let full = side.bounds(for: .mediaBox)
        let høyde: CGFloat = 842
        guard full.height > høyde else { return nil }
        let ut = PDFDocument()
        var y = full.maxY
        var n = 0
        while y > full.minY {
            guard let kopi = side.copy() as? PDFPage else { break }
            let boks = CGRect(x: full.minX, y: max(full.minY, y - høyde), width: full.width, height: min(høyde, y - full.minY))
            kopi.setBounds(boks, for: .mediaBox)
            kopi.setBounds(boks, for: .cropBox)
            ut.insert(kopi, at: n)
            n += 1
            y -= høyde
        }
        return ut.dataRepresentation()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        // Litt tid til bildene
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            ferdig?.resume()
            ferdig = nil
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        ferdig?.resume()
        ferdig = nil
    }

    /// Skriv ut (utskriftsvinduet har også «Lagre som PDF»)
    static func skrivUt(_ item: MailItem, _ message: Message?) async {
        guard let data = await pdf(item, message), let doc = PDFDocument(data: data) else { return }
        let info = NSPrintInfo.shared
        info.jobDisposition = .spool
        doc.printOperation(for: info, scalingMode: .pageScaleToFit, autoRotate: true)?.run()
    }

    static func lagrePDF(_ item: MailItem, _ message: Message?) async {
        guard let data = await pdf(item, message) else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        let navn = item.subject.replacingOccurrences(of: "/", with: "-").prefix(80)
        panel.nameFieldStringValue = "\(navn).pdf"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? data.write(to: url)
    }
}
