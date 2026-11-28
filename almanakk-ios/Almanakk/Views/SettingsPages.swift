import SwiftUI

// MARK: Utseende

/// Velg lys, mørk eller automatisk – med små forhåndsvisninger som i Fantastical
struct AppearancePicker: View {
    @EnvironmentObject var settings: SettingsStore

    private let options: [(key: String, title: String)] = [("system", "Automatisk"), ("light", "Lys"), ("dark", "Mørk")]

    var body: some View {
        HStack(spacing: 14) {
            ForEach(options, id: \.key) { option in
                let selected = settings.appearance == option.key
                Button {
                    settings.appearance = option.key
                } label: {
                    VStack(spacing: 8) {
                        PhonePreview(style: option.key)
                            .padding(6)
                            .background(selected ? Theme.accent : Color(.tertiarySystemFill),
                                        in: RoundedRectangle(cornerRadius: 14))
                        Text(option.title)
                            .font(.subheadline.weight(selected ? .semibold : .regular))
                            .foregroundStyle(selected ? Color.primary : Color.secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 6)
    }
}

private struct PhonePreview: View {
    let style: String

    var body: some View {
        let top: Color = style == "dark" ? Color(white: 0.18) : .white
        let bottom: Color = style == "light" ? .white : Color(white: 0.12)
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                RoundedRectangle(cornerRadius: 2).fill(.red).frame(width: 18, height: 4)
                HStack(spacing: 5) {
                    Circle().stroke(Theme.accent, lineWidth: 2).frame(width: 8, height: 8)
                    ForEach(0..<3, id: \.self) { _ in Circle().fill(.gray.opacity(0.5)).frame(width: 5, height: 5) }
                }
            }
            .padding(7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(top)
            VStack(alignment: .leading, spacing: 5) {
                ForEach([Color.yellow, .cyan, .purple, .orange, .green], id: \.self) { c in
                    HStack(spacing: 4) {
                        Circle().fill(c).frame(width: 5, height: 5)
                        RoundedRectangle(cornerRadius: 1).fill(.gray.opacity(0.5)).frame(width: 26, height: 3)
                    }
                }
            }
            .padding(7)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(bottom)
        }
        .frame(width: 62, height: 104)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(.black, lineWidth: 2.5))
    }
}

// MARK: Vær

struct WeatherSettingsView: View {
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var weather: WeatherStore
    @State private var search = ""
    @State private var results: [WeatherPlace] = []
    @State private var changing = false

    var body: some View {
        Form {
            Section {
                Toggle("Vis vær", isOn: $settings.showWeather)
                    .onChange(of: settings.showWeather) { _, on in
                        if on { Task { await weather.refreshIfNeeded(force: true) } }
                    }
            }

            if settings.showWeather {
                Section {
                    LabeledContent("Sted") {
                        Text(settings.weatherPlace?.name
                             ?? "Nåværende posisjon" + (weather.placeName.map { " (\($0))" } ?? ""))
                    }
                    if changing {
                        TextField("Søk etter sted", text: $search)
                            .onSubmit { Task { results = await WeatherStore.search(search) } }
                        ForEach(results, id: \.self) { place in
                            Button(place.name) {
                                settings.weatherPlace = place
                                changing = false
                                results = []
                                Task { await weather.refreshIfNeeded(force: true) }
                            }
                        }
                        if settings.weatherPlace != nil {
                            Button("Bruk nåværende posisjon") {
                                settings.weatherPlace = nil
                                changing = false
                                Task { await weather.refreshIfNeeded(force: true) }
                            }
                        }
                    } else {
                        Button("Endre sted") { changing = true }
                    }
                } footer: {
                    Text("Almanakk bruker posisjonen din, eller stedet du velger, til å vise været for de neste dagene i kalenderen.")
                }

                if let error = weather.error {
                    Text(error).font(.footnote).foregroundStyle(.red)
                }

                Section {
                    VStack(spacing: 4) {
                        Text("yr").font(.system(size: 40, weight: .heavy, design: .rounded))
                            .foregroundStyle(Color(red: 0, green: 0.48, blue: 0.75))
                        Text("Værdata fra Yr, levert av NRK og Meteorologisk institutt")
                            .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                }
            }
        }
        .navigationTitle("Vær")
        .navigationBarTitleDisplayMode(.inline)
    }
}
