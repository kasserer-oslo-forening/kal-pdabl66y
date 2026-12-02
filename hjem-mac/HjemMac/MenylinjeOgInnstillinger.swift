import SwiftUI
import EventKit

// MARK: - Menylinjen

/// Lite vindu fra hus-ikonet i menylinjen: været, husk i dag, rask handleliste og siste beskjed.
struct Menylinje: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var data: MacData
    @EnvironmentObject var synk: Synk
    @Environment(\.openWindow) private var openWindow
    @State private var ny = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !store.innlogget {
                Text("Du er ikke logget inn.").foregroundStyle(.secondary)
                Button("Åpne Hjem og logg inn") { apne(nil) }
            } else {
                if let v = store.vaer, let n = VaerHjelp.naa(v) {
                    HStack(spacing: 10) {
                        Image(systemName: VaerTjeneste.sfSymbol(n.symbol)).symbolRenderingMode(.multicolor).font(.title)
                        Text("\(Int(n.temp.rounded()))°").font(.title.weight(.light)).monospacedDigit()
                        Text(VaerTjeneste.navn(n.symbol)).foregroundStyle(.secondary)
                    }
                    if let varsel = VaerHjelp.varsel(v) { Label(varsel, systemImage: "umbrella.fill").foregroundStyle(.blue) }
                }
                let huske = store.liste.filter { $0.liste == "huske" && !$0.done && ($0.frist ?? "9") <= Dato.idag }
                if !huske.isEmpty {
                    Divider()
                    Text("Husk i dag").font(.headline)
                    ForEach(huske) { ListeRadMac(rad: $0, visFrist: false) }
                }
                Divider()
                let h = store.liste.filter { $0.liste == "handle" && !$0.done }
                Text("Handleliste · \(h.count)").font(.headline)
                if !h.isEmpty {
                    Text(h.prefix(8).map(\.tekst).joined(separator: ", ") + (h.count > 8 ? " …" : "")).foregroundStyle(.secondary)
                }
                TextField("Legg til vare", text: $ny)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { let t = ny; ny = ""; Task { await store.leggTil(t, liste: "handle", frist: nil) } }
                if let b = store.beskjeder.first {
                    Divider()
                    Text("Beskjed fra \(b.fra ?? "?") · \(Dato.naar(b.created_at))").font(.headline)
                    if let t = b.tekst, !t.isEmpty { Text(t) }
                    if let t = b.tegning, !t.strokes.isEmpty { TegningVisning(tegning: t).frame(maxHeight: 120) }
                }
                Divider()
                HStack {
                    Button("Ny beskjed …") { apne(nil); synk.visNyBeskjed = true }
                    Spacer()
                    Button("Åpne Hjem") { apne(.oversikt) }
                }
            }
            HStack {
                Spacer()
                Button("Avslutt Hjem") { NSApplication.shared.terminate(nil) }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(width: 320)
    }

    private func apne(_ s: Seksjon?) {
        if let s { synk.valgt = s }
        openWindow(id: "hoved")
        NSApplication.shared.activate()
    }
}

// MARK: - Innstillinger (⌘,)

struct InnstillingerVindu: View {
    var body: some View {
        TabView {
            GenereltInnst().tabItem { Label("Generelt", systemImage: "gearshape") }
            KalenderInnst().tabItem { Label("Kalendere", systemImage: "calendar") }
            KontoInnst().tabItem { Label("Konto", systemImage: "person.crop.circle") }
        }
        .frame(width: 480)
        .padding(20)
    }
}

struct GenereltInnst: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var varsler: Varsler
    @AppStorage("menylinje") private var menylinje = true
    @State private var henter = false

    var body: some View {
        Form {
            Picker("Hvem bruker Mac-en", selection: $store.hvem) {
                Text("Tor").tag("Tor")
                Text("Elisabeth").tag("Elisabeth")
            }
            Toggle("Vis Hjem i menylinjen", isOn: $menylinje)
            Toggle("Varsle om nye beskjeder og ting på listene", isOn: $varsler.pa)
            if let f = varsler.feil { Text(f).foregroundStyle(.red).font(.caption) }
            LabeledContent("Posisjon for været") {
                HStack {
                    Text(store.sted?.navn ?? "Ikke valgt").foregroundStyle(.secondary)
                    Button("Bruk denne Mac-en") { Task { henter = true; await store.settPosisjon(); henter = false } }
                        .disabled(henter)
                }
            }
            Text("Posisjonen deles av alle enhetene. Værdata fra MET Norway (yr).").font(.caption).foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
    }
}

struct KalenderInnst: View {
    @EnvironmentObject var data: MacData
    @State private var skjult: [String] = UserDefaults.standard.stringArray(forKey: "skjulteKalendere") ?? []

    var body: some View {
        Form {
            if data.kalendere.isEmpty {
                Text("Hjem har ikke tilgang til kalenderne, eller det finnes ingen.").foregroundStyle(.secondary)
            }
            ForEach(data.kalendere, id: \.calendarIdentifier) { k in
                Toggle(isOn: Binding(get: { !skjult.contains(k.calendarIdentifier) }, set: { v in
                    if v { skjult.removeAll { $0 == k.calendarIdentifier } } else { skjult.append(k.calendarIdentifier) }
                    UserDefaults.standard.set(skjult, forKey: "skjulteKalendere")
                    Task { await data.lastKalender() }
                })) {
                    HStack { Circle().fill(Color(cgColor: k.cgColor)).frame(width: 10, height: 10); Text(k.title) }
                }
            }
        }
        .formStyle(.grouped)
    }
}

struct KontoInnst: View {
    @EnvironmentObject var store: Store
    var body: some View {
        Form {
            LabeledContent("Innlogget som", value: store.innlogget ? (API.shared.email ?? "") : "Ikke logget inn")
            if store.innlogget {
                Button("Logg ut", role: .destructive) { store.loggUt() }
            }
            LabeledContent("Versjon", value: (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
                           + " (" + (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") + ")")
        }
        .formStyle(.grouped)
    }
}
