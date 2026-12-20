import SwiftUI
import CoreLocation

/// Wetter für die Startseite (Kai, 20.12.2026): Der Rauch hinter den Kacheln richtet sich nach Wetter und
/// Tageszeit, oben neben dem Datum steht eine kleine Vorhersage. Daten von Open-Meteo (frei, ohne Konto),
/// nur für einen groben Ort (eine Nachkommastelle, etwa 10 km). Ohne Standort gilt die Zeitzone als Ort,
/// ohne Daten nur Rauch nach Tageszeit. Ausschaltbar unter Aussehen (UiState `home_weather`, "0" = aus).
@MainActor
final class WeatherModel: NSObject, ObservableObject, CLLocationManagerDelegate {
    static let shared = WeatherModel()

    enum Mood: Equatable { case neutral, sun, cloud, rain, snow, night }

    struct Day: Identifiable, Equatable {
        let id: String
        let label: String
        let code: Int
        let high: Double
        let low: Double
    }

    @Published private(set) var mood: Mood = WeatherModel.timeMood()
    @Published private(set) var temperature: Double?
    @Published private(set) var code: Int?
    @Published private(set) var days: [Day] = []
    @Published private(set) var enabled = AppCore.engine?.uiState(key: "home_weather") != "0"

    private let locator = CLLocationManager()
    private var place: (Double, Double)?
    private var loop: Task<Void, Never>?
    private var lastFetch: Date?

    private override init() {
        super.init()
        locator.delegate = self
        locator.desiredAccuracy = kCLLocationAccuracyReduced
        if let saved = AppCore.engine?.uiState(key: "weather_place"), !saved.isEmpty {
            let parts = saved.split(separator: ",").compactMap { Double($0) }
            if parts.count == 2 { place = (parts[0], parts[1]) }
        }
    }

    func setEnabled(_ on: Bool) {
        enabled = on
        _ = try? AppCore.engine?.setUiState(key: "home_weather", value: on ? "1" : "0")
        if on { start() } else {
            loop?.cancel(); loop = nil
            temperature = nil; code = nil; days = []
            mood = Self.timeMood()
        }
    }

