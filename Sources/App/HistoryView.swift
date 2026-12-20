import AppKit
import Charts
import SwiftUI

/// Hosts the history chart. Created when History is expanded and released when it collapses or the panel closes,
/// so SwiftUI and the samples are in memory only while the chart is on screen.
@MainActor
final class HistoryHost: NSHostingView<HistoryView> {
    init(account: String, charted: [ChartedMeter]) {
        super.init(rootView: HistoryView(account: account, charted: charted))
        sizingOptions = [.intrinsicContentSize]
        translatesAutoresizingMaskIntoConstraints = false
    }

    @MainActor required init(rootView: HistoryView) { super.init(rootView: rootView) }
    @MainActor required dynamic init?(coder: NSCoder) { fatalError() }
}

/// The time frames the history can show.
enum HistoryRange: String, CaseIterable, Identifiable {
    case day, week, month, year, all
    var id: Self { self }

    var title: String {
        switch self {
        case .day: "24h"
        case .week: "1w"
        case .month: "1m"
        case .year: "1y"
        case .all: "All"
        }
    }

    var spoken: String {
        switch self {
        case .day: "Last 24 hours"
        case .week: "Last week"
        case .month: "Last month"
        case .year: "Last year"
        case .all: "All history"
        }
    }

    var seconds: TimeInterval? {
        switch self {
        case .day: 86400
        case .week: 7 * 86400
        case .month: 30 * 86400
        case .year: 365 * 86400
        case .all: nil
        }
    }
}

/// How an account's charted meters (Claude's 5-hour, weekly and Fable limits) evolved, from the samples Tidemark
/// recorded.
///
/// Each meter has a lane of its own, on one time axis: limits that reset every few hours and limits that build up
/// over a week never draw over each other. A lane is a track from 0 to 100% like a meter's bar, filled up to the
/// line, and each meter keeps one hue (in its lane, its key and the peaks), so they are told apart by place, name
/// and colour. Orange and red stay the grades', as on the bars: a line turns orange above the warning level and red
/// above the critical one, wherever it runs high. The lines are the highest values of slices about two points wide
/// (a day beyond a week), so peaks survive at every time frame, drawn as smooth curves that never overshoot. Longer
/// silences (Tidemark not running) are gaps.
struct HistoryView: View {
    let account: String
    /// The meters in the file's slots, in order.
    let charted: [ChartedMeter]
    // SwiftUI's state, declared without the @State macro, whose plugin the Command Line Tools don't include.
    private let loaded = State<[History.Sample]?>(initialValue: nil)
    private let selected = State(initialValue: HistoryRange(rawValue: Preferences.historyRange) ?? .day)
    private let built = State<Plot?>(initialValue: nil)
    private let hovered = State<Int?>(initialValue: nil)

    private var samples: [History.Sample]? {
        get { loaded.wrappedValue }
        nonmutating set { loaded.wrappedValue = newValue }
    }
    private var range: HistoryRange { selected.wrappedValue }
    private var plot: Plot? {
        get { built.wrappedValue }
        nonmutating set { built.wrappedValue = newValue }
    }
    /// The bucket under the pointer.
    private var hover: Int? {
        get { hovered.wrappedValue }
        nonmutating set { if hovered.wrappedValue != newValue { hovered.wrappedValue = newValue } }
    }

    /// The chart's width: the panel's, less its insets. Fixed, so layout never probes wider.
    static let width = PanelContent.width - 2 * PanelContent.inset
    /// Slices of the time axis: one about every two points.
    private static let buckets = Int(width / 2)

