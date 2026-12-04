import SwiftUI
import QuickLookThumbnailing
import QuickLook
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
                MacUkeKalender(tittel: invitation.title, start: invitation.start, slutt: invitation.end, heleDagen: invitation.allDay)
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
        .task(id: date) { await calendar.oppdaterFersk(around: date) }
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
    /// Uka er lukket som standard; «Vis uka» åpner den (Tor 3.12.2026)
    @State private var visUka = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "calendar.badge.plus").foregroundStyle(Theme.accent).font(.title3)
                VStack(alignment: .leading, spacing: 2) {
                    Text(suggestion.title).fontWeight(.semibold)
                    Text(suggestion.whenText + (suggestion.location.isEmpty ? "" : " · " + suggestion.location)
                         + (sammeDag.map { " · samme dag: " + $0 } ?? ""))
                        .font(.callout).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Button {
                    withAnimation(.snappy) { visUka.toggle() }
                } label: {
                    Label(visUka ? "Skjul uka" : "Vis uka", systemImage: visUka ? "chevron.up" : "chevron.down")
                }
                .buttonStyle(.borderless)
                if let alt = altIKalenderen {
                    Label("Står alt i kalenderen: «\(alt)»", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green).font(.callout.weight(.semibold))
                    Button("OK") { mail.dismissSuggestion(item.id) }
                } else if result == nil {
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
            if visUka {
                MacUkeKalender(tittel: suggestion.title, start: suggestion.start, slutt: suggestion.end, heleDagen: suggestion.allDay)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(12)
        .background(Theme.accent.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
    }

    /// Det som ellers står i kalenderen den dagen
    private var sammeDag: String? {
        let andre = calendar.events(on: suggestion.start).filter { calendar.isOwn($0.calendarKey) && $0.title != suggestion.title }
        return andre.isEmpty ? nil : andre.prefix(3).map(\.title).joined(separator: " · ")
    }

    /// Står forslaget alt i kalenderen? (Claude fant det, eller samme dag og tid/navn)
    private var altIKalenderen: String? {
        suggestion.iKalenderen ?? calendar.samme(som: suggestion)?.title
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

/// Vedleggene øverst i e-posten som store kort med forhåndsvisning (første side av PDF, bildet osv.),
/// som i Spark og Gmail (Tor 2.12.2026: «vedleggene er ofte det viktigste»).
/// Klikk = marker, mellomrom = Hurtigvisning (piltastene blar), dobbeltklikk = åpne, dra kortet til Finder eller et
/// annet program, høyreklikk for flere valg. «Lagre alle» lagrer alt i én mappe.
struct MacAttachmentsRow: View {
    let parts: [MessagePart]
    @State private var hurtigvisning: URL?
    /// Markert vedlegg: mellomrom åpner Hurtigvisning, piltastene flytter markeringen (som i Finder og Spark)
    @FocusState private var valgt: Int?

    private var filer: [Vedleggsfil] { parts.enumerated().compactMap { Vedleggsfil($0.element, nr: $0.offset) } }

    var body: some View {
        let alle = filer
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Label(alle.count == 1 ? "1 vedlegg" : "\(alle.count) vedlegg", systemImage: "paperclip")
                    .font(.headline)
                Text(ByteCountFormatter.string(fromByteCount: Int64(alle.reduce(0) { $0 + $1.data.count }), countStyle: .file))
                    .foregroundStyle(.secondary)
                Spacer()
                if alle.count > 1 {
                    Button { lagreAlle(alle) } label: { Label("Lagre alle", systemImage: "square.and.arrow.down.on.square") }
                        .buttonStyle(.borderless)
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(alle) { fil in
                        VedleggKort(fil: fil, markert: valgt == fil.id,
                                    marker: { valgt = fil.id },
                                    vis: { valgt = fil.id; hurtigvisning = fil.url },
                                    lagre: { lagre(fil) })
                            .focusable()
                            .focusEffectDisabled()
                            .focused($valgt, equals: fil.id)
                            .onKeyPress(.space) {
                                hurtigvisning = hurtigvisning == nil ? fil.url : nil
                                return .handled
                            }
                            .onKeyPress(.return) { NSWorkspace.shared.open(fil.url); return .handled }
                            .onKeyPress(.rightArrow) { flytt(1, alle); return .handled }
                            .onKeyPress(.leftArrow) { flytt(-1, alle); return .handled }
                    }
                }
                .padding(.vertical, 2)
            }
        }
        .quickLookPreview($hurtigvisning, in: alle.map(\.url))
    }

    /// Piltast: neste/forrige vedlegg, og Hurtigvisning følger med hvis den er åpen (som i Finder)
    private func flytt(_ steg: Int, _ alle: [Vedleggsfil]) {
        guard let nå = valgt, let i = alle.firstIndex(where: { $0.id == nå }) else { return }
        let ny = alle[max(0, min(alle.count - 1, i + steg))]
        valgt = ny.id
        if hurtigvisning != nil { hurtigvisning = ny.url }
    }

    private func lagre(_ fil: Vedleggsfil) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = fil.navn
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? fil.data.write(to: url)
    }

    private func lagreAlle(_ alle: [Vedleggsfil]) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Lagre her"
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        guard panel.runModal() == .OK, let mappe = panel.url else { return }
        for fil in alle { try? fil.data.write(to: mappe.appendingPathComponent(fil.navn)) }
        NSWorkspace.shared.activateFileViewerSelecting(alle.map { mappe.appendingPathComponent($0.navn) })
    }
}

