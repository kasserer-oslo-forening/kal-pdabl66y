import SwiftUI

// MARK: - Handle- og huskeliste

struct ListeView: View {
    @EnvironmentObject var store: Store
    let type: String
    @State private var ny = ""
    @State private var frist: String? = Dato.idag
    @State private var visDato = false
    @State private var dato = Date()
    @State private var valgt = Set<String>()
    @FocusState private var fokus: Bool

    private var apne: [ListeRad] {
        store.liste.filter { $0.liste == type && !$0.done }.sorted { a, b in
            let fa = a.frist ?? "9", fb = b.frist ?? "9"
            return fa != fb ? fa < fb : a.created_at < b.created_at
        }
    }
    private var gjort: [ListeRad] { store.liste.filter { $0.liste == type && $0.done }.sorted { ($0.done_at ?? "") > ($1.done_at ?? "") } }

    var body: some View {
        List(selection: $valgt) {
            Section {
                HStack(spacing: 10) {
                    Image(systemName: "plus.circle.fill").foregroundStyle(.tint).font(.title3)
                    TextField(type == "handle" ? "Legg til vare" : "Legg til noe å huske", text: $ny)
                        .textFieldStyle(.plain)
                        .focused($fokus)
                        .onSubmit { leggTil() }
                    if type == "huske" {
                        Menu {
                            Button("I dag") { frist = Dato.idag }
                            Button("I morgen") { frist = Dato.imorgen }
                            Button("Velg dato …") { visDato = true }
                            Divider()
                            Button("Ingen dato") { frist = nil }
                        } label: {
                            Label(frist.map { Dato.fristTekst($0) } ?? "Ingen dato", systemImage: "calendar")
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                        .popover(isPresented: $visDato) {
                            VStack {
                                DatePicker("Frist", selection: $dato, in: Date()..., displayedComponents: .date)
                                    .datePickerStyle(.graphical).labelsHidden()
                                    .environment(\.locale, Dato.norsk)
                                Button("Bruk datoen") { frist = Dato.dag(dato); visDato = false }.keyboardShortcut(.defaultAction)
                            }
                            .padding()
                        }
                    }
                }
                .padding(.vertical, 4)
            }
            Section {
                if apne.isEmpty {
                    Text(type == "handle" ? "Ingenting å handle." : "Ingenting å huske.").foregroundStyle(.secondary)
                }
                ForEach(apne) { r in ListeRadMac(rad: r, visFrist: true).tag(r.id) }
            }
            if !gjort.isEmpty {
                Section("Fullført de siste timene") {
                    ForEach(gjort) { r in ListeRadMac(rad: r, visFrist: false).tag(r.id) }
                }
            }
        }
        .listStyle(.inset)
        .navigationTitle(type == "handle" ? "Handleliste" : "Huskeliste")
        .navigationSubtitle("\(apne.count) igjen")
        .onDeleteCommand { slettValgte() }
        .onAppear { fokus = true }
    }

    private func leggTil() {
        let t = ny
        ny = ""
        Task { await store.leggTil(t, liste: type, frist: frist) }
        fokus = true
    }

    private func slettValgte() {
        for id in valgt { if let r = store.liste.first(where: { $0.id == id }) { Task { await store.slett(r) } } }
        valgt = []
    }
}

struct ListeRadMac: View {
    @EnvironmentObject var store: Store
    let rad: ListeRad
    let visFrist: Bool

    var body: some View {
        HStack {
            Toggle(isOn: Binding(get: { rad.done }, set: { _ in Task { await store.veksle(rad) } })) {
                Text(rad.tekst)
                    .strikethrough(rad.done)
                    .foregroundStyle(rad.done ? .secondary : .primary)
            }
            .toggleStyle(.checkbox)
            Spacer()
            if visFrist, let f = rad.frist {
                Text(Dato.fristTekst(f))
                    .foregroundStyle(!rad.done && f <= Dato.idag ? Color.red : Color.secondary)
                    .font(.callout)
            }
            if let av = rad.laget_av, av != store.hvem {
                Text(av).font(.caption).foregroundStyle(.tertiary)
            }
        }
        .contentShape(Rectangle())
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) { Task { await store.slett(rad) } } label: { Label("Slett", systemImage: "trash") }
        }
        .swipeActions(edge: .leading) {
            Button { Task { await store.veksle(rad) } } label: { Label(rad.done ? "Ikke ferdig" : "Ferdig", systemImage: "checkmark") }
                .tint(.green)
        }
        .contextMenu {
            Button(rad.done ? "Merk som ikke ferdig" : "Merk som ferdig") { Task { await store.veksle(rad) } }
            Button("Kopier tekst") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(rad.tekst, forType: .string)
            }
            Divider()
            Button("Slett", role: .destructive) { Task { await store.slett(rad) } }
        }
    }
}

// MARK: - Beskjeder

struct BeskjederView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var synk: Synk

    var body: some View {
        List {
            if store.beskjeder.isEmpty {
                ContentUnavailableView("Ingen beskjeder", systemImage: "heart",
                                       description: Text("Skriv eller tegn en beskjed med ⇧⌘N."))
            }
            ForEach(store.beskjeder) { b in
                let ny = b.sett_at == nil && store.erTilMeg(b)
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        if ny { Circle().fill(.pink).frame(width: 8, height: 8) }
                        Text("Fra \(b.fra ?? "?") til \(b.til == "Alle" ? "alle" : (b.til ?? "alle"))")
                        Spacer()
                        Text(Dato.naar(b.created_at) + (b.fra == store.hvem && b.sett_at != nil ? " · Sett" : ""))
                    }
                    .font(.callout).foregroundStyle(.secondary)
                    if let t = b.tekst, !t.isEmpty { Text(t).font(.title2).textSelection(.enabled) }
                    if let t = b.tegning, !t.strokes.isEmpty { TegningVisning(tegning: t).frame(maxWidth: 520) }
                }
                .padding(.vertical, 8)
                .contextMenu {
                    Button("Fjern", role: .destructive) { Task { await store.fjern(b) } }
                }
                .swipeActions {
                    Button(role: .destructive) { Task { await store.fjern(b) } } label: { Label("Fjern", systemImage: "archivebox") }
                }
            }
        }
        .listStyle(.inset)
        .navigationTitle("Beskjeder")
    }
}

