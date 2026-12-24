import WidgetKit
import SwiftUI

// MARK: - Data model (mirrors https://qms.gold/api/m/board)

struct BoardResponse: Codable {
    let ok: Bool
    let accounts: [Account]
    let serverTs: String?
    let ttl: Double?

    enum CodingKeys: String, CodingKey {
        case ok, accounts, ttl
        case serverTs = "server_ts"
    }
}

struct Account: Codable {
    let id: Int
    let label: String
    let exchange: String?
    let ok: Bool?
    let balance: Double
    let equity: Double
    let accountUpl: Double
    let totalUpl: Double
    let long: SideStats
    let short: SideStats
    let positions: [Position]

    enum CodingKeys: String, CodingKey {
        case id, label, exchange, ok, balance, equity, long, short, positions
        case accountUpl = "account_upl"
        case totalUpl = "total_upl"
    }
}

struct SideStats: Codable {
    let n: Int
    let qty: Double
    let pnl: Double
    let pct: Double
    let notional: Double
}

struct Position: Codable {
    let symbol: String
    let side: String
    let qty: Double
    let entry: Double
    let mark: Double
    let upl: Double
}

struct BoardSnapshot {
    let account: Account?
    let updatedAt: Date
    let isPlaceholder: Bool
}

// MARK: - Loader

enum BoardLoader {
    static let endpoint = URL(string: "https://qms.gold/api/m/board")!
    static let targetLabel = "diandian-okx-real"

    static func load() async -> BoardSnapshot {
        var request = URLRequest(url: endpoint)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 8.0
        do {
            let (data, _) = try await URLSession.shared.data(for: request)
            let board = try JSONDecoder().decode(BoardResponse.self, from: data)
            let account = board.accounts.first { $0.label == targetLabel }
            return BoardSnapshot(account: account, updatedAt: Date(), isPlaceholder: false)
        } catch {
            return BoardSnapshot(account: nil, updatedAt: Date(), isPlaceholder: false)
        }
    }
}

// MARK: - Timeline

struct BoardEntry: TimelineEntry {
    let date: Date
    let snapshot: BoardSnapshot
}

struct BoardProvider: TimelineProvider {
    func placeholder(in context: Context) -> BoardEntry {
        BoardEntry(date: Date(), snapshot: BoardSnapshot(account: nil, updatedAt: Date(), isPlaceholder: true))
    }

    func getSnapshot(in context: Context, completion: @escaping (BoardEntry) -> Void) {
        if context.isPreview {
            completion(placeholder(in: context))
            return
        }
        Task {
            let snapshot = await BoardLoader.load()
            completion(BoardEntry(date: Date(), snapshot: snapshot))
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<BoardEntry>) -> Void) {
        Task {
            let snapshot = await BoardLoader.load()
            let entry = BoardEntry(date: Date(), snapshot: snapshot)
            // iOS enforces a minimum 5-minute interval between timeline reloads.
            completion(Timeline(entries: [entry], policy: .after(Date().addingTimeInterval(5 * 60))))
        }
    }
}

// MARK: - Formatting & palette (matches m.html: green up, red down)

private enum Fmt {
    static func num(_ v: Double, signed: Bool = false) -> String {
        let s = String(format: "%.2f", v)
        if signed && v > 0 { return "+" + s }
        return s
    }
    static func time(_ d: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f.string(from: d)
    }
    static func shortSymbol(_ s: String) -> String {
        return s.replacingOccurrences(of: "-USDT-SWAP", with: "", options: .caseInsensitive)
    }
    // ROE at fixed 100x leverage: upl / (notional / 100) * 100%
    static func roe100x(_ upl: Double, notional: Double) -> Double? {
        guard notional > 0 else { return nil }
        return upl / (notional / 100.0) * 100.0
    }
    static func pctText(_ pct: Double?) -> String {
        guard let p = pct else { return "" }
        return " (\(num(p, signed: true))%)"
    }
    static func positionsNotional(_ positions: [Position]) -> Double {
        return positions.reduce(0.0) { $0 + $1.qty * $1.mark }
    }
    // 100x leverage: margin = qty * entry / 100, 10% of margin / qty = entry * 0.001
    static func breakeven(_ entry: Double, isLong: Bool) -> Double {
        return isLong ? entry * 1.001 : entry * 0.999
    }
}