/// Ett vedlegg skrevet til en midlertidig fil (trengs for forhåndsvisning, Hurtigvisning og dra-og-slipp)
struct Vedleggsfil: Identifiable {
    let id: Int
    let navn: String
    let data: Data
    let url: URL

    init?(_ part: MessagePart, nr: Int) {
        guard let data = part.decodedData() else { return nil }
        id = nr
        navn = part.filename ?? part.suggestedFilename
        self.data = data
        let mappe = FileManager.default.temporaryDirectory
            .appendingPathComponent("Brev-vedlegg/\(data.hashValue)", isDirectory: true)
        try? FileManager.default.createDirectory(at: mappe, withIntermediateDirectories: true)
        url = mappe.appendingPathComponent(navn)
        if !FileManager.default.fileExists(atPath: url.path) { try? data.write(to: url) }
    }

    var type: String {
        let ext = (navn as NSString).pathExtension.uppercased()
        return ext.isEmpty ? "Fil" : ext
    }
}

private struct VedleggKort: View {
    let fil: Vedleggsfil
    let markert: Bool
    let marker: () -> Void
    let vis: () -> Void
    let lagre: () -> Void
    @State private var bilde: NSImage?
    @State private var over = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack {
                Rectangle().fill(.quaternary)
                if let bilde {
                    Image(nsImage: bilde).resizable().aspectRatio(contentMode: .fill)
                } else {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: fil.url.path))
                        .resizable().frame(width: 48, height: 48)
                }
            }
            .frame(width: 176, height: 116)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(alignment: .topTrailing) {
                if over {
                    HStack(spacing: 4) {
                        Button(action: vis) { Image(systemName: "eye") }.help("Hurtigvisning")
                            .accessibilityLabel("Hurtigvisning")
                        Button(action: lagre) { Image(systemName: "arrow.down.circle") }.help("Lagre som …")
                            .accessibilityLabel("Lagre")
                        Button { NSWorkspace.shared.open(fil.url) } label: { Image(systemName: "arrow.up.forward.app") }
                            .help("Åpne i standardprogrammet").accessibilityLabel("Åpne")
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                    .padding(6)
                }
            }
            HStack(alignment: .top, spacing: 6) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: fil.url.path))
                    .resizable().frame(width: 16, height: 16)
                VStack(alignment: .leading, spacing: 1) {
                    Text(fil.navn).font(.callout.weight(.medium)).lineLimit(2).truncationMode(.middle)
                    Text("\(fil.type) · \(ByteCountFormatter.string(fromByteCount: Int64(fil.data.count), countStyle: .file))")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(width: 176, alignment: .leading)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(markert ? AnyShapeStyle(Color.accentColor.opacity(0.18)) : over ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(markert ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.separator), lineWidth: markert ? 2 : 1))
        .contentShape(Rectangle())
        .onHover { over = $0 }
        // Som i Finder: klikk markerer, mellomrom forhåndsviser, dobbeltklikk åpner
        .onTapGesture(count: 2) { NSWorkspace.shared.open(fil.url) }
        .onTapGesture(perform: marker)
        .onDrag { NSItemProvider(contentsOf: fil.url) ?? NSItemProvider() }
        .contextMenu {
            Button("Hurtigvisning", action: vis)
            Button("Åpne") { NSWorkspace.shared.open(fil.url) }
            Button("Lagre som …", action: lagre)
            Button("Vis i Finder") { NSWorkspace.shared.activateFileViewerSelecting([fil.url]) }
        }
        .help("Klikk for å markere, mellomrom for forhåndsvisning, dobbeltklikk for å åpne, dra til Finder for å lagre")
        .task(id: fil.url) {
            let req = QLThumbnailGenerator.Request(fileAt: fil.url, size: CGSize(width: 352, height: 232),
                                                   scale: NSScreen.main?.backingScaleFactor ?? 2, representationTypes: .thumbnail)
            if let rep = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: req) {
                bilde = rep.nsImage
            }
        }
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