    /// Startet beim Öffnen der Startseite. Holt höchstens alle 30 Minuten neue Daten.
    func start() {
        guard enabled else { mood = Self.timeMood(); return }
        askLocation()
        guard loop == nil else {
            if let lastFetch, Date().timeIntervalSince(lastFetch) > 1800 { Task { await fetch() } }
            return
        }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.fetch()
                try? await Task.sleep(nanoseconds: 1_800_000_000_000)
            }
        }
    }

    private func askLocation() {
        switch locator.authorizationStatus {
        case .notDetermined: locator.requestWhenInUseAuthorization()
        case .authorized, .authorizedAlways: locator.requestLocation()
        default: break
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            let s = manager.authorizationStatus
            if s == .authorized || s == .authorizedAlways { manager.requestLocation() }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let c = locations.last?.coordinate else { return }
        let lat = (c.latitude * 10).rounded() / 10, lon = (c.longitude * 10).rounded() / 10
        Task { @MainActor in
            let moved = self.place.map { abs($0.0 - lat) > 0.05 || abs($0.1 - lon) > 0.05 } ?? true
            self.place = (lat, lon)
            _ = try? AppCore.engine?.setUiState(key: "weather_place", value: "\(lat),\(lon)")
            if moved { await self.fetch() }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}

    /// Ohne Standort: grober Ort nach Zeitzone.
    private static func zonePlace() -> (Double, Double)? {
        let table: [String: (Double, Double)] = [
            "Europe/Berlin": (50.1, 8.7), "Europe/Vienna": (48.2, 16.4), "Europe/Zurich": (47.4, 8.5),
            "Europe/Amsterdam": (52.4, 4.9), "Europe/Paris": (48.9, 2.4), "Europe/London": (51.5, -0.1),
            "Europe/Madrid": (40.4, -3.7), "Europe/Rome": (41.9, 12.5), "Europe/Copenhagen": (55.7, 12.6),
        ]
        return table[TimeZone.current.identifier]
    }

    private func fetch() async {
        mood = Self.timeMood()
        guard enabled, let (lat, lon) = place ?? Self.zonePlace() else { return }
        let url = URL(string: String(format: "https://api.open-meteo.com/v1/forecast?latitude=%.1f&longitude=%.1f&current=temperature_2m,weather_code,is_day&daily=weather_code,temperature_2m_max,temperature_2m_min&timezone=auto&forecast_days=4", lat, lon))!
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("Mail42", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let answer = try? JSONDecoder().decode(Answer.self, from: data) else { return }
        lastFetch = Date()
        temperature = answer.current.temperature_2m
        code = answer.current.weather_code
        let isDay = answer.current.is_day == 1
        mood = isDay ? Self.mood(code: answer.current.weather_code) : .night
        let names = ["Heute", "Morgen"]
        let parse = DateFormatter(); parse.dateFormat = "yyyy-MM-dd"; parse.locale = Locale(identifier: "en_US_POSIX")
        let weekday = DateFormatter(); weekday.locale = Locale(identifier: "de_DE"); weekday.dateFormat = "EEEE"
        days = answer.daily.time.indices.compactMap { i in
            guard i < answer.daily.weather_code.count, i < answer.daily.temperature_2m_max.count,
                  i < answer.daily.temperature_2m_min.count else { return nil }
            let key = answer.daily.time[i]
            let label = i < names.count ? names[i] : (parse.date(from: key).map { weekday.string(from: $0) } ?? key)
            return Day(id: key, label: label, code: answer.daily.weather_code[i],
                       high: answer.daily.temperature_2m_max[i], low: answer.daily.temperature_2m_min[i])
        }
    }

    private struct Answer: Decodable {
        struct Current: Decodable { let temperature_2m: Double; let weather_code: Int; let is_day: Int }
        struct Daily: Decodable {
            let time: [String]; let weather_code: [Int]
            let temperature_2m_max: [Double]; let temperature_2m_min: [Double]
        }
        let current: Current
        let daily: Daily
    }

    static func timeMood() -> Mood {
        let h = Calendar.current.component(.hour, from: Date())
        return (h >= 18 || h < 7) ? .night : .neutral
    }

    static func mood(code: Int) -> Mood {
        switch code {
        case 0, 1: return .sun
        case 2, 3, 45, 48: return .cloud
        case 71...77, 85, 86: return .snow
        default: return .rain
        }
    }

    /// WMO-Wettercode als SF-Symbol und kurzes Wort.
    static func symbol(_ code: Int, night: Bool = false) -> String {
        switch code {
        case 0: return night ? "moon.stars" : "sun.max"
        case 1, 2: return night ? "cloud.moon" : "cloud.sun"
        case 3: return "cloud"
        case 45, 48: return "cloud.fog"
        case 51...57: return "cloud.drizzle"
        case 61...67, 80...82: return "cloud.rain"
        case 71...77, 85, 86: return "cloud.snow"
        case 95...99: return "cloud.bolt.rain"
        default: return "cloud"
        }
    }

    static func word(_ code: Int) -> String {
        switch code {
        case 0: return "Sonne"
        case 1, 2: return "Heiter"
        case 3: return "Bewölkt"
        case 45, 48: return "Nebel"
        case 51...57: return "Niesel"
        case 61...67, 80...82: return "Regen"
        case 71...77, 85, 86: return "Schnee"
        case 95...99: return "Gewitter"
        default: return "Wolken"
        }
    }
}

/// Kleine Wetterzeile neben dem Datum: „☀︎ 4° · morgen 7° Regen“. Klick zeigt die nächsten Tage.
struct WeatherLine: View {
    @ObservedObject var weather = WeatherModel.shared
    let palette: Palette
    @State private var open = false
    @State private var hover = false

    var body: some View {
        if weather.enabled, let t = weather.temperature, let c = weather.code {
            Button { open.toggle() } label: {
                HStack(spacing: 5) {
                    Image(systemName: WeatherModel.symbol(c, night: weather.mood == .night)).font(.system(size: 12))
                    Text("\(Int(t.rounded()))°").font(Fonts.ui(13, .medium))
                    if weather.days.count > 1 {
                        let m = weather.days[1]
                        Text("· morgen \(Int(m.high.rounded()))° \(WeatherModel.word(m.code))").font(Fonts.ui(13))
                    }
                }
                .foregroundColor(hover || open ? palette.textPrimary : palette.textSecondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hover = $0 }
            .help("Wetter der nächsten Tage")
            .popover(isPresented: $open, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(weather.days) { d in
                        HStack(spacing: 10) {
                            Image(systemName: WeatherModel.symbol(d.code)).font(.system(size: 14)).frame(width: 22)
                            Text(d.label).font(Fonts.ui(13)).frame(width: 90, alignment: .leading)
                            Text(WeatherModel.word(d.code)).font(Fonts.ui(13)).foregroundColor(palette.textSecondary)
                                .frame(width: 70, alignment: .leading)
                            Text("\(Int(d.high.rounded()))°").font(Fonts.ui(13, .medium))
                            Text("\(Int(d.low.rounded()))°").font(Fonts.ui(13)).foregroundColor(palette.textTertiary)
                        }
                    }
                    Text("Wetterdaten: Open-Meteo").font(Fonts.ui(10.5)).foregroundColor(palette.textTertiary).padding(.top, 2)
                }
                .padding(14)
            }
        }
    }
}

/// Rauch hinter den Kacheln (Kai, 20.12.2026: „mehr Nebel oder Rauch wie ein Halo“). Viele weiche, lang
/// gezogene Schwaden, die sich überlagern, langsam ziehen, drehen und verformen. Farbe und Tempo nach
/// Wetter: Sonne warm orange und ruhig, Wolken/Regen kühles Blau, dichter und schneller, Nacht dunkel mit
/// feinen Sternen. 12 Bilder pro Sekunde, über Metal gezeichnet (Startseite sonst ~30 % CPU).
struct SmokeField: View {
    @EnvironmentObject var app: AppModel
    @ObservedObject var weather = WeatherModel.shared

    private struct Look {
        let colors: [String]
        let speed: Double
        let alpha: Double
        let stars: Bool
    }

    private func look(_ mood: WeatherModel.Mood) -> Look {
        switch mood {
        case .sun: return Look(colors: ["#FF8A1F", "#FFB25C", "#FF7A1A", "#58B4FF", "#FFC27A"], speed: 0.7, alpha: 0.26, stars: false)
        case .cloud: return Look(colors: ["#58B4FF", "#8FA9C9", "#3B7BFF", "#FF8A1F", "#A9B8CC"], speed: 1.0, alpha: 0.26, stars: false)
        case .rain: return Look(colors: ["#3B7BFF", "#58B4FF", "#6F8FB8", "#2C5FD0", "#FF8A1F"], speed: 1.7, alpha: 0.30, stars: false)
        case .snow: return Look(colors: ["#CFE3FF", "#9CC4FF", "#58B4FF", "#E8F1FF", "#FFB25C"], speed: 0.8, alpha: 0.26, stars: false)
        case .night: return Look(colors: ["#2C4BA8", "#5B3FA0", "#1E3A8A", "#FF8A1F", "#3B7BFF"], speed: 0.6, alpha: 0.30, stars: true)
        case .neutral: return Look(colors: ["#58B4FF", "#FF8A1F", "#3B7BFF", "#FFB25C", "#58B4FF"], speed: 1.0, alpha: 0.24, stars: false)
        }
    }

    var body: some View {
        let moving = app.playful && animationsEnabled
        let l = look(weather.mood)
        TimelineView(.animation(minimumInterval: 1.0 / 12, paused: !moving)) { time in
            Canvas { ctx, size in
                let t = moving ? time.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 100_000) * l.speed : 0
                let w = Double(size.width), h = Double(size.height)
                guard w > 0, h > 0 else { return }
                let span = max(w, h)
                let strength = moving ? 1.0 : 0.7
                if l.stars {
                    var state: UInt64 = 42
                    func rnd() -> Double {
                        state = state &* 6364136223846793005 &+ 1442695040888963407
                        return Double(state >> 11) / Double(1 << 53)
                    }
                    for i in 0..<60 {
                        let x = rnd() * w, y = rnd() * h, s = 0.6 + rnd() * 1.2
                        let tw = 0.35 + 0.65 * (0.5 + 0.5 * Foundation.sin(t * 0.9 + Double(i) * 1.3))
                        ctx.fill(Path(ellipseIn: CGRect(x: x, y: y, width: s, height: s)), with: .color(.white.opacity(0.55 * tw)))
                    }
                }
                var smoke = ctx
                smoke.addFilter(.blur(radius: 26))
                for i in 0..<11 {
                    let fi = Double(i)
                    let ph = fi * 2.399
                    // Jede Schwade zieht auf ihrer eigenen langsamen Bahn quer über die Seite.
                    let cx = w * (0.5 + 0.46 * Foundation.sin(t * (0.021 + 0.004 * fi) + ph))
                    let cy = h * (0.5 + 0.42 * Foundation.cos(t * (0.017 + 0.003 * fi) + ph * 1.3))
                    let len = span * (0.28 + 0.10 * Foundation.sin(t * 0.05 + ph))
                    let thick = len * (0.22 + 0.10 * Foundation.cos(t * 0.07 + ph))
                    let angle = ph + t * (0.03 + 0.006 * fi) * (i % 2 == 0 ? 1 : -1)
                    let col = Color(hex: l.colors[i % l.colors.count])
                    let a = l.alpha * strength * (0.65 + 0.35 * Foundation.sin(t * 0.09 + ph))
                    var layer = smoke
                    layer.translateBy(x: cx, y: cy)
                    layer.rotate(by: .radians(angle))
                    layer.scaleBy(x: 1, y: thick / len)
                    layer.fill(Path(ellipseIn: CGRect(x: -len, y: -len, width: len * 2, height: len * 2)),
                               with: .radialGradient(Gradient(colors: [col.opacity(a), col.opacity(a * 0.45), .clear]),
                                                     center: .zero, startRadius: 0, endRadius: CGFloat(len)))
                }
            }
        }
        .drawingGroup()
        .allowsHitTesting(false)
        .onAppear { weather.start() }
    }
}
