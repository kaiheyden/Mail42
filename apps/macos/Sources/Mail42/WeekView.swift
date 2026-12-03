import SwiftUI

/// Wochen- und Tagesansicht des Kalenders, wie unter Windows: links die Uhrzeiten, oben die Tage,
/// darunter ganztägige Termine und das Raster über 24 Stunden. Wo ein Termin steht und wie breit er
/// bei Überschneidungen ist, rechnet der Kern aus; hier wird nur gezeichnet.
struct WeekView: View {
    let week: CalendarWeek
    let palette: Palette
    /// Klick auf die Tageszahl: diesen Tag allein zeigen.
    let openDay: (Int64) -> Void
    @State private var draggedDay: Int = -1

    static let hour: CGFloat = 46
    static let timeColumn: CGFloat = 54

    var body: some View {
        let p = palette
        VStack(spacing: 0) {
            header(p)
            Rectangle().fill(p.separator).frame(height: 1)
            ScrollViewReader { proxy in
                // Ohne Rollbalken, sonst wären die Spalten des Rasters schmaler als die Tage im Kopf.
                ScrollView(.vertical, showsIndicators: false) {
                    grid(p)
                }
                .onAppear { scroll(proxy) }
                .onChange(of: week.title) { _ in scroll(proxy) }
            }
        }
        .background(p.list)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(p.separator))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Beim Öffnen steht der Bereich oben, in dem die Termine liegen (meist der Arbeitstag).
    private func scroll(_ proxy: ScrollViewProxy) {
        let hour = Int(week.firstMinute / 60)
        DispatchQueue.main.async { proxy.scrollTo("hour-\(hour)", anchor: .top) }
    }

    // ---------- Kopf: KW, Tage, ganztägige Termine ----------

    private func header(_ p: Palette) -> some View {
        let most = week.days.map { $0.allDay.count }.max() ?? 0
        let rows = most > 3 ? 3 : most
        return HStack(alignment: .top, spacing: 0) {
            Text("KW \(week.week)").font(Fonts.ui(10.5)).foregroundColor(p.textTertiary)
                .frame(width: Self.timeColumn, height: 46)
            ForEach(week.days, id: \.dateKey) { day in
                VStack(spacing: 0) {
                    HStack(spacing: 6) {
                        Text(day.weekday).font(Fonts.ui(12, .semibold))
                            .foregroundColor(day.today ? p.accent : day.weekend ? p.textTertiary : p.textSecondary)
                        Button { openDay(day.start) } label: {
                            Text("\(day.day)").font(Fonts.ui(14, day.today ? .semibold : .regular))
                                .foregroundColor(day.today ? p.list : p.textPrimary)
                                .frame(width: 28, height: 28)
                                .background(Circle().fill(day.today ? p.accent : Color.clear))
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .help("Nur diesen Tag zeigen")
                        Spacer(minLength: 0)
                    }
                    .padding(.leading, 10)
                    .frame(height: 46)
                    if rows > 0 {
                        let shown = day.allDay.count > 3 ? 2 : day.allDay.count
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(day.allDay.prefix(shown).enumerated()), id: \.offset) { _, ev in
                                EventChip(event: ev, palette: p)
                            }
                            if day.allDay.count > shown {
                                Text("+\(day.allDay.count - shown) weitere").font(Fonts.ui(11)).foregroundColor(p.textSecondary)
                                    .padding(.leading, 6).frame(height: 21)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 4)
                        .frame(height: CGFloat(rows) * 23 + 4, alignment: .top)
                    }
                }
                .frame(maxWidth: .infinity)
                .overlay(alignment: .leading) { Rectangle().fill(p.separator).frame(width: 1) }
                .accessibilityElement(children: .contain)
                .accessibilityLabel(day.label)
            }
        }
    }

    // ---------- Raster über 24 Stunden ----------

    private func grid(_ p: Palette) -> some View {
        HStack(alignment: .top, spacing: 0) {
            // Uhrzeiten, rechtsbündig, ab 01:00. Jede Zeile trägt eine Marke zum Hinscrollen.
            VStack(spacing: 0) {
                ForEach(0..<24, id: \.self) { h in
                    Text(h == 0 ? "" : String(format: "%02d:00", h))
                        .font(Fonts.ui(10.5)).foregroundColor(p.textTertiary)
                        .frame(width: Self.timeColumn - 8, height: Self.hour, alignment: .topTrailing)
                        .offset(y: -7)
                        .padding(.trailing, 8)
                        .id("hour-\(h)")
                }
            }
            ForEach(Array(week.days.enumerated()), id: \.element.dateKey) { index, day in
                DayColumn(day: day, dayIndex: index, dayStarts: week.days.map { $0.start }, nowMinute: week.nowMinute, palette: p)
                    // Ein gezogener Termin soll über den Nachbartagen liegen, nicht dahinter.
                    .zIndex(draggedDay == index ? 1 : 0)
            }
        }
        .frame(height: Self.hour * 24)
        .onPreferenceChange(DraggedDayKey.self) { draggedDay = $0 }
    }
}

/// Ein Tag im Raster: Stundenlinien, Termine, heute die rote Linie für jetzt.
private struct DayColumn: View {
    let day: WeekDay
    let dayIndex: Int
    let dayStarts: [Int64]
    let nowMinute: UInt32
    let palette: Palette
    @State private var dragging = false