// MARK: Mottakere som kan klikkes (Tor 2.12.2026)

/// «Til:»/«Kopi:» der hvert navn er en meny: kopier adressen, ny e-post, legg til i Kontakter.
/// Teksten kan også markeres og kopieres med ⌘C.
struct MacMottakerLinje: View {
    let etikett: String
    let adresser: [EmailAddress]
    var nyEpost: (String) -> Void

    var body: some View {
        FlytLayout(avstand: 4, linjeavstand: 2) {
            Text("\(etikett):").foregroundStyle(.secondary)
            ForEach(Array(adresser.enumerated()), id: \.offset) { _, a in
                Menu {
                    PersonMeny(adresse: a, nyEpost: nyEpost)
                } label: {
                    // Navnene som bobler, som på iPhone (Tor 4.12.2026)
                    Text(a.name?.isEmpty == false ? a.name! : a.address)
                        .foregroundStyle(Theme.accent)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 1)
                        .background(Theme.accent.opacity(0.15), in: Capsule())
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(a.address)
                .accessibilityLabel("\(a.name ?? a.address), \(a.address)")
            }
        }
        .font(.callout)
    }
}

/// Enkel flyt-layout: legger elementene etter hverandre og bryter linja når det ikke er plass
struct FlytLayout: Layout {
    var avstand: CGFloat = 4
    var linjeavstand: CGFloat = 2

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        plasser(bredde: proposal.width ?? .infinity, subviews: subviews).storrelse
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let r = plasser(bredde: bounds.width, subviews: subviews)
        for (i, p) in r.punkter.enumerated() {
            subviews[i].place(at: CGPoint(x: bounds.minX + p.x, y: bounds.minY + p.y), proposal: .unspecified)
        }
    }

    private func plasser(bredde: CGFloat, subviews: Subviews) -> (punkter: [CGPoint], storrelse: CGSize) {
        var punkter: [CGPoint] = []
        var x: CGFloat = 0, y: CGFloat = 0, linjehoyde: CGFloat = 0, maks: CGFloat = 0
        for s in subviews {
            let st = s.sizeThatFits(.unspecified)
            if x > 0, x + st.width > bredde { x = 0; y += linjehoyde + linjeavstand; linjehoyde = 0 }
            punkter.append(CGPoint(x: x, y: y))
            x += st.width + avstand
            linjehoyde = max(linjehoyde, st.height)
            maks = max(maks, x - avstand)
        }
        return (punkter, CGSize(width: maks, height: y + linjehoyde))
    }
}

// MARK: - Uka møtet er i (som Almanakk og iPhone, Tor 3.12.2026)

/// Hele uka møtet eller forslaget er i, med kalenderen din, og «Uka før og etter».
/// Det nye møtet er oransje med stiplet kant; står det alt i kalenderen, får den hendelsen en grønn hake.
struct MacUkeKalender: View {
    let tittel: String
    let start: Date
    let slutt: Date
    let heleDagen: Bool
    @EnvironmentObject var calendar: CalendarStore
    @State private var utvidet = false