private enum Palette {
    // Same values as m.html --up / --down
    static let up = Color(red: 0.071, green: 0.722, blue: 0.529)
    static let down = Color(red: 1.0, green: 0.302, blue: 0.369)
    static let flat = Color(red: 0.561, green: 0.627, blue: 0.706)
    static let card = Color(red: 0.090, green: 0.118, blue: 0.157)
    static let text = Color(red: 0.933, green: 0.957, blue: 0.984)
    static let sub = Color(red: 0.561, green: 0.627, blue: 0.706)
    static let line = Color.white.opacity(0.08)
    static let accent = Color(red: 0.357, green: 0.588, blue: 1.0)

    static func pnlColor(_ v: Double) -> Color {
        if v > 0 { return up }
        if v < 0 { return down }
        return flat
    }
}

// MARK: - Views

struct BoardWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: BoardEntry

    var body: some View {
        let account = entry.snapshot.account
        switch family {
        case .systemSmall:
            SmallView(account: account, updatedAt: entry.snapshot.updatedAt)
        case .systemMedium:
            MediumView(account: account, updatedAt: entry.snapshot.updatedAt)
        case .systemLarge:
            LargeView(account: account, updatedAt: entry.snapshot.updatedAt)
        case .accessoryRectangular:
            AccessoryRectangularView(account: account, updatedAt: entry.snapshot.updatedAt)
        case .accessoryCircular:
            AccessoryCircularView(account: account)
        case .accessoryInline:
            AccessoryInlineView(account: account)
        @unknown default:
            LargeView(account: account, updatedAt: entry.snapshot.updatedAt)
        }
    }
}

private struct Header: View {
    let label: String
    let time: String
    var body: some View {
        HStack(spacing: 6) {
            Text("Q")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .background(Palette.accent, in: RoundedRectangle(cornerRadius: 6))
            Text(label)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Palette.text)
                .lineLimit(1)
            Spacer(minLength: 2)
            Text("● \(time)")
                .font(.system(size: 10))
                .foregroundStyle(Palette.up)
        }
    }
}

private struct MetricBox: View {
    let title: String
    let value: String
    let color: Color
    var fontSize: CGFloat = 18
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 10))
                .foregroundStyle(Palette.sub)
            Text(value)
                .font(.system(size: fontSize, weight: .semibold))
                .foregroundStyle(color)
                .minimumScaleFactor(0.65)
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 10))
    }
}

private struct DirectionBox: View {
    let account: Account?
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("持仓方向")
                    .font(.system(size: 10))
                    .foregroundStyle(Palette.sub)
                Spacer()
                if let a = account, !a.positions.isEmpty {
                    let net = a.long.qty - a.short.qty
                    Text(abs(net) < 0.0001 ? "多空持平" : (net > 0 ? "净多 \(Fmt.num(net)) 张" : "净空 \(Fmt.num(-net)) 张"))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(net >= 0 ? Palette.up : Palette.down)
                } else {
                    Text("暂无持仓")
                        .font(.system(size: 10))
                        .foregroundStyle(Palette.sub)
                }
            }
            if let a = account, !a.positions.isEmpty {
                HStack {
                    Text("多 \(Fmt.num(a.long.qty))")
                        .font(.system(size: 10))
                        .foregroundStyle(Palette.up)
                    Spacer()
                    Text("空 \(Fmt.num(a.short.qty))")
                        .font(.system(size: 10))
                        .foregroundStyle(Palette.down)
                }
                let total = a.long.qty + a.short.qty
                let longRatio = total > 0 ? a.long.qty / total : 0.5
                GeometryReader { g in
                    HStack(spacing: 0) {
                        Rectangle().fill(Palette.up).frame(width: g.size.width * longRatio)
                        Rectangle().fill(Palette.down).frame(width: g.size.width * (1 - longRatio))
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 3))
                }
                .frame(height: 5)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 10))
    }
}