    /// How many slices `span` is cut into: one about every two points up to a week; beyond, a day each (or a few,
    /// past a couple of years), so a limit that resets every few hours shows its daily peak rather than slices
    /// beating against its resets.
    static func slices(_ span: TimeInterval) -> Int {
        span <= 8 * 86400 ? buckets : max(Int(min((span / 86400).rounded(.up), Double(2 * buckets))), 2)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Time frame", selection: selected.projectedValue) {
                ForEach(HistoryRange.allCases) { Text($0.title).accessibilityLabel($0.spoken).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)
            .onChange(of: range) { _, value in
                Preferences.historyRange = value.rawValue
                hover = nil
                rebuild()
            }

            if let plot {
                if plot.buckets.count < 2 || plot.lanes.isEmpty {
                    empty
                } else {
                    chart(plot)
                    peaks(plot)
                }
            } else {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, minHeight: 140)
            }
        }
        .frame(width: Self.width)
        .foregroundStyle(Color(nsColor: .labelColor))                   // the panel's, in either appearance
        .task {
            samples = await HistoryRecorder.load(account)
            rebuild()
        }
    }

    private var empty: some View {
        VStack(spacing: 4) {
            Image(systemName: "chart.line.uptrend.xyaxis").font(.title3).foregroundStyle(Color(nsColor: .tertiaryLabelColor))
            Text("History builds up as Tidemark runs").font(.callout).foregroundStyle(Color(nsColor: .secondaryLabelColor))
        }
        .frame(maxWidth: .infinity, minHeight: 140)
        .accessibilityElement(children: .combine)
    }

    // MARK: Data

    /// What the chart draws for one time frame, worked out once when the samples load or the time frame changes,
    /// never while the pointer moves.
    struct Plot {
        let range: HistoryRange
        let from: Date
        let to: Date
        /// The time each bucket covers.
        let slice: TimeInterval
        let buckets: [History.Bucket]
        let lanes: [Lane]
        let grid: [Date]
        let labels: [Axis.Label]
        /// The highest value of each slot, from the samples themselves.
        let peaks: [Int: UInt8]
        /// Changes with every rebuild, so the lanes redraw only then.
        let generation: Int
    }

    /// One meter's lane: its points, a new series after each gap or missing value.
    struct Lane: Identifiable {
        let slot: Int
        let points: [Point]
        var id: Int { slot }
    }

    struct Point: Identifiable {
        let id: Int
        let time: Date
        let value: Int
        let series: Int
    }

    private func rebuild() {
        guard let samples else { return }
        let to = Date()
        let from: Date
        if let seconds = range.seconds {
            from = to.addingTimeInterval(-seconds)
        } else {
            // Never after now (samples recorded before the clock was set back), or the domain `from...to` traps.
            from = min(samples.first?.time ?? to.addingTimeInterval(-86400), to.addingTimeInterval(-60))
        }
        let count = Self.slices(to.timeIntervalSince(from))
        let buckets = History.envelope(samples, from: from, to: to, count: count)
        let lanes = slots.compactMap { slot -> Lane? in
            var points: [Point] = []
            var series = 0
            var last: History.Bucket?
            for bucket in buckets {
                guard let value = bucket[slot] else { series += 1; last = nil; continue }
                if let last, last.segment != bucket.segment { series += 1 }
                points.append(Point(id: points.count, time: bucket.time, value: Int(value), series: series))
                last = bucket
            }
            return points.isEmpty ? nil : Lane(slot: slot, points: points)
        }
        let axis = Axis(from: from, to: to, width: Self.width)
        let shown = History.range(samples, from: from).filter { $0.time >= from && $0.time <= to }
        plot = Plot(range: range, from: from, to: to, slice: to.timeIntervalSince(from) / Double(count),
                    buckets: buckets, lanes: lanes, grid: axis.grid,
                    labels: axis.labels, peaks: History.peaks(shown), generation: (plot?.generation ?? 0) + 1)
    }

    private var slots: [Int] { Array(0..<min(charted.count, History.slots)) }

    private func label(_ slot: Int) -> String { charted.indices.contains(slot) ? charted[slot].label : "" }
    private func title(_ slot: Int) -> String { charted.indices.contains(slot) ? charted[slot].title : "" }

    /// Each meter's hue, in its lane, its key and the peaks. None is orange, red or green, which are the grades'.
    static func tint(_ slot: Int) -> NSColor {
        switch slot {
        case 0: .systemBlue
        case 1: .systemPurple
        default: .systemTeal
        }
    }

    /// The track height of each lane: the more meters, the shorter, so the chart keeps about one height.
    private static func trackHeight(_ lanes: Int) -> CGFloat {
        switch lanes {
        case 1: 92
        case 2: 48
        default: 34
        }
    }

    /// The bucket nearest `x`, or nil in a gap.
    private func bucket(atX x: CGFloat, in plot: Plot) -> Int? {
        let span = plot.to.timeIntervalSince(plot.from)
        let time = plot.from.addingTimeInterval(span * Double(min(max(x / Self.width, 0), 1)))
        let buckets = plot.buckets
        var low = 0, high = buckets.count - 1
        while low < high {
            let middle = (low + high) / 2
            if buckets[middle].time < time { low = middle + 1 } else { high = middle }
        }
        var nearest = low
        if low > 0, abs(buckets[low - 1].time.timeIntervalSince(time)) <= abs(buckets[low].time.timeIntervalSince(time)) {
            nearest = low - 1
        }
        // Farther than a few slices from any point: the pointer is in a gap.
        return abs(buckets[nearest].time.timeIntervalSince(time)) <= max(1.5 * plot.slice, 900) ? nearest : nil
    }

    // MARK: Chart

    private func chart(_ plot: Plot) -> some View {
        let height = Self.trackHeight(plot.lanes.count)
        let hovered = hover.flatMap { plot.buckets.indices.contains($0) ? plot.buckets[$0] : nil }
        return VStack(alignment: .leading, spacing: 4) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(plot.lanes) { lane in
                    VStack(alignment: .leading, spacing: 3) {
                        header(lane, at: hovered, plot: plot)
                        LaneChart(lane: lane, from: plot.from, to: plot.to, grid: plot.grid,
                                  tint: Color(nsColor: Self.tint(lane.slot)), generation: plot.generation)
                            .equatable()
                            .frame(height: height)
                            .overlay { marker(lane, at: hovered, plot: plot, height: height) }
                    }
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let location): hover = bucket(atX: location.x, in: plot)
                case .ended: hover = nil
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Usage history, \(plot.range.spoken)")
            .accessibilityChartDescriptor(HistoryDescriptor(range: plot.range, from: plot.from, to: plot.to,
                                                            lanes: plot.lanes, titles: slots.map(title)))

            axis(plot, at: hovered)
        }
    }

    /// A lane's key and its value: the latest, or the one under the pointer.
    private func header(_ lane: Lane, at hovered: History.Bucket?, plot: Plot) -> some View {
        let value: Int? = hovered.map { $0[lane.slot].map(Int.init) } ?? latest(lane, plot: plot)
        return HStack(spacing: 5) {
            Circle().fill(Color(nsColor: Self.tint(lane.slot))).frame(width: 6, height: 6)
            Text(label(lane.slot)).foregroundStyle(Color(nsColor: .secondaryLabelColor))
            Spacer(minLength: 6)
            if let value {
                Text("\(value)%").monospacedDigit().fontWeight(.semibold)
                    .foregroundStyle(Color(nsColor: Severity(percent: Double(value)).textColor))
            } else {
                Text("–").foregroundStyle(Color(nsColor: .tertiaryLabelColor))
            }
        }
        .font(.caption2)
        .lineLimit(1)
        .frame(height: 12)
    }

    /// The lane's value now: its last point, when that is the carried one at the end.
    private func latest(_ lane: Lane, plot: Plot) -> Int? {
        guard let last = lane.points.last, last.time == plot.to else { return nil }
        return last.value
    }

    /// The pointer's place in a lane: a hairline across the track and a dot on the line.
    @ViewBuilder
    private func marker(_ lane: Lane, at hovered: History.Bucket?, plot: Plot, height: CGFloat) -> some View {
        if let hovered {
            let span = max(plot.to.timeIntervalSince(plot.from), 1)
            let x = Self.width * hovered.time.timeIntervalSince(plot.from) / span
            ZStack(alignment: .topLeading) {
                Rectangle().fill(Color(nsColor: .secondaryLabelColor).opacity(0.5))
                    .frame(width: 1, height: height)
                    .offset(x: x - 0.5)
                if let value = hovered[lane.slot] {
                    let severity = Severity(percent: Double(value))
                    let y = LaneChart.inset + (height - 2 * LaneChart.inset) * (1 - Double(value) / 100)
                    Circle()
                        .fill(Color(nsColor: severity == .normal ? Self.tint(lane.slot) : severity.color))
                        .frame(width: 7, height: 7)
                        .overlay(Circle().stroke(Color(nsColor: .windowBackgroundColor), lineWidth: 1.5))
                        .offset(x: x - 3.5, y: y - 3.5)
                }
            }
            .frame(width: Self.width, height: height, alignment: .topLeading)
            .allowsHitTesting(false)
        }
    }

    /// The time axis under the lanes; while the pointer is over them, the time under it instead.
    private func axis(_ plot: Plot, at hovered: History.Bucket?) -> some View {
        ZStack(alignment: .topLeading) {
            if let hovered {
                // As precise as a bucket: a time within a day or a week, a day beyond.
                let text = hovered.time == plot.to ? "Now" : hovered.time.formatted(
                    plot.range == .day ? .dateTime.hour().minute()
                        : plot.slice < 86400 ? .dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute()
                        : plot.to.timeIntervalSince(plot.from) > 120 * 86400 ? .dateTime.day().month(.abbreviated).year()
                        : .dateTime.weekday(.abbreviated).day().month(.abbreviated))
                let span = max(plot.to.timeIntervalSince(plot.from), 1)
                let x = Self.width * hovered.time.timeIntervalSince(plot.from) / span
                let half = Axis.width(text, size: Axis.fontSize, weight: .semibold) / 2
                Text(text).font(.system(size: Axis.fontSize, weight: .semibold)).fixedSize()
                    .position(x: min(max(x, half), Self.width - half), y: 6)
            } else {
                ForEach(plot.labels) { label in
                    Text(label.text).font(.system(size: label.size)).fixedSize()
                        .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                        .position(x: label.x, y: 6)
                }
            }
        }
        .frame(width: Self.width, height: 12)
        .accessibilityHidden(true)
    }

    private func peaks(_ plot: Plot) -> some View {
        HStack(spacing: 6) {
            Text("Peak").font(.caption2).foregroundStyle(Color(nsColor: .secondaryLabelColor)).fixedSize()
            ForEach(plot.lanes.map(\.slot).filter { plot.peaks[$0] != nil }, id: \.self) { slot in
                let peak = plot.peaks[slot] ?? 0
                let severity = Severity(percent: Double(peak))
                HStack(spacing: 4) {
                    Circle().fill(Color(nsColor: Self.tint(slot))).frame(width: 5, height: 5)
                    Text(label(slot)).foregroundStyle(Color(nsColor: .secondaryLabelColor))
                    Text("\(peak)%").monospacedDigit().fontWeight(.semibold)
                        .foregroundStyle(Color(nsColor: severity.textColor))
                }
                .lineLimit(1)
                .fixedSize()
                .font(.caption2)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Color(nsColor: .quaternarySystemFill), in: .capsule)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(title(slot)) peak \(peak)%" + (severity.spoken.map { ", \($0)" } ?? ""))
            }
        }
    }
}