    private static let tid: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "nb_NO"); f.dateFormat = "HH:mm"; return f
    }()
    private static let månedÅr: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "nb_NO"); f.dateFormat = "LLLL yyyy"; return f
    }()
    private static let ukedag: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "nb_NO"); f.dateFormat = "EEE"; return f
    }()
    private static let oransje = Color.orange

    private var cal: Calendar { CalendarMath.cal }

    /// Hendelsen i kalenderen som er det samme møtet
    private var finnes: CalEvent? {
        calendar.samme(som: EventSuggestion(title: tittel, start: start, end: slutt, allDay: heleDagen, location: ""))
    }

    var body: some View {
        let mandag = CalendarMath.monday(of: start)
        let uker = utvidet ? [-1, 0, 1] : [0]
        let alt = finnes
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(Self.månedÅr.string(from: start).capitalizedFirst).font(.headline)
                if let alt {
                    Label("Står alt i kalenderen: «\(alt.title)»", systemImage: "checkmark.circle.fill")
                        .font(.callout.weight(.semibold)).foregroundStyle(.green)
                }
                Spacer()
                Button {
                    withAnimation(.snappy) { utvidet.toggle() }
                } label: {
                    Label(utvidet ? "Bare denne uka" : "Uka før og etter", systemImage: utvidet ? "chevron.up" : "chevron.down")
                }
                .buttonStyle(.borderless)
            }
            HStack(spacing: 0) {
                ForEach(0..<7, id: \.self) { i in
                    Text(Self.ukedag.string(from: CalendarMath.add(.day, i, to: mandag)).capitalizedFirst)
                        .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
            }
            VStack(spacing: 0) {
                ForEach(uker, id: \.self) { u in
                    HStack(spacing: 0) {
                        ForEach(0..<7, id: \.self) { i in
                            dag(CalendarMath.add(.day, i, to: CalendarMath.add(.weekOfYear, u, to: mandag)), finnes: alt)
                        }
                    }
                    .frame(height: 118)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.secondary.opacity(0.2), lineWidth: 0.5))
        }
        .task(id: CalendarMath.startOfMonth(start)) { await calendar.oppdaterFersk(around: start) }
    }

    private func dag(_ d: Date, finnes alt: CalEvent?) -> some View {
        let iDag = cal.isDateInToday(d)
        let møtedag = cal.isDate(d, inSameDayAs: start)
        let liste = calendar.events(on: d).filter { calendar.isOwn($0.calendarKey) }.sorted { $0.start < $1.start }
        let vis = (møtedag && alt == nil) ? 3 : 4
        return VStack(alignment: .leading, spacing: 2) {
            HStack {
                Spacer()
                Text("\(cal.component(.day, from: d))")
                    .font(.callout.weight(iDag || møtedag ? .bold : .regular))
                    .foregroundStyle(iDag ? .white : (møtedag ? Self.oransje : .primary))
                    .frame(width: 22, height: 22)
                    .background(iDag ? Theme.accent : .clear, in: Circle())
            }
            if møtedag && alt == nil {
                // Det nye møtet: oransje med stiplet kant, som i Almanakk og på iPhone
                Text(heleDagen ? tittel : "\(Self.tid.string(from: start)) \(tittel)")
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .padding(.horizontal, 4).padding(.vertical, 1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Self.oransje.opacity(0.25), in: RoundedRectangle(cornerRadius: 3))
                    .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Self.oransje, style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
            }
            ForEach(liste.prefix(vis)) { e in
                HStack(spacing: 4) {
                    if e.id == alt?.id {
                        Image(systemName: "checkmark.circle.fill").font(.caption2).foregroundStyle(.green)
                    } else {
                        RoundedRectangle(cornerRadius: 1.5).fill(calendar.calendar(e.calendarKey)?.color ?? .gray).frame(width: 3)
                    }
                    Text(e.allDay ? e.title : "\(Self.tid.string(from: e.start)) \(e.title)")
                        .font(.caption)
                        .fontWeight(e.id == alt?.id ? .semibold : .regular)
                        .lineLimit(1)
                }
                .frame(height: 14)
            }
            if liste.count > vis {
                Text("+\(liste.count - vis) til").font(.caption2).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(møtedag ? Self.oransje.opacity(0.06) : Color.clear)
        .overlay(Rectangle().stroke(Color.secondary.opacity(0.15), lineWidth: 0.5))
        .help(liste.map { ($0.allDay ? "Hele dagen" : Self.tid.string(from: $0.start)) + " " + $0.title }.joined(separator: "\n"))
    }
}

// MARK: - Poengene i sidemenyen (Tor 3.12.2026)

/// Nederst i sidemenyen: ringen med dagsmålet «mer ut enn inn», poengene i dag og tom-innboks-rekken.
struct MacPoengKort: View {
    @ObservedObject private var poeng = PoengStore.shared

    var body: some View {
        HStack(spacing: 10) {
            PoengRing(storrelse: 40)
            VStack(alignment: .leading, spacing: 1) {
                if let s = poeng.status {
                    Text("\(s.poeng) poeng i dag").font(.callout.weight(.semibold)).monospacedDigit()
                        .contentTransition(.numericText())
                    Text(s.lukket >= s.dagsmal ? "Dagsmålet er nådd" : "\(s.dagsmal - s.lukket) til dagsmålet")
                        .font(.caption).foregroundStyle(.secondary)
                    if s.tom_rekke > 0 {
                        Label("Tom innboks \(s.tom_rekke) d", systemImage: "checkmark.seal.fill")
                            .font(.caption).foregroundStyle(.green)
                    }
                } else {
                    Text("Poeng").font(.callout.weight(.semibold))
                }
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .padding(.horizontal, 10)
        .padding(.bottom, 6)
        .task { await poeng.oppdater(tving: true) }
        .help("Gjort og strøket i dag mot dagsmålet (det som kom inn i dag pluss 5). Samme poeng som i Gjøreliste.")
    }
}


/// Gjøremålet til e-posten, fra den oransje knappen i verktøylinja (Tor 3.12.2026)
struct MacGjoremalPopover: View {
    let task: GjorelisteAPI.LinkedTask
    let kanArkivere: Bool
    let arkiver: () -> Void
    @EnvironmentObject var tasks: TaskStore
    /// Tittelen redigeres rett i feltet, som på iPhone (Tor 4.12.2026)
    @State private var tittel = ""
    @FocusState private var redigerer: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: task.done == true ? "checkmark.circle.fill" : "circle")
                    .font(.title2).foregroundStyle(task.isOpen ? Color.orange : Color.green)
                VStack(alignment: .leading, spacing: 3) {
                    TextField("Tittel", text: $tittel, axis: .vertical)
                        .textFieldStyle(.plain)
                        .font(.headline)
                        .focused($redigerer)
                        .onSubmit { lagre() }
                        .onChange(of: redigerer) { _, fokus in if !fokus { lagre() } }
                        .onAppear { if tittel.isEmpty { tittel = task.t } }
                        .onDisappear { lagre() }
                    if let feil = tasks.error { Text(feil).font(.callout).foregroundStyle(.red) }
                    Text(task.done == true ? "Gjort" : (task.d.map { "I Gjøreliste – frist \($0)" } ?? "I Gjøreliste"))
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                if let p = task.pts {
                    Text(task.isOpen ? "+\(p)" : "✓ \(p)").font(.title2.weight(.heavy)).monospacedDigit()
                        .foregroundStyle(task.isOpen ? Color.orange : Color.green)
                }
            }
            if task.isOpen {
                Text("Arkiverer du e-posten, er gjøremålet gjort og du får poengene.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if kanArkivere {
                Button(action: arkiver) {
                    Label("Huk av og arkiver", systemImage: "checkmark.circle").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.orange)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 360)
    }

    private func lagre() {
        let ny = tittel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !ny.isEmpty else { tittel = task.t; return }
        guard ny != task.t else { return }
        tasks.error = nil
        Task { await tasks.rename(task, to: ny) }
    }
}
