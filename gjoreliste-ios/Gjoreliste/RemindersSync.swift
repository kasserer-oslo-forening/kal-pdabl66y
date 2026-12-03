import Foundation
import EventKit
import CoreLocation

/// Synk med Påminnelser (endret av Tor 3.12.2026 – ikke dobbel liste, ikke flere varsler):
/// - Bare oppgaver med sted (f.eks. «når jeg kommer til butikken») ligger i Påminnelser, uten dato,
///   så det eneste varselet er stedsvarselet. Alle andre oppgaver holdes utenfor Påminnelser.
/// - Det du sier til Siri («minn meg på at jeg har tatt oppvasken»), blir hentet inn som oppgave
///   (krysset av hvis det er gjort) og forsvinner så fra Påminnelser. Har påminnelsen et sted, beholdes den.
/// - Krysser du av en påminnelse (også på klokka eller med Siri), blir oppgaven gjort i databasen.
/// - En ny påminnelse du lager i listen, blir en ny oppgave som Claude sorterer (needs_triage).
/// - Utsetter eller stryker du en oppgave, forsvinner påminnelsen.
@MainActor
final class RemindersSync {
    static let shared = RemindersSync()
    let ek = EKEventStore()
    private var running = false
    static let listName = "Gjøreliste"

    private func calendar() -> EKCalendar? {
        if let c = ek.calendars(for: .reminder).first(where: { $0.title == Self.listName }) { return c }
        let c = EKCalendar(for: .reminder, eventStore: ek)
        c.title = Self.listName
        guard let source = ek.defaultCalendarForNewReminders()?.source
                ?? ek.sources.first(where: { $0.sourceType == .local }) else { return nil }
        c.source = source
        do { try ek.saveCalendar(c, commit: true); return c } catch { return nil }
    }

    private func fetch(_ cal: EKCalendar) async -> [EKReminder] {
        let pred = ek.predicateForReminders(in: [cal])
        return await withCheckedContinuation { cont in
            ek.fetchReminders(matching: pred) { cont.resume(returning: $0 ?? []) }
        }
    }

    private func access() async -> Bool {
        switch EKEventStore.authorizationStatus(for: .reminder) {
        case .fullAccess: return true
        case .notDetermined: return (try? await ek.requestFullAccessToReminders()) ?? false
        default: return false
        }
    }

    private func fill(_ r: EKReminder, from t: TaskRow, _ s: Store, isNew: Bool) -> Bool {
        var changed = false
        if r.title != t.t { r.title = t.t; changed = true }
        // Ingen dato i Påminnelser (Tor 3.12.2026): en dato gir et ekstra varsel. Stedsvarselet er nok.
        if r.dueDateComponents != nil { r.dueDateComponents = nil; changed = true }
        if isNew, let w = t.w, !w.isEmpty { r.notes = w; changed = true }
        let prio = t.star == 1 ? 1 : (t.i == 2 ? 5 : 0)   // 1 = høy, 5 = middels
        if r.priority != prio { r.priority = prio; changed = true }
        if stedAlarm(r, t.sted) { changed = true }
        return changed
    }

    /// Steds-påminnelse (Tor 1.12.2026): har oppgaven et sted, får påminnelsen et varsel når Tor kommer fram
    /// (geofence i Påminnelser, som «Når jeg kommer fram» i Apples app). Fjernes når stedet tas bort.
    private func stedAlarm(_ r: EKReminder, _ sted: Sted?) -> Bool {
        let lok = (r.alarms ?? []).filter { $0.structuredLocation != nil }
        guard let st = sted else {
            lok.forEach { r.removeAlarm($0) }
            return !lok.isEmpty
        }
        let radius = st.radius ?? 150
        let finnes = lok.count == 1 && lok.contains { a in
            guard let s = a.structuredLocation, let g = s.geoLocation else { return false }
            return a.proximity == .enter && abs(s.radius - radius) < 1
                && abs(g.coordinate.latitude - st.lat) < 0.00005 && abs(g.coordinate.longitude - st.lon) < 0.00005
        }
        if finnes { return false }
        lok.forEach { r.removeAlarm($0) }
        let sl = EKStructuredLocation(title: st.navn ?? "Hjemme")
        sl.geoLocation = CLLocation(latitude: st.lat, longitude: st.lon)
        sl.radius = radius
        let a = EKAlarm()
        a.structuredLocation = sl
        a.proximity = .enter
        r.addAlarm(a)
        return true
    }

