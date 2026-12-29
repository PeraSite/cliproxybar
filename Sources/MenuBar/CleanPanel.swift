import SwiftUI
import CLIProxyBarCore

/// 패널 전체가 공유하는 테마. 색은 남은 양만 나타내며 관리 페이지의 신호등 기준을 따른다.
enum PanelTheme {
    static let width: CGFloat = 344
    static let inset: CGFloat = 14

    enum Level { case unknown, low, middle, high }

    static func level(remaining: Double) -> Level {
        if remaining < 0 { return .unknown }
        if remaining <= 20 { return .low }
        return remaining < 70 ? .middle : .high
    }

    static func meter(remaining: Double) -> Color {
        switch level(remaining: remaining) {
        case .unknown: .secondary
        case .low: adaptive(light: 0xE5484D, dark: 0xE5484D)
        case .middle: adaptive(light: 0xE0A11B, dark: 0xE0A11B)
        case .high: adaptive(light: 0x1FA971, dark: 0x1FA971)
        }
    }

    /// 글자는 막대보다 가늘어서 배경별로 대비가 더 큰 색을 쓴다.
    static func value(remaining: Double) -> Color {
        switch level(remaining: remaining) {
        case .unknown: .secondary
        case .low: adaptive(light: 0xC62A2F, dark: 0xFF6B6E)
        case .middle: adaptive(light: 0x8A5D00, dark: 0xF0B93A)
        case .high: adaptive(light: 0x14794F, dark: 0x3ECF8E)
        }
    }

    private static func adaptive(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        })
    }
}

/// "그룹 · 창" 형태의 지표 이름을 나눠 그룹별로 묶는다.
struct PanelMetricGroup: Identifiable {
    let title: String?
    let metrics: [QuotaMetric]
    var id: String { title ?? "" }

    @MainActor static func groups(from models: [QuotaMetric]) -> [PanelMetricGroup] {
        var order: [String] = []
        var buckets: [String: [QuotaMetric]] = [:]
        for metric in models where !metric.isStandaloneMetric {
            let title = split(metric.displayName).group ?? ""
            if buckets[title] == nil { order.append(title) }
            buckets[title, default: []].append(metric)
        }
        // 그룹이 하나뿐이면 제목은 계정 이름과 겹치는 정보라 숨긴다.
        return order.map { title in
            PanelMetricGroup(title: order.count > 1 && !title.isEmpty ? title : nil,
                             metrics: sorted(buckets[title] ?? []))
        }
    }

    static func split(_ name: String) -> (group: String?, window: String) {
        guard let range = name.range(of: " · ", options: .backwards) else { return (nil, name) }
        return (String(name[..<range.lowerBound]), String(name[range.upperBound...]))
    }

    /// 가장 적게 남은 한도를 먼저 보여준다. 값이 같으면 계정 전체 한도가 모델별 한도보다 앞선다.
    @MainActor static func sorted(_ metrics: [QuotaMetric]) -> [QuotaMetric] {
        func key(_ metric: QuotaMetric) -> (Double, Int) {
            (metric.percentage < 0 ? .infinity : metric.percentage, isGeneral(metric) ? 0 : 1)
        }
        return metrics.enumerated().sorted {
            let (a, b) = (key($0.element), key($1.element))
            return a == b ? $0.offset < $1.offset : a < b
        }.map(\.element)
    }

    /// 모델별 한도는 다 써도 다른 모델을 쓸 수 있으므로 계정을 막지 않는다.
    @MainActor static func isGeneral(_ metric: QuotaMetric) -> Bool {
        ["5시간", "1일", "주간", "월간", "세션"].contains(label(metric))
    }

    @MainActor var isLocked: Bool { metrics.contains(where: Self.blocks) }

    @MainActor private static func blocks(_ metric: QuotaMetric) -> Bool {
        metric.percentage >= 0 && metric.percentage < 0.5 && isGeneral(metric)
    }

