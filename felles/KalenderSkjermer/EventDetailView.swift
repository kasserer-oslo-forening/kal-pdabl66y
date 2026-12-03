import SwiftUI

/// Kompakt hendelseskort. Trykk på et felt for å gå rett til redigering av det feltet.
struct EventDetailView: View {
    @State var eventID: String
    /// Tilpass arkets høyde til innholdet (når kortet vises alene)
    var fitsSheet = false

    @EnvironmentObject var calendar: CalendarStore
    @Environment(\.dismiss) private var dismiss

    @State private var editing: EditRequest?
    @State private var askDelete = false
    @State private var deleting = false
    @State private var error: String?
    @State private var rule: RecurrenceRule?
    @State private var contentHeight: CGFloat = 300
    @State private var dupliser = false

    private struct EditRequest: Identifiable {
        let id = UUID()
        let draft: EventDraft
        let focus: EditorField
    }

    private var event: CalEvent? { calendar.event(eventID) }

    var body: some View {
        Group {
            if let event {
                card(event)
            } else {
                ContentUnavailableView("Hendelsen finnes ikke lenger", systemImage: "calendar")
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        // Arket fra kalenderen: ingen tittellinje og ingen tilbakeknapp – sveip ned eller trykk på kalenderen (Tor 2.12.2026)
        .toolbar(fitsSheet ? .hidden : .automatic, for: .navigationBar)
        .presentationDragIndicator(fitsSheet ? .visible : .automatic)
        .sensoryFeedback(.selection, trigger: eventID)
        .sheet(item: $editing) { request in
            EventEditorView(draft: request.draft, focus: request.focus) { newID in
                if let newID { eventID = newID } else { dismiss() }
            }
        }
        .sheet(isPresented: $dupliser) {
            if let event { DupliserArk(event: event) }
        }
        .task(id: eventID) {
            if let event, event.recurring { rule = await calendar.recurrence(for: event) }
        }
        .modifier(FitSheet(enabled: fitsSheet, height: contentHeight + 64))
    }

    // MARK: Kortet

    static func videoNavn(_ u: URL) -> String {
        let h = u.host()?.lowercased() ?? ""
        if h.contains("teams") { return "Bli med i Teams" }
        if h.contains("zoom") { return "Bli med i Zoom" }
        if h.contains("meet.google") { return "Bli med i Google Meet" }
        if h.contains("webex") { return "Bli med i Webex" }
        return "Bli med i videomøtet"
    }

    private func card(_ event: CalEvent) -> some View {
        let near = calendar.neighbors(of: event)
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                // Skisse B (Tor 2.12.2026): forrige hendelse øverst, denne uthevet i midten,
                // handlingsknappene under og neste hendelse nederst – som i dagsbolken
                if let prev = near.previous { naboRad(prev, forward: false) }
                hovedkort(event)

                handlinger(event)

                if let error {
                    Text(error).font(.footnote).foregroundStyle(.red).padding(.top, 6)
                }

                if let next = near.next { naboRad(next, forward: true) }
            }
            .padding(.horizontal, 16)
            .padding(.top, fitsSheet ? 18 : 4)
            .padding(.bottom, 16)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .confirmationDialog(event.recurring ? "Dette er en gjentakende hendelse" : "Slette «\(event.title)»?",
                            isPresented: $askDelete, titleVisibility: .visible) {
            if event.recurring {
                Button("Slett bare denne", role: .destructive) { Task { await delete(event, .this) } }
                Button("Slett denne og fremtidige", role: .destructive) { Task { await delete(event, .following) } }
                Button("Slett hele serien", role: .destructive) { Task { await delete(event, .all) } }
            } else {
                Button("Slett hendelse", role: .destructive) { Task { await delete(event, .this) } }
            }
            // «Skjul» (Tor 3.12.2026): fjerner møtet bare fra din kalender – ingen avlysning til deltakerne
            if harAndre(event) {
                if event.recurring {
                    Button("Skjul bare denne") { skjul(event, serie: false) }
                    Button("Skjul hele serien") { skjul(event, serie: true) }
                } else {
                    Button("Skjul") { skjul(event, serie: false) }
                }
            }
            Button("Avbryt", role: .cancel) {}
        } message: {
            if harAndre(event) {
                Text("Deltakerne får beskjed om at møtet er avlyst. «Skjul» fjerner det bare fra din kalender.")
            }
        }
    }

    /// Hendelsen selv, uthevet. Trykk på et felt for å endre det.
    private func hovedkort(_ event: CalEvent) -> some View {
        let cal = calendar.calendar(event.calendarKey)
        let guests = event.attendees
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 2.5)
                    .fill(cal?.color ?? Theme.accent)
                    .frame(width: 5)
                VStack(alignment: .leading, spacing: 0) {
                    row(event, .title) {
                        Text(event.title)
                            .font(.title3.weight(.bold))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    row(event, .time) {
                        Text(event.whenText).font(.subheadline)
                    }
        // Videomøte (0.9): «Bli med» rett fra kortet, som i Fantastical
        if let video = event.videoURL {
            Link(destination: video) {
                Label(Self.videoNavn(video), systemImage: "video.fill")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .padding(.vertical, 6)
        }
        if let m = event.alertMinutes {
            row(event, .alert) {
                Label(m == -1 ? "Ingen varsel" : "Varsel " + CalEvent.varselTekst(m).lowercased(), systemImage: m == -1 ? "bell.slash" : "bell")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        if event.recurring {
            row(event, .repeatRule) {
                Label(rule?.description ?? "Gjentakende hendelse", systemImage: "repeat")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }

                }
            }

            Divider().padding(.vertical, 6)

            if let location = event.location, !location.isEmpty {
            row(event, .location) {
                Label(location, systemImage: "mappin.and.ellipse")
                    .font(.subheadline)
                    .lineLimit(2)
            }
        }
        row(event, .calendar) {
            HStack(spacing: 8) {
                Circle().fill(cal?.color ?? Theme.accent).frame(width: 10, height: 10)
                Text(cal?.name ?? "Kalender").font(.subheadline).lineLimit(1)
            }
        }
        if !guests.isEmpty {
            row(event, .attendees) {
                VStack(alignment: .leading, spacing: 2) {
                    Label("\(guests.count) deltakere", systemImage: "person.2")
                        .font(.subheadline)
                    ForEach(guests.prefix(4)) { a in
                        Text("\(a.displayName) · \(a.organizer ? "arrangør" : a.statusText.lowercased())")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    if guests.count > 4 {
                        Text("+ \(guests.count - 4) til").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        if let notes = event.notes, !notes.isEmpty {
            row(event, .notes) {
                Text(notes)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }
        }

        }
        .padding(12)
        .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    /// Forrige/neste hendelse som en dempet rad med klokkeslett og kalenderfarge, som i dagsbolken
    private func naboRad(_ target: CalEvent, forward: Bool) -> some View {
        let color = calendar.calendar(target.calendarKey)?.color ?? Theme.accent
        return Button {
            withAnimation(.snappy) { eventID = target.id }
        } label: {
            HStack(spacing: 10) {
                Text(target.allDay ? "hele\ndagen" : Self.klokke.string(from: target.start))
                    .font(.caption.monospacedDigit())
                    .multilineTextAlignment(.trailing)
                    .foregroundStyle(.secondary)
                    .frame(width: 42, alignment: .trailing)
                RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 4, height: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text(target.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(Self.naboDato(target)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: forward ? "chevron.down" : "chevron.up")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            .opacity(0.7)
        }
        .buttonStyle(.plain)
        .padding(.vertical, 4)
        .accessibilityLabel((forward ? "Neste: " : "Forrige: ") + target.title)
    }

    private static let klokke: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "nb_NO"); f.dateFormat = "HH:mm"; return f
    }()

    private static func naboDato(_ e: CalEvent) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "nb_NO"); f.dateFormat = "EEE d. MMM"
        let dag = f.string(from: e.start)
        if e.allDay { return dag }
        let min = Int(e.end.timeIntervalSince(e.start) / 60)
        let varighet = min % 60 == 0 ? "\(min / 60) t" : (min < 60 ? "\(min) min" : "\(min / 60) t \(min % 60) min")
        return dag + " · " + varighet
    }

    /// Fire like knapper under hendelsen: Rediger, Dupliser, Del og Slett (som i Kontakter)
    private func handlinger(_ event: CalEvent) -> some View {
        let writable = calendar.calendar(event.calendarKey)?.writable != false
        let delTekst = "\(event.title)\n\(event.whenText)" + ((event.location?.isEmpty == false) ? "\n\(event.location!)" : "")
        return HStack(spacing: 8) {
            Button { edit(event, .title) } label: { handling("Rediger", "pencil") }
                .disabled(!writable)
            Button { dupliser = true } label: { handling("Dupliser", "plus.square.on.square") }
            ShareLink(item: delTekst) { handling("Del", "square.and.arrow.up") }
            Button(role: .destructive) { askDelete = true } label: {
                handling(deleting ? "Sletter …" : "Slett", "trash")
            }
            .tint(.red)
            .disabled(deleting || !writable)
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.roundedRectangle(radius: 14))
        .padding(.top, 12)
        .padding(.bottom, 4)
    }

    private func handling(_ tekst: String, _ symbol: String) -> some View {
        VStack(spacing: 4) {
            Image(systemName: symbol).font(.title3)
            Text(tekst).font(.caption.weight(.semibold))
        }
        .frame(maxWidth: .infinity, minHeight: 50)
    }

    private func row<Content: View>(_ event: CalEvent, _ field: EditorField,
                                    @ViewBuilder _ content: () -> Content) -> some View {
        content()
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { edit(event, field) }
    }

    private func edit(_ event: CalEvent, _ field: EditorField) {
        editing = EditRequest(draft: EventDraft.editing(event, recurrence: rule), focus: field)
    }

    private func harAndre(_ event: CalEvent) -> Bool { event.attendees.contains { !$0.isSelf } }

    private func skjul(_ event: CalEvent, serie: Bool) {
        calendar.skjul(event, serie: serie)
        dismiss()
    }

    private func delete(_ event: CalEvent, _ scope: EditScope) async {
        deleting = true
        defer { deleting = false }
        do {
            let notify = event.attendees.contains { !$0.isSelf }
            try await calendar.delete(event, scope: scope, send: notify)
            dismiss()
        } catch {
            self.error = KalenderApp.beskriv(error)
        }
    }
}

/// Gjør arket akkurat høyt nok for innholdet, så ingenting må rulles fram.
private struct FitSheet: ViewModifier {
    let enabled: Bool
    let height: CGFloat

    @ViewBuilder
    func body(content: Content) -> some View {
        if enabled {
            content.presentationDetents([.height(min(max(height, 220), 700)), .large])
        } else {
            content
        }
    }
}