private struct PositionRows: View {
    let positions: [Position]
    let maxRows: Int
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("持仓明细 · 100x杠杆")
                .font(.system(size: 10))
                .foregroundStyle(Palette.sub)
                .padding(.bottom, 4)
            if positions.isEmpty {
                Text("当前无持仓")
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.sub)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 12)
                    .background(Palette.card, in: RoundedRectangle(cornerRadius: 9))
            } else {
                VStack(spacing: 0) {
                    HStack(spacing: 4) {
                        Text("方向/数量").frame(maxWidth: .infinity, alignment: .leading)
                        Text("开仓").frame(maxWidth: .infinity, alignment: .trailing)
                        Text("保本").frame(maxWidth: .infinity, alignment: .trailing)
                        Text("浮亏(100x%)").frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .font(.system(size: 9))
                    .foregroundStyle(Palette.sub)
                    .padding(.bottom, 3)
                    ForEach(Array(positions.prefix(maxRows).enumerated()), id: \.offset) { _, p in
                        let isLong = p.side.uppercased() == "L"
                        let notional = p.qty * p.mark
                        let pct = Fmt.pctText(Fmt.roe100x(p.upl, notional: notional))
                        let be = Fmt.breakeven(p.entry, isLong: isLong)
                        HStack(spacing: 4) {
                            Text("\(isLong ? "多" : "空") \(Fmt.num(p.qty))")
                                .foregroundStyle(isLong ? Palette.up : Palette.down)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .lineLimit(1)
                            Text(Fmt.num(p.entry))
                                .frame(maxWidth: .infinity, alignment: .trailing)
                                .lineLimit(1)
                            Text(Fmt.num(be))
                                .foregroundStyle(Palette.sub)
                                .frame(maxWidth: .infinity, alignment: .trailing)
                                .lineLimit(1)
                            Text("\(Fmt.num(p.upl, signed: true))\(pct)")
                                .foregroundStyle(Palette.pnlColor(p.upl))
                                .frame(maxWidth: .infinity, alignment: .trailing)
                                .minimumScaleFactor(0.75)
                                .lineLimit(1)
                        }
                        .font(.system(size: 9.5))
                        .foregroundStyle(Palette.text)
                        .padding(.vertical, 4)
                        .overlay(alignment: .bottom) {
                            Rectangle().fill(Palette.line).frame(height: 0.5)
                        }
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

private struct PriceBar: View {
    let positions: [Position]
    var body: some View {
        HStack {
            Text("持仓币价")
                .font(.system(size: 10))
                .foregroundStyle(Palette.sub)
            Spacer()
            if positions.isEmpty {
                Text("暂无持仓币价")
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.sub)
            } else {
                let symbols = Array(Set(positions.map { $0.symbol })).sorted()
                ForEach(symbols.prefix(2), id: \.self) { sym in
                    let mark = positions.first { $0.symbol == sym }?.mark ?? 0
                    Text("\(Fmt.shortSymbol(sym))/USDT \(Fmt.num(mark))")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Palette.text)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 9))
    }
}

private struct LargeView: View {
    let account: Account?
    let updatedAt: Date
    var body: some View {
        let totalNotional = Fmt.positionsNotional(account?.positions ?? [])
        let totalPct = account.map { Fmt.pctText(Fmt.roe100x($0.totalUpl, notional: totalNotional)) } ?? ""
        VStack(alignment: .leading, spacing: 9) {
            Header(label: "QMS快速看板", time: Fmt.time(updatedAt))
            HStack(spacing: 8) {
                MetricBox(title: "余额", value: account.map { Fmt.num($0.balance) } ?? "--", color: Palette.text)
                MetricBox(title: "浮动盈亏",
                          value: (account.map { Fmt.num($0.totalUpl, signed: true) } ?? "--") + totalPct,
                          color: Palette.pnlColor(account?.totalUpl ?? 0),
                          fontSize: 15)
            }
            DirectionBox(account: account)
            PositionRows(positions: account?.positions ?? [], maxRows: 3)
            PriceBar(positions: account?.positions ?? [])
            HStack {
                Text("绿涨红跌 · 单账户").font(.system(size: 9)).foregroundStyle(Palette.sub)
                Spacer()
                Text("5 分钟轮询").font(.system(size: 9)).foregroundStyle(Palette.sub)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .widgetBackground(Color(red: 0.031, green: 0.047, blue: 0.071))
    }
}

private struct MediumView: View {
    let account: Account?
    let updatedAt: Date
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Header(label: BoardLoader.targetLabel, time: Fmt.time(updatedAt))
            HStack(spacing: 8) {
                MetricBox(title: "余额", value: account.map { Fmt.num($0.balance) } ?? "--", color: Palette.text)
                MetricBox(title: "浮动盈亏", value: account.map { Fmt.num($0.totalUpl, signed: true) } ?? "--",
                          color: Palette.pnlColor(account?.totalUpl ?? 0))
            }
            DirectionBox(account: account)
        }
        .padding(13)
        .widgetBackground(Color(red: 0.031, green: 0.047, blue: 0.071))
    }
}

private struct SmallView: View {
    let account: Account?
    let updatedAt: Date
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Header(label: "diandian", time: Fmt.time(updatedAt))
            if let a = account {
                Text(Fmt.num(a.balance))
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Palette.text)
                Text(Fmt.num(a.totalUpl, signed: true))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Palette.pnlColor(a.totalUpl))
                let net = a.long.qty - a.short.qty
                if a.positions.isEmpty {
                    Text("暂无持仓").font(.system(size: 10)).foregroundStyle(Palette.sub)
                } else {
                    Text(net >= 0 ? "净多 \(Fmt.num(net))" : "净空 \(Fmt.num(-net))")
                        .font(.system(size: 10))
                        .foregroundStyle(net >= 0 ? Palette.up : Palette.down)
                }
            } else {
                Text("--").font(.system(size: 20, weight: .semibold)).foregroundStyle(Palette.sub)
            }
            Spacer(minLength: 0)
        }
        .padding(13)
        .widgetBackground(Color(red: 0.031, green: 0.047, blue: 0.071))
    }
}

