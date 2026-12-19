import SwiftUI
import WidgetKit
import QuotaCore

private struct Hatching: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        for x in stride(from: -rect.height, to: rect.width, by: 5) {
            path.move(to: CGPoint(x: x, y: rect.height))
            path.addLine(to: CGPoint(x: x + rect.height, y: 0))
        }
        return path
    }
}

public struct QuotaBarView: View {
    let summary: PaceSummary
    let tint: Color
    @Environment(\.displayScale) private var scale
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.widgetRenderingMode) private var renderingMode
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(summary: PaceSummary, tint: Color) {
        self.summary = summary
        self.tint = tint
    }

    public var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let height = proxy.size.height
            let monochrome = renderingMode != .fullColor
            let strong = contrast == .increased
            let fill = monochrome ? Color.primary : strong ? Color.white : tint
            ZStack(alignment: .leading) {
                fill.opacity(0.08)
                Hatching().stroke(fill.opacity(strong ? 0.65 : 0.38), lineWidth: strong ? 1.5 : 1)
                fill.frame(width: width * summary.remaining).widgetAccentable()
            }
            .clipShape(RoundedRectangle(cornerRadius: min(height / 2, 4)))
            if let ideal = summary.ideal {
                let x = min(max(0, width - 2), max(0, ((width * ideal - 1) * scale).rounded() / scale))
                // Leave a transparent gutter when WidgetKit maps both colors to one tint.
                Rectangle().fill(.black)
                    .frame(width: strong ? 6 : 4, height: height + 6)
                    .blendMode(monochrome ? .destinationOut : .normal)
                    .offset(x: x - (strong ? 2 : 1), y: -3)
                Rectangle().fill(monochrome ? Color.primary : .white)
                    .frame(width: 2, height: height + 4)
                    .offset(x: x, y: -2)
            }
        }
        .compositingGroup()
        .transaction { if reduceMotion { $0.disablesAnimations = true } }
        .accessibilityHidden(true)
    }
}

struct GroupTitle: View {
    let group: QuotaGroup
    var short = false
    @Environment(\.widgetRenderingMode) private var mode

    var body: some View {
        HStack(spacing: 5) {
            Text(group.symbol).foregroundStyle(mode == .fullColor ? group.provider.tint : .primary).accessibilityHidden(true)
            Text(short ? group.shortName : group.name).fontWeight(.semibold)
        }
        .padding(.leading, group == .claudeFable ? 8 : 0)
    }
}

public struct GroupPaceBarView: View {
    let group: GroupSummary

    @ScaledMetric private var labelSize = 11.5

    public init(group: GroupSummary) { self.group = group }

    public var body: some View {
        HStack(spacing: 4) {
            GroupTitle(group: group.id).font(.system(size: 14))
            Spacer(minLength: 2)
            if let mean = group.average, group.rows.count > 1 {
                VStack(spacing: 5) {
                    HStack(spacing: 7) {
                        Text(mean.percentage).font(.system(size: 14, weight: .semibold))
                        Text(group.weighted ? "media ponderada" : "media simple").foregroundStyle(Color.muted)
                        Spacer(minLength: 0)
                        Text(mean.idealLabel)
                        Text(mean.delta).foregroundStyle(mean.pace?.color ?? .muted)
                    }
                    HStack(spacing: 9) {
                        QuotaBarView(summary: mean, tint: group.id.provider.tint).frame(height: 6)
                        Text(mean.pace?.label ?? "Sin ritmo").foregroundStyle(mean.pace?.color ?? .muted)
                    }
                }.frame(width: 238)
            } else if let single = group.average {
                Text(single.idealLabel).foregroundStyle(Color.muted)
                Text(single.delta).foregroundStyle(single.pace?.color ?? .muted)
            } else {
                Text(group.neverReportedFable ? group.missingLabel : "— " + group.missingLabel)
            }
        }
        .font(.system(size: min(13, labelSize)))
        .lineLimit(1).minimumScaleFactor(0.8)
        .monospacedDigit()
        .accessibilityElement(children: .combine)
    }
}

struct BankedResetBadge: View {
    let label: String
    let urgent: Bool
    var compact = false
    @Environment(\.widgetRenderingMode) private var mode
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let amber = Color(red: 1, green: 0.79, blue: 0.38)
        let color = mode != .fullColor ? Color.primary : urgent ? amber : Color.white
        Text(label)
            .font(.system(size: compact ? 10 : 11.5, weight: urgent ? .bold : .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, compact ? 4 : 7)
            .padding(.vertical, 2)
            .background(color.opacity(urgent ? 0.16 : 0.09), in: Capsule())
            .overlay(Capsule().strokeBorder(color.opacity(urgent || contrast == .increased ? 0.6 : 0)))
    }
}

struct AccountMeter: View {
    let row: QuotaRow
    let displayAlias: String
    @ScaledMetric private var valueSize = 12.0

    var body: some View {
        let color = row.reading.group.provider.tint
        HStack(spacing: 6) {
            Text(displayAlias)
                .font(.system(size: min(12, valueSize - 1), weight: .bold)).foregroundStyle(Color.base)
                .frame(minWidth: 19, minHeight: 19)
                .padding(.horizontal, 1)
                .background(color, in: Capsule())
                .frame(maxWidth: 26)
            Text(row.summary?.percentage ?? row.historicalRemaining.map(Format.percent) ?? "—")
                .opacity(row.historicalRemaining == nil ? 1 : 0.55)
                .font(.system(size: min(13.5, valueSize), weight: .semibold))
                .frame(width: 38, alignment: .trailing)
            if let summary = row.summary {
                QuotaBarView(summary: summary, tint: color).frame(height: 12)
            } else {
                Spacer()
            }
        }
    }
}

struct Legend: View {
    @Environment(\.widgetRenderingMode) private var mode
    @Environment(\.colorSchemeContrast) private var contrast
    var body: some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 2).frame(width: 12, height: 8)
            Text("Disponible").padding(.trailing, 6)
            Hatching().stroke(lineWidth: 1).frame(width: 13, height: 9).clipped()
            Text("Gastado").padding(.trailing, 6)
            Rectangle().fill(mode == .fullColor ? Color.white : .primary).frame(width: 2, height: 12)
            Text("Ideal")
        }
        .font(.system(size: 11))
        .foregroundStyle(mode == .fullColor ? (contrast == .increased ? Color.white : .muted) : .primary)
        .accessibilityElement(children: .combine)
    }
}