/// One meter's lane: a track from 0 to 100%, filled up to a smooth line. Equatable by the plot's generation, so
/// moving the pointer redraws the marker over it, never the chart.
private struct LaneChart: View, Equatable {
    let lane: HistoryView.Lane
    let from: Date
    let to: Date
    let grid: [Date]
    let tint: Color
    let generation: Int

    /// Room above 100% and below 0, so a line at either edge is drawn whole.
    static let inset: CGFloat = 1.5

    nonisolated static func == (a: Self, b: Self) -> Bool { a.generation == b.generation && a.lane.slot == b.lane.slot }

    var body: some View {
        // Both styles span the plot, not the marks, so the grades start at the same height in every lane.
        let warning = Severity.warningAbove / 100, critical = Severity.criticalAbove / 100
        let orange = Color(nsColor: .systemOrange), red = Color(nsColor: .systemRed)
        let line = LinearGradient(stops: [.init(color: tint, location: 0), .init(color: tint, location: warning),
                                          .init(color: orange, location: warning), .init(color: orange, location: critical),
                                          .init(color: red, location: critical), .init(color: red, location: 1)],
                                  startPoint: .bottom, endPoint: .top)
        let fill = LinearGradient(stops: [.init(color: tint.opacity(0.1), location: 0),
                                          .init(color: tint.opacity(0.32), location: warning),
                                          .init(color: orange.opacity(0.32), location: warning),
                                          .init(color: orange.opacity(0.36), location: critical),
                                          .init(color: red.opacity(0.36), location: critical),
                                          .init(color: red.opacity(0.4), location: 1)],
                                  startPoint: .bottom, endPoint: .top)
        Chart {
            ForEach(grid, id: \.self) { date in
                RuleMark(x: .value("Time", date))
                    .foregroundStyle(Color(nsColor: .quaternaryLabelColor))
                    .lineStyle(StrokeStyle(lineWidth: 0.5))
            }
            ForEach(lane.points) { point in
                AreaMark(x: .value("Time", point.time), y: .value("Used", point.value),
                         series: .value("Series", point.series), stacking: .unstacked)
                    .interpolationMethod(.monotone)
                    .foregroundStyle(fill)
                    .alignsMarkStylesWithPlotArea()
                LineMark(x: .value("Time", point.time), y: .value("Used", point.value),
                         series: .value("Series", point.series))
                    .interpolationMethod(.monotone)
                    .foregroundStyle(line)
                    .alignsMarkStylesWithPlotArea()
                    .lineStyle(StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            }
        }
        .chartXScale(domain: from...to)
        .chartYScale(domain: 0...100, range: .plotDimension(startPadding: Self.inset, endPadding: Self.inset))
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartLegend(.hidden)
        .chartPlotStyle { plot in
            plot.background(Color(nsColor: .quaternarySystemFill), in: .rect(cornerRadius: 4))
        }
        .accessibilityHidden(true)
    }
}

/// The time axis shared by the lanes: where its grid lines go and what it says, worked out for the span shown.
@MainActor
struct Axis {
    struct Label: Identifiable {
        let x: CGFloat
        let text: String
        let size: CGFloat
        var id: CGFloat { x }
    }