    /// 막고 있는 한도가 모두 초기화되어야 다시 쓸 수 있다.
    @MainActor func unlockText(now: Date, calendar: Calendar = .current) -> String? {
        guard isLocked else { return nil }
        let dates = metrics.filter(Self.blocks).map { ProxyAccount.observationDate($0.resetTime) }
        guard let date = dates.max(), !dates.contains(.distantPast), date > now else { return "소진" }
        if date.timeIntervalSince(now) < 86_400 {
            return (CompactQuotaAccountView.resetText(from: date, now: now) ?? "") + " 뒤 풀림"
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ko_KR")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        // 요일만으로 헷갈리지 않는 엿새까지만 요일로 쓴다.
        formatter.dateFormat = date.timeIntervalSince(now) < 6 * 86_400 ? "E HH:mm" : "M월 d일"
        return formatter.string(from: date) + "에 풀림"
    }

    @MainActor static func label(_ metric: QuotaMetric) -> String {
        let window = split(metric.displayName).window
        // 모델별 주간 한도(Fable, Opus 등)는 이름 자체가 구분이므로 그대로 둔다.
        switch window.lowercased() {
        case "session", "5h", "5 hours", "weekly", "monthly", "daily": break
        default: return window
        }
        if let duration = metric.windowDuration {
            switch duration {
            case 17_000...19_000: return "5시간"
            case 80_000...90_000: return "1일"
            case 518_400...691_200: return "주간"
            default: break
            }
        }
        switch window.lowercased() {
        case "weekly": return "주간"
        case "monthly": return "월간"
        case "daily": return "1일"
        case "session": return "세션"
        default: return "5시간"
        }
    }
}

struct PanelMeter: View {
    let percentage: Double
    let color: Color

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.10))
                if percentage > 0 {
                    Capsule().fill(color)
                        .frame(width: max(8, geometry.size.width * min(100, percentage) / 100))
                }
            }
        }
        .frame(height: 8)
        .accessibilityHidden(true)
    }
}

struct PanelProviderHeader: View {
    let provider: QuotaProvider
    let title: String

    var body: some View {
        HStack(spacing: 7) {
            ProviderIconMono(provider: provider, size: 13)
            Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
            Spacer()
        }
        .padding(.horizontal, PanelTheme.inset)
        .padding(.top, 7).padding(.bottom, 1)
    }
}

struct CompactQuotaAccountView: View {
    let provider: QuotaProvider
    let providerName: String
    let account: StatusBarMenuAccountSnapshot
    let showAccountName: Bool
    let displayMode: QuotaDisplayMode
    var showsResetCountdown: Bool = false
    @State private var isHovered = false