    /// Stedet fra et stedsvarsel på påminnelsen (f.eks. laget med Siri: «når jeg kommer til butikken»).
    private func sted(_ r: EKReminder) -> Sted? {
        guard let a = (r.alarms ?? []).first(where: { $0.structuredLocation?.geoLocation != nil }),
              let sl = a.structuredLocation, let g = sl.geoLocation else { return nil }
        return Sted(navn: sl.title, lat: g.coordinate.latitude, lon: g.coordinate.longitude,
                    radius: sl.radius > 0 ? sl.radius : nil)
    }

    /// Den eksterne id-en overlever iCloud-synk bedre enn den interne.
    private func rid(_ r: EKReminder) -> String { r.calendarItemExternalIdentifier ?? r.calendarItemIdentifier }
    private func norm(_ s: String?) -> String { (s ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }

    func run(store s: Store) async {
        guard !running, s.syncReminders, s.loggedIn else { return }
        running = true
        defer { running = false }
        guard await access(), let cal = calendar() else { return }

        let reminders = await fetch(cal)
        var byId: [String: EKReminder] = [:]
        for r in reminders {
            byId[r.calendarItemIdentifier] = r
            if let ext = r.calendarItemExternalIdentifier { byId[ext] = r }
        }
        // Bare oppgaver med sted ligger i Påminnelser (Tor 3.12.2026). Toppen av lista synkes ikke lenger.
        let top = s.tasks.filter { $0.sted != nil && $0.done != true && $0.dropped != true && !s.isHist($0) }
        let topIds = Set(top.map(\.id))
        var linked = Set<String>()

        // 1. Oppgaver som allerede har en påminnelse
        for t in s.tasks {
            guard let rid = t.reminder_id else { continue }
            guard let r = byId[rid] else {
                // Påminnelsen er borte. Trengs den, lages den på nytt i steg 3.
                if !topIds.contains(t.id) { await s.setReminderId(t.id, nil) }
                continue
            }
            if linked.contains(r.calendarItemIdentifier) {
                // To oppgaver peker på samme påminnelse – slipp den andre
                await s.setReminderId(t.id, nil)
                continue
            }
            linked.insert(r.calendarItemIdentifier)
            let finished = t.done == true || t.dropped == true
            if r.isCompleted {
                if !finished && !s.isHist(t) { await s.complete(t, fromReminders: true) }
                continue
            }
            if finished {
                r.isCompleted = true
                try? ek.save(r, commit: false)
                continue
            }
            if !topIds.contains(t.id) {
                try? ek.remove(r, commit: false)
                await s.setReminderId(t.id, nil)
                continue
            }
            if fill(r, from: t, s, isNew: false) { try? ek.save(r, commit: false) }
        }

        // 2. Påminnelser uten kobling: finnes oppgaven fra før (samme tittel), kobles de sammen.
        //    Bare helt nye påminnelser du har laget selv, blir nye oppgaver.
        for r in reminders where !r.isCompleted && !linked.contains(r.calendarItemIdentifier) {
            let title = norm(r.title)
            let open = s.tasks.first { norm($0.t) == title && $0.done != true && $0.dropped != true }
            let any = open ?? s.tasks.first { norm($0.t) == title }
            if let match = any {
                if let other = match.reminder_id, let o = byId[other], o.calendarItemIdentifier != r.calendarItemIdentifier {
                    try? ek.remove(r, commit: false)          // en ekstra kopi av samme oppgave
                } else if match.done == true || match.dropped == true {
                    r.isCompleted = true
                    try? ek.save(r, commit: false)
                } else if topIds.contains(match.id) {
                    linked.insert(r.calendarItemIdentifier)
                    await s.setReminderId(match.id, rid(r))
                } else {
                    try? ek.remove(r, commit: false)
                }
                continue
            }
            linked.insert(r.calendarItemIdentifier)
            await s.addFromReminder(title: r.title ?? "", reminderId: rid(r), due: r.dueDateComponents, sted: sted(r))
        }

        // 3. Oppgaver øverst i lista som mangler påminnelse
        for t in top {
            guard let cur = s.tasks.first(where: { $0.id == t.id }) else { continue }
            if let id = cur.reminder_id, byId[id] != nil { continue }
            let r = EKReminder(eventStore: ek)
            r.calendar = cal
            _ = fill(r, from: t, s, isNew: true)
            do {
                try ek.save(r, commit: true)
                await s.setReminderId(t.id, rid(r))
            } catch {}
        }
        try? ek.commit()
    }
}