    static let fontSize: CGFloat = 10

    /// Grid lines inside the lanes.
    private(set) var grid: [Date] = []
    /// Labels, left to right, none overlapping another or the edges.
    private(set) var labels: [Label] = []

    init(from: Date, to: Date, width: CGFloat, calendar: Calendar = .autoupdatingCurrent) {
        let span = max(to.timeIntervalSince(from), 1)
        func x(_ date: Date) -> CGFloat { width * date.timeIntervalSince(from) / span }
        /// Each `component` boundary after `from` and before `to`, stepping by `step`, from `start`.
        func boundaries(_ component: Calendar.Component, step: Int, start: Date) -> [Date] {
            var dates: [Date] = []
            var date = start
            while date < to {
                if date > from { dates.append(date) }
                guard let next = calendar.date(byAdding: component, value: step, to: date), next > date else { break }
                date = next
            }
            return dates
        }
        var candidates: [(x: CGFloat, text: String, size: CGFloat)] = []
        let days = span / 86400
        if days <= 2 {
            // Every 6 hours; midnight named by its day.
            let hours = boundaries(.hour, step: 1, start: calendar.dateInterval(of: .hour, for: from)?.start ?? from)
                .filter { calendar.component(.hour, from: $0) % 6 == 0 }
            grid = hours
            candidates = hours.map { date in
                let text = calendar.component(.hour, from: date) == 0
                    ? date.formatted(.dateTime.weekday(.abbreviated)) : date.formatted(.dateTime.hour())
                return (x(date), text, Self.fontSize)
            }
        } else if days <= 14 {
            // A line at each midnight, each day's name centred on the part of it shown, when that is half a day.
            let midnights = boundaries(.day, step: 1, start: calendar.startOfDay(for: from))
            grid = midnights
            let weekdays = WeekdayLabels(days: Int(days.rounded(.up)), calendar: calendar, plotWidth: width)
            let edges = [from] + midnights + [to]
            for (start, end) in zip(edges, edges.dropFirst()) where end.timeIntervalSince(start) >= 12 * 3600 {
                candidates.append(((x(start) + x(end)) / 2, weekdays.symbol(start), weekdays.size))
            }
        } else if days <= 120 {
            // Weeks, labelled with their first day.
            let start = calendar.dateInterval(of: .weekOfYear, for: from)?.start ?? from
            grid = boundaries(.weekOfYear, step: 1, start: start)
            candidates = grid.map { (x($0), $0.formatted(.dateTime.day().month(.abbreviated)), Self.fontSize) }
        } else if days <= 800 {
            // Months; January by its year, as a two-digit year would read as a day ("Nov 25").
            let start = calendar.dateInterval(of: .month, for: from)?.start ?? from
            grid = boundaries(.month, step: 1, start: start)
            candidates = grid.map { date in
                let text = calendar.component(.month, from: date) == 1
                    ? date.formatted(.dateTime.year()) : date.formatted(.dateTime.month(.abbreviated))
                return (x(date), text, Self.fontSize)
            }
        } else {
            let start = calendar.dateInterval(of: .year, for: from)?.start ?? from
            grid = boundaries(.year, step: 1, start: start)
            candidates = grid.map { (x($0), $0.formatted(.dateTime.year()), Self.fontSize) }
        }
        // Greedy, left to right: a label is kept when it fits inside the edges and clears the last one kept.
        var end: CGFloat = -.infinity
        for candidate in candidates {
            let half = Self.width(candidate.text, size: candidate.size) / 2
            guard candidate.x - half >= 0, candidate.x + half <= width, candidate.x - half >= end + 6 else { continue }
            labels.append(Label(x: candidate.x, text: candidate.text, size: candidate.size))
            end = candidate.x + half
        }
    }