// MARK: - Lock Screen accessory views (iOS 16+)

private struct AccessoryRectangularView: View {
    let account: Account?
    let updatedAt: Date
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Text("diandian")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Palette.sub)
                Spacer(minLength: 0)
                Text(Fmt.time(updatedAt))
                    .font(.system(size: 9))
                    .foregroundStyle(Palette.sub)
            }
            if let a = account {
                HStack(spacing: 6) {
                    Text(Fmt.num(a.balance))
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .minimumScaleFactor(0.75)
                        .lineLimit(1)
                    Text(Fmt.num(a.totalUpl, signed: true))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Palette.pnlColor(a.totalUpl))
                        .minimumScaleFactor(0.75)
                        .lineLimit(1)
                }
                let net = a.long.qty - a.short.qty
                Text(a.positions.isEmpty ? "暂无持仓" :
                     (net >= 0 ? "净多 \(Fmt.num(net)) 张" : "净空 \(Fmt.num(-net)) 张"))
                    .font(.system(size: 10))
                    .foregroundStyle(a.positions.isEmpty ? Palette.sub : Palette.pnlColor(net))
                    .lineLimit(1)
            } else {
                Text("--").font(.system(size: 16, weight: .semibold)).foregroundStyle(Palette.sub)
            }
        }
        .widgetBackground(Color.clear)
    }
}

private struct AccessoryCircularView: View {
    let account: Account?
    var body: some View {
        VStack(spacing: 1) {
            Text("QMS")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(Palette.sub)
            if let a = account {
                Text(Fmt.num(a.totalUpl, signed: true))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Palette.pnlColor(a.totalUpl))
                    .minimumScaleFactor(0.55)
                    .lineLimit(1)
                Text("盈亏")
                    .font(.system(size: 8))
                    .foregroundStyle(Palette.sub)
            } else {
                Text("--").font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.sub)
            }
        }
        .widgetBackground(Color.clear)
    }
}

private struct AccessoryInlineView: View {
    let account: Account?
    var body: some View {
        Group {
            if let a = account {
                Text("QMS \(Fmt.num(a.balance))  \(Fmt.num(a.totalUpl, signed: true))")
            } else {
                Text("QMS --")
            }
        }
        .widgetBackground(Color.clear)
    }
}

private extension View {
    @ViewBuilder
    func widgetBackground(_ backgroundView: some View) -> some View {
        if #available(iOSApplicationExtension 17.0, *) {
            containerBackground(for: .widget) { backgroundView }
        } else {
            background(backgroundView)
        }
    }
}

// MARK: - Widget

@main
struct QMSWidget: Widget {
    let kind = "QMSBoardWidget"
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: BoardProvider()) { entry in
            BoardWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("QMS 账户看板")
        .description("QMS快速看板：余额、浮亏、持仓方向、明细(100x杠杆百分比)与持仓币价")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge,
                            .accessoryRectangular, .accessoryCircular, .accessoryInline])
    }
}