    var body: some View {
        // 남은 시간은 패널을 열어 둔 동안에도 갱신한다.
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let groups = PanelMetricGroup.groups(from: account.quota.models)
            VStack(alignment: .leading, spacing: 6) {
                // 그룹이 나뉜 계정은 그룹마다 따로 막히므로 표시도 그룹 옆에 둔다.
                header(lock: groups.count == 1 ? groups[0].unlockText(now: context.date) : nil)
                if !account.quota.isForbidden { readings(groups, now: context.date) }
            }
            .padding(.horizontal, 8).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(isHovered ? 0.06 : 0)))
            .contentShape(Rectangle())
            .padding(.horizontal, PanelTheme.inset - 8)
        }
        .onHover { isHovered = $0 }
    }

    private func header(lock: String?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            accountName.lineLimit(1).truncationMode(.tail).help(account.email)
            if let plan = account.quota.planDisplayName {
                Text(plan.replacingOccurrences(of: "_", with: " ")).font(.system(size: 11))
                    .foregroundStyle(.secondary).lineLimit(1).layoutPriority(-1)
            }
            Spacer(minLength: 4)
            if account.quota.isForbidden {
                Text("꺼짐").font(.system(size: 11)).foregroundStyle(.secondary)
            } else {
                if let symbol = account.quotaReadState.symbol {
                    Image(systemName: symbol).font(.system(size: 10))
                        .foregroundStyle(account.quotaReadState.isFailure ? Color(nsColor: .systemOrange) : .secondary)
                        .help(account.refreshIssue ?? "저장된 값")
                }
                if let lock { lockLabel(lock) }
            }
        }
    }

    /// 계정을 구분하는 건 @ 앞부분이라 그쪽만 강조한다.
    private var accountName: Text {
        let parts = account.email.split(separator: "@", maxSplits: 1, omittingEmptySubsequences: false)
        let name = Text(String(parts.first ?? "")).font(.system(size: 14, weight: .semibold))
        guard parts.count == 2 else { return name }
        let domain = Text("@" + parts[1]).font(.system(size: 11)).foregroundStyle(.secondary)
        return Text("\(name)\(domain)")
    }

    private func lockLabel(_ text: String) -> some View {
        Label(text, systemImage: "lock.fill").labelStyle(PanelLockLabelStyle())
            .foregroundStyle(PanelTheme.value(remaining: 0)).fixedSize()
    }

    @ViewBuilder private func readings(_ groups: [PanelMetricGroup], now: Date) -> some View {
        if account.quota.models.isEmpty {
            Text(account.quotaReadState.emptyMessage(refreshing: account.isRefreshing))
                .font(.system(size: 11)).foregroundStyle(.secondary).help(account.refreshIssue ?? "")
        }
        ForEach(groups) { group in
            VStack(alignment: .leading, spacing: 7) {
                if let title = group.title {
                    HStack {
                        Text(title).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                        Spacer(minLength: 4)
                        if let lock = group.unlockText(now: now) { lockLabel(lock) }
                    }
                }
                ForEach(group.metrics) { metric in
                    // 막힌 계정에 남아 있는 한도는 지금 쓸 수 없으니 색을 뺀다.
                    row(metric, now: now, muted: group.isLocked && metric.percentage >= 0.5)
                }
            }
            .padding(.top, group.title == nil ? 0 : 2)
        }
        if groups.isEmpty {
            ForEach(account.quota.models.filter(\.isStandaloneMetric)) { metric in
                HStack {
                    Text(metric.displayName).foregroundStyle(.secondary)
                    Spacer()
                    Text(metric.formattedUsage ?? "—").monospacedDigit()
                }.font(.system(size: 11)).lineLimit(1)
            }
        }
    }

    private func row(_ metric: QuotaMetric, now: Date, muted: Bool) -> some View {
        let shown = displayMode.displayValue(from: metric.percentage)
        let percent = metric.percentage < 0 ? "—" : "\(Int(shown.rounded()))%"
        // 이미 가득 찬 창의 지난 초기화 시각은 의미가 없어 숨긴다.
        let resetDate = ProxyAccount.observationDate(metric.resetTime)
        let reset = metric.percentage >= 100 && resetDate <= now ? nil : Self.resetText(from: resetDate, now: now)
        return HStack(spacing: 8) {
            Text(PanelMetricGroup.label(metric)).font(.system(size: 12))
                .foregroundStyle(muted ? .secondary : .primary)
                .lineLimit(1).frame(width: 42, alignment: .leading)
            PanelMeter(percentage: metric.percentage < 0 ? 0 : shown,
                       color: muted ? .primary.opacity(0.28) : PanelTheme.meter(remaining: metric.percentage))
            Text(percent).font(.system(size: 13, weight: muted ? .regular : .bold)).monospacedDigit()
                .foregroundStyle(muted ? .secondary : PanelTheme.value(remaining: metric.percentage))
                .lineLimit(1).frame(width: 42, alignment: .trailing)
            Text(reset ?? "").font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
                .lineLimit(1).frame(width: 72, alignment: .trailing)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(PanelMetricGroup.label(metric))
        .accessibilityValue(percent + (displayMode == .used ? " 사용" : " 남음") + (reset.map { ", \($0) 뒤 초기화" } ?? ""))
        .help(reset.map { "\($0) 뒤 초기화" } ?? metric.displayName)
    }

    static func resetText(from date: Date, now: Date) -> String? {
        guard date != .distantPast else { return nil }
        let minutes = Int(date.timeIntervalSince(now) / 60)
        guard minutes > 0 else { return "곧" }
        if minutes >= 1440 {
            let hours = minutes % 1440 / 60
            return "\(minutes / 1440)일" + (hours > 0 ? " \(hours)시간" : "")
        }
        if minutes >= 60 { return "\(minutes / 60)시간" + (minutes % 60 > 0 ? " \(minutes % 60)분" : "") }
        return "\(minutes)분"
    }
}

private struct PanelLockLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) {
            configuration.icon.font(.system(size: 9))
            configuration.title.font(.system(size: 11, weight: .semibold))
        }
    }
}

struct PanelFooter: View {
    let snapshot: StatusBarMenuSnapshot
    let onRefresh: () -> Void
    let onOpen: () -> Void
    let onSettings: () -> Void
    let onQuit: () -> Void

    var body: some View {
        HStack(spacing: 2) {
            Text(snapshot.isProxyRunning ? (snapshot.proxyAddress ?? "CLIProxyAPI")
                 : snapshot.isLoadingQuotas ? "연결 중…" : "오프라인 · 이전 값")
                .font(.system(size: 11)).foregroundStyle(.tertiary).lineLimit(1)
                .help(snapshot.connectionMessage)
            Spacer(minLength: 8)
            if snapshot.isLoadingQuotas {
                ProgressView().controlSize(.mini).frame(width: 24, height: 24)
            } else {
                button("arrow.clockwise", "새로고침 (⌘R)", onRefresh)
            }
            button("safari", "관리 페이지 열기", onOpen)
            button("gearshape", "설정 (⌘,)", onSettings)
            button("power", "종료", onQuit)
        }
        .padding(.leading, PanelTheme.inset).padding(.trailing, 8).padding(.vertical, 3)
    }

    private func button(_ symbol: String, _ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 12)) }
            .buttonStyle(CompactMenuButtonStyle()).fixedSize()
            .foregroundStyle(.secondary).help(title).accessibilityLabel(title)
    }
}