    static func width(_ text: String, size: CGFloat, weight: NSFont.Weight = .regular) -> CGFloat {
        (text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: weight)]).width
    }
}

/// VoiceOver's description of the chart: time against percentage, one series per meter.
private struct HistoryDescriptor: AXChartDescriptorRepresentable {
    let range: HistoryRange
    let from: Date
    let to: Date
    let lanes: [HistoryView.Lane]
    /// Each slot's spoken title.
    let titles: [String]

    func makeChartDescriptor() -> AXChartDescriptor {
        let x = AXNumericDataAxisDescriptor(title: "Time", range: from.timeIntervalSince1970...max(to.timeIntervalSince1970, from.timeIntervalSince1970 + 1),
                                            gridlinePositions: []) { Date(timeIntervalSince1970: $0).formatted(date: .abbreviated, time: .shortened) }
        let y = AXNumericDataAxisDescriptor(title: "Used", range: 0...100, gridlinePositions: [0, 50, 100]) { "\(Int($0))%" }
        let series = lanes.map { lane in
            AXDataSeriesDescriptor(name: titles.indices.contains(lane.slot) ? titles[lane.slot] : "", isContinuous: true,
                                   dataPoints: lane.points.map { AXDataPoint(x: $0.time.timeIntervalSince1970, y: Double($0.value)) })
        }
        return AXChartDescriptor(title: "Usage history, \(range.spoken)", summary: nil, xAxis: x, yAxis: y,
                                 additionalAxes: [], series: series)
    }
}