/// Tegner en lagret tegning (samme format og samme beregning som iPhone, Android og nettsiden).
struct TegningVisning: View {
    let tegning: Tegning
    var body: some View {
        Canvas { ctx, size in tegnStreker(tegning.strokes, ctx: ctx, size: size) }
            .aspectRatio(tegning.w / max(tegning.h, 0.1), contentMode: .fit)
            .background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 10))
            .accessibilityLabel("Tegning")
    }
}

func tegnStreker(_ streker: [Strek], ctx: GraphicsContext, size: CGSize) {
    for s in streker where !s.p.isEmpty {
        let pts = s.p.map { CGPoint(x: $0[0] * size.width, y: ($0.count > 1 ? $0[1] : 0) * size.height) }
        var path = Path()
        path.move(to: pts[0])
        if pts.count == 1 { path.addLine(to: CGPoint(x: pts[0].x + 0.1, y: pts[0].y)) }
        if pts.count > 2 {
            for i in 1..<(pts.count - 1) {
                path.addQuadCurve(to: CGPoint(x: (pts[i].x + pts[i + 1].x) / 2, y: (pts[i].y + pts[i + 1].y) / 2), control: pts[i])
            }
        }
        if pts.count > 1 { path.addLine(to: pts[pts.count - 1]) }
        let snitt = s.p.reduce(0.0) { $0 + ($1.count > 2 ? $1[2] : 0.5) } / Double(s.p.count)
        ctx.stroke(path, with: .color(Color(hex: s.c)),
                   style: StrokeStyle(lineWidth: s.w * (0.6 + snitt) * 1.6 * size.width / 1000, lineCap: .round, lineJoin: .round))
    }
}

struct NyBeskjedArk: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var fra = "Tor"
    @State private var til = "Elisabeth"
    @State private var tekst = ""
    @State private var streker: [Strek] = []
    @State private var aktiv: Strek?
    @State private var farge = "#ff2d55"
    @State private var bredde = 6.0
    private let farger = ["#ff2d55", "#ff3b30", "#ff9500", "#34c759", "#007aff", "#af52de", "#000000"]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Ny beskjed").font(.title2.bold())
            HStack(spacing: 20) {
                Picker("Fra", selection: $fra) { Text("Tor").tag("Tor"); Text("Elisabeth").tag("Elisabeth") }
                    .fixedSize()
                Picker("Til", selection: $til) { Text("Elisabeth").tag("Elisabeth"); Text("Tor").tag("Tor"); Text("Alle").tag("Alle") }
                    .fixedSize()
            }
            TextField("Skriv en beskjed (valgfritt)", text: $tekst, axis: .vertical)
                .lineLimit(1...4)
                .textFieldStyle(.roundedBorder)
            HStack(spacing: 8) {
                ForEach(farger, id: \.self) { f in
                    Button { farge = f } label: {
                        Circle().fill(Color(hex: f)).frame(width: 22, height: 22)
                            .overlay(Circle().strokeBorder(.primary, lineWidth: farge == f ? 2 : 0).padding(-3))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Farge")
                }
                Divider().frame(height: 20)
                Slider(value: $bredde, in: 2...16) { Text("Strek") }.frame(width: 140)
                Spacer()
                Button("Angre strek") { _ = streker.popLast() }.disabled(streker.isEmpty)
                Button("Tøm") { streker = [] }.disabled(streker.isEmpty)
            }
            GeometryReader { g in
                Canvas { ctx, size in tegnStreker(streker + (aktiv.map { [$0] } ?? []), ctx: ctx, size: size) }
                    .background(Color(nsColor: .textBackgroundColor), in: .rect(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.separator))
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { v in
                            let x = Double(min(max(v.location.x / g.size.width, 0), 1))
                            let y = Double(min(max(v.location.y / g.size.height, 0), 1))
                            let p: [Double] = [(x * 10000).rounded() / 10000, (y * 10000).rounded() / 10000, 0.5]
                            if aktiv == nil { aktiv = Strek(c: farge, w: bredde, p: [p]) } else { aktiv?.p.append(p) }
                        }
                        .onEnded { _ in if let a = aktiv { streker.append(a) }; aktiv = nil })
            }
            .aspectRatio(4.0 / 3.0, contentMode: .fit)
            Text("Tegn med musen eller styreflaten.").font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("Avbryt") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Send") {
                    let t = tekst.trimmingCharacters(in: .whitespacesAndNewlines)
                    let tegning = streker.isEmpty ? nil : Tegning(w: 4, h: 3, strokes: streker)
                    UserDefaults.standard.set(fra, forKey: "sisteFra")
                    Task { _ = await store.send(fra: fra, til: til, tekst: t.isEmpty ? nil : t, tegning: tegning) }
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(tekst.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && streker.isEmpty)
            }
        }
        .padding(22)
        .frame(width: 560)
        .onAppear {
            fra = store.hvem
            til = fra == "Tor" ? "Elisabeth" : "Tor"
        }
    }
}
