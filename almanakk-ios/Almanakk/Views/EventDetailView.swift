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
        .toolbar {
            // Bla til forrige/neste hendelse – knappene har kalenderfargen og navnet til hendelsen
            if let event {
                let near = calendar.neighbors(of: event)
                if let prev = near.previous {
                    ToolbarItem(placement: .topBarLeading) { jumpButton(prev, forward: false) }
                }
                if let next = near.next {
                    ToolbarItem(placement: .topBarTrailing) { jumpButton(next, forward: true) }
                }
            }
        }
        .sensoryFeedback(.selection, trigger: eventID)
        .sheet(item: $editing) { request in
            EventEditorView(draft: request.draft, focus: request.focus) { newID in
                if let newID { eventID = newID } else { dismiss() }
            }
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
        let cal = calendar.calendar(event.calendarKey)
        let guests = event.attendees
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                // Trykk rett på et felt for å endre det (som før). I tillegg en liten Rediger-knapp og
                // en meny med Slett, så du slipper å rulle ned (Tor 1.12.2026)
                HStack(spacing: 8) {
                    Spacer()
                    Button("Rediger") { edit(event, .title) }
                        .font(.subheadline.weight(.medium))
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    Menu {
                        ShareLink(item: "\(event.title)\n\(event.whenText)" + ((event.location?.isEmpty == false) ? "\n\(event.location!)" : "")) {
                            Label("Del", systemImage: "square.and.arrow.up")
                        }
                        Button(role: .destructive) { askDelete = true } label: { Label("Slett hendelse", systemImage: "trash") }
                    } label: {
                        Image(systemName: "ellipsis").frame(width: 32, height: 28)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityLabel("Mer")
                }
                .padding(.bottom, 2)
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

                if let error {
                    Text(error).font(.footnote).foregroundStyle(.red).padding(.top, 6)
                }

                Button(role: .destructive) {
                    askDelete = true
                } label: {
                    Text(deleting ? "Sletter …" : "Slett hendelse").font(.subheadline)
                }
                .disabled(deleting)
                .padding(.top, 12)
            }
            .padding(.horizontal, 20)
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
            Button("Avbryt", role: .cancel) {}
        } message: {
            if event.attendees.contains(where: { !$0.isSelf }) {
                Text("Deltakerne får beskjed om at møtet er avlyst.")
            }
        }
    }

    private func jumpButton(_ target: CalEvent, forward: Bool) -> some View {
        let color = calendar.calendar(target.calendarKey)?.color ?? Theme.accent
        return Button {
            withAnimation(.snappy) { eventID = target.id }
        } label: {
            HStack(spacing: 4) {
                if !forward { Image(systemName: "chevron.left").font(.footnote.weight(.semibold)) }
                Text(target.title).lineLimit(1)
                if forward { Image(systemName: "chevron.right").font(.footnote.weight(.semibold)) }
            }
            .font(.subheadline.weight(.semibold))
            .frame(maxWidth: 140)
        }
        .buttonStyle(.borderedProminent)
        .tint(color)
        .accessibilityLabel((forward ? "Neste: " : "Forrige: ") + target.title)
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

    private func delete(_ event: CalEvent, _ scope: EditScope) async {
        deleting = true
        defer { deleting = false }
        do {
            let notify = event.attendees.contains { !$0.isSelf }
            try await calendar.delete(event, scope: scope, send: notify)
            dismiss()
        } catch {
            self.error = ErrorText.describe(error)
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