/// A week's x-axis: one label per day, the weekday as the locale abbreviates it ("Mon"), set smaller, or narrow
/// ("M"), when the locale's names don't fit a day's width in the panel. Never rotated.
@MainActor
struct WeekdayLabels {
    private let symbols: [String]
    let size: CGFloat
    private let calendar: Calendar

    /// `days` labels across `plotWidth` (by default a chart's with its trailing y-axis labels); `calendar` says
    /// which day a date is in (UTC for costs).
    init(days: Int, calendar: Calendar, plotWidth: CGFloat = PanelContent.width - 2 * PanelContent.inset - 34,
         locale: Locale = .autoupdatingCurrent) {
        var names = Calendar(identifier: .gregorian)
        names.locale = locale
        // Each label keeps a little air around it.
        let slot = plotWidth / CGFloat(max(days, 1)) - 4
        func fits(_ symbols: [String], _ size: CGFloat) -> Bool {
            let font = NSFont.systemFont(ofSize: size)
            return symbols.allSatisfy { ($0 as NSString).size(withAttributes: [.font: font]).width <= slot }
        }
        let short = names.shortWeekdaySymbols
        let options = [(short, CGFloat(10)), (short, 9), (names.veryShortWeekdaySymbols, 10)]
        (symbols, size) = options.first { fits($0.0, $0.1) } ?? options[2]
        self.calendar = calendar
    }

    func symbol(_ date: Date) -> String {
        let index = calendar.component(.weekday, from: date) - 1
        return symbols.indices.contains(index) ? symbols[index] : ""
    }

    func label(_ date: Date) -> Text { Text(symbol(date)).font(.system(size: size)) }
}