    var body: some View {
        let p = palette
        GeometryReader { geo in
            let lineHeight = WeekView.hour
            ZStack(alignment: .topLeading) {
                // Freie Stelle: neuer Termin, auf die halbe Stunde abgerundet.
                Rectangle().fill(day.weekend ? p.surface.opacity(0.43) : Color.clear)
                    .contentShape(Rectangle())
                    .gesture(SpatialTapGesture().onEnded { tap in
                        let minute = Int(tap.location.y / lineHeight * 60)
                        let rounded = max(0, min(23 * 60 + 30, minute / 30 * 30))
                        let start = day.start + Int64(rounded) * 60
                        Task { await AppModel.shared.editEvent(0, start: start) }
                    })
                ForEach(1..<24, id: \.self) { h in
                    Rectangle().fill(p.separator).frame(height: 1).offset(y: CGFloat(h) * lineHeight)
                        .allowsHitTesting(false)
                }
                ForEach(Array(day.timed.enumerated()), id: \.offset) { _, item in
                    let lanes = CGFloat(max(item.lanes, 1))
                    let width = (geo.size.width - 10) / lanes
                    let top = CGFloat(item.startMinute) / 60 * lineHeight
                    let height = max(CGFloat(item.endMinute - min(item.startMinute, item.endMinute)) / 60 * lineHeight, lineHeight / 4)
                    TimedBlock(event: item.event, height: height - 2, palette: p,
                               startMinute: Int(item.startMinute), endMinute: Int(item.endMinute),
                               dayIndex: dayIndex, dayStarts: dayStarts, column: geo.size.width, dragging: $dragging)
                        .frame(width: max(width - 2, 8), height: height - 2, alignment: .topLeading)
                        .offset(x: 4 + CGFloat(item.lane) * width, y: top + 1)
                }
                if day.today {
                    Rectangle().fill(Color(hex: "#E5484D")).frame(height: 2)
                        .offset(y: CGFloat(nowMinute) / 60 * lineHeight - 1)
                        .allowsHitTesting(false)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .overlay(alignment: .leading) { Rectangle().fill(p.separator).frame(width: 1) }
        // Beim Ziehen darf der Termin die Spalte verlassen.
        .clipShape(Rectangle().inset(by: dragging ? -4000 : 0))
        .preference(key: DraggedDayKey.self, value: dragging ? dayIndex : -1)
    }
}

/// Meldet nach oben, in welcher Spalte gerade ein Termin gezogen wird (-1: in keiner).
private struct DraggedDayKey: PreferenceKey {
    static var defaultValue: Int = -1
    static func reduce(value: inout Int, nextValue: () -> Int) { value = max(value, nextValue()) }
}

/// Ein Termin im Raster: zarte Fläche in der Kalenderfarbe, links ein Balken, Titel, bei genug Platz Zeit und Ort.
private struct TimedBlock: View {
    let event: CalendarEvent
    let height: CGFloat
    let palette: Palette
    let startMinute: Int
    let endMinute: Int
    let dayIndex: Int
    let dayStarts: [Int64]
    let column: CGFloat
    @Binding var dragging: Bool
    @State private var hover = false
    @State private var dayShift = 0
    @State private var minuteShift = 0

    /// Verschieben mit der Maus wie unter Windows: Viertelstunden nach oben und unten, tageweise zur Seite.
    /// Die Dauer bleibt; bei einer Serie wandert nur dieser eine Termin. Ein Klick ohne Ziehen öffnet ihn.
    private var drag: some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .global)
            .onChanged { value in
                dragging = true
                let wide = max(1, Double(column))
                let days = Int((Double(value.translation.width) / wide).rounded())
                dayShift = min(max(days, -dayIndex), dayStarts.count - 1 - dayIndex)
                let length = max(15, endMinute - startMinute)
                let minutes = Int((Double(value.translation.height) / Double(WeekView.hour) * 4).rounded()) * 15
                minuteShift = min(max(minutes, -startMinute), max(-startMinute, 24 * 60 - length - startMinute))
            }
            .onEnded { _ in
                let days = dayShift, minutes = minuteShift
                guard days != 0 || minutes != 0 else { dragging = false; return }
                let target = dayStarts[dayIndex + days] - dayStarts[dayIndex] + Int64(minutes) * 60
                let ev = event
                Task {
                    await AppModel.shared.moveEvent(ev, to: ev.start + target)
                    dayShift = 0
                    minuteShift = 0
                    dragging = false
                }
            }
    }

    var body: some View {
        let p = palette
        let color = Color(hex: event.color)
        Button { Task { await AppModel.shared.openEvent(event) } } label: {
            HStack(spacing: 0) {
                Rectangle().fill(color).frame(width: 3)
                VStack(alignment: .leading, spacing: 1) {
                    Text(event.title).font(Fonts.ui(11.5, .semibold)).foregroundColor(p.textPrimary).lineLimit(1)
                    if height >= 36 {
                        Text(event.timeLabel).font(Fonts.ui(10.5)).foregroundColor(p.textSecondary).lineLimit(1)
                    }
                    if height >= 52 && !event.location.isEmpty {
                        Text(event.location).font(Fonts.ui(10.5)).foregroundColor(p.textSecondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(EdgeInsets(top: height < 20 ? 0 : 3, leading: 6, bottom: 0, trailing: 4))
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(hex: event.color, alpha: hover ? 64.0 / 255 : 40.0 / 255))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .contentShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .opacity(dragging && (dayShift != 0 || minuteShift != 0) ? 0.8 : event.myStatus == "tentative" ? 0.65 : 1)
        .offset(x: CGFloat(dayShift) * column, y: CGFloat(minuteShift) / 60 * WeekView.hour)
        .zIndex(dayShift != 0 || minuteShift != 0 ? 10 : 0)
        .highPriorityGesture(drag)
        .onHover { hover = $0 }
        .help(event.location.isEmpty ? "\(event.title)\n\(event.timeLabel)" : "\(event.title)\n\(event.timeLabel) · \(event.location)")
        .accessibilityLabel("\(event.title), \(event.timeLabel)")
    }
}
