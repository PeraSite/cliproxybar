import SwiftUI
import CLIProxyBarCore

/// 패널 전체가 공유하는 무채색 테마. 색은 잔량이 부족할 때만 쓴다.
enum PanelTheme {
    static let width: CGFloat = 320
    static let inset: CGFloat = 14

    static func meter(remaining: Double) -> Color {
        if remaining < 0 { return .secondary }
        if remaining <= 5 { return Color(nsColor: .systemRed) }
        if remaining <= 20 { return Color(nsColor: .systemOrange) }
        return .primary.opacity(0.82)
    }

    static func value(remaining: Double) -> Color {
        remaining >= 0 && remaining <= 20 ? meter(remaining: remaining) : .primary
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
                             metrics: (buckets[title] ?? []).sorted { rank($0) < rank($1) })
        }
    }

    static func split(_ name: String) -> (group: String?, window: String) {
        guard let range = name.range(of: " · ", options: .backwards) else { return (nil, name) }
        return (String(name[..<range.lowerBound]), String(name[range.upperBound...]))
    }

    /// 짧은 창을 항상 먼저 보여준다.
    @MainActor private static func rank(_ metric: QuotaMetric) -> Int {
        switch label(metric) {
        case "5시간": 0
        case "1일": 1
        case "주간": 2
        case "월간": 3
        default: 4
        }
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
                        .frame(width: max(5, geometry.size.width * min(100, percentage) / 100))
                }
            }
        }
        .frame(height: 5)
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
        .padding(.top, 8).padding(.bottom, 2)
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
            VStack(alignment: .leading, spacing: 7) {
                header
                if !account.quota.isForbidden { readings(now: context.date) }
            }
            .padding(.horizontal, 8).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(isHovered ? 0.06 : 0)))
            .contentShape(Rectangle())
            .padding(.horizontal, PanelTheme.inset - 8)
        }
        .onHover { isHovered = $0 }
    }

    private var header: some View {
        HStack(spacing: 6) {
            Text(account.email).font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
                .foregroundStyle(account.quota.isForbidden ? .tertiary : .primary)
            Spacer(minLength: 8)
            if account.quota.isForbidden {
                Text("꺼짐").font(.system(size: 11)).foregroundStyle(.tertiary)
            } else {
                if let symbol = account.quotaReadState.symbol {
                    Image(systemName: symbol).font(.system(size: 10))
                        .foregroundStyle(account.quotaReadState.isFailure ? AnyShapeStyle(Color(nsColor: .systemOrange)) : AnyShapeStyle(.tertiary))
                        .help(account.refreshIssue ?? "저장된 값")
                }
                if let plan = account.quota.planDisplayName {
                    Text(plan.replacingOccurrences(of: "_", with: " ")).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
    }

    @ViewBuilder private func readings(now: Date) -> some View {
        let groups = PanelMetricGroup.groups(from: account.quota.models)
        if account.quota.models.isEmpty {
            Text(account.quotaReadState.emptyMessage(refreshing: account.isRefreshing))
                .font(.system(size: 11)).foregroundStyle(.tertiary).help(account.refreshIssue ?? "")
        }
        ForEach(groups) { group in
            VStack(alignment: .leading, spacing: 6) {
                if let title = group.title {
                    Text(title).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
                ForEach(group.metrics) { row($0, now: now) }
            }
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

    private func row(_ metric: QuotaMetric, now: Date) -> some View {
        let shown = displayMode.displayValue(from: metric.percentage)
        let percent = metric.percentage < 0 ? "—" : "\(Int(shown.rounded()))%"
        // 이미 가득 찬 창의 지난 초기화 시각은 의미가 없어 숨긴다.
        let resetDate = ProxyAccount.observationDate(metric.resetTime)
        let reset = metric.percentage >= 100 && resetDate <= now ? nil : Self.resetText(metric.resetTime, now: now)
        return HStack(spacing: 8) {
            Text(PanelMetricGroup.label(metric)).font(.system(size: 11)).foregroundStyle(.secondary)
                .lineLimit(1).frame(width: 42, alignment: .leading)
            PanelMeter(percentage: metric.percentage < 0 ? 0 : shown, color: PanelTheme.meter(remaining: metric.percentage))
            Text(percent).font(.system(size: 12, weight: .semibold)).monospacedDigit()
                .foregroundStyle(PanelTheme.value(remaining: metric.percentage))
                .lineLimit(1).frame(width: 38, alignment: .trailing)
            Text(reset ?? "").font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
                .lineLimit(1).frame(width: 74, alignment: .trailing)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(PanelMetricGroup.label(metric))
        .accessibilityValue(percent + (displayMode == .used ? " 사용" : " 남음") + (reset.map { ", \($0) 뒤 초기화" } ?? ""))
        .help(reset.map { "\($0) 뒤 초기화" } ?? metric.displayName)
    }

    static func resetText(_ raw: String, now: Date) -> String? {
        let date = ProxyAccount.observationDate(raw)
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
