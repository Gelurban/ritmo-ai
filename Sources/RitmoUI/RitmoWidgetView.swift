import SwiftUI
import WidgetKit
import QuotaCore

public struct RitmoWidgetView: View {
    private let content: WidgetPresentation
    private let family: WidgetFamily
    @Environment(\.widgetRenderingMode) private var renderingMode
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric private var textSize = 11.5

    public init(content: WidgetPresentation, family: WidgetFamily) {
        self.content = content
        self.family = family
    }

    public init(snapshot: QuotaSnapshot, family: WidgetFamily, useIndices: Bool = true) {
        self.init(content: WidgetPresentation(snapshot: snapshot, family: family, useIndices: useIndices),
                  family: family)
    }

    private var fullColor: Bool { renderingMode == .fullColor }
    private var ink: Color { fullColor ? .white : .primary }
    private var secondaryInk: Color { fullColor && contrast != .increased ? .muted : ink }
    private var faded: Double { contrast == .increased || !fullColor ? 0.88 : 0.74 }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Text(content.warning ?? (family == .systemMedium ? "Ritmo" : "Cuota semanal disponible")).bold()
                Spacer(minLength: 0)
                Text(content.reference).foregroundStyle(secondaryInk).layoutPriority(1)
            }
            .font(.system(size: min(14, textSize + 0.5)))
            .padding(.bottom, 4)
            ForEach(content.groups) { group in
                if group.id != content.groups.first?.id && group.id != .claudeFable {
                    Rectangle().fill(ink.opacity(contrast == .increased ? 0.55 : 0.2))
                        .frame(height: 1).accessibilityHidden(true)
                }
                if family == .systemExtraLarge {
                    wide(group)
                } else {
                    compact(group)
                    ForEach(group.rows) { row in
                        account(row, in: group.id, wide: false)
                    }
                }
            }
            if family == .systemExtraLarge {
                HStack {
                    Legend()
                    Spacer()
                    if content.groups.contains(where: { $0.rows.contains { $0.reset != nil } }) {
                        Text("↻ Reinicio").foregroundStyle(secondaryInk)
                    }
                }.padding(.top, 4)
            }
        }
        .buttonStyle(.plain)
        .lineLimit(1).minimumScaleFactor(0.8)
        .font(.system(size: min(13, textSize)))
        .monospacedDigit()
        .foregroundStyle(ink)
        .fontWeight(contrast == .increased ? .semibold : nil)
        .transaction { if reduceMotion { $0.disablesAnimations = true } }
        .widgetURL(content.url)
        .containerBackground(for: .widget) { Color.base }
    }

    @ViewBuilder private func more(_ group: WidgetPresentation.Section) -> some View {
        if let more = group.more {
            Link(destination: group.url) {
                Text(more).font(.system(size: 11, weight: .semibold)).underline()
            }
            .accessibilityLabel("\(more) de \(group.id.name)")
            .fixedSize()
        }
    }

    @ViewBuilder private func alert(_ group: WidgetPresentation.Section) -> some View {
        if group.exhausted {
            Text("!").bold().foregroundStyle(fullColor ? Quota.Pace.exhausted.color : ink)
                .accessibilityLabel("Una cuota agotada")
        }
    }

    private func compact(_ group: WidgetPresentation.Section) -> some View {
        HStack(spacing: 5) {
            Link(destination: group.url) {
                HStack(spacing: 5) {
                    GroupTitle(group: group.id, short: true).frame(width: 72, alignment: .leading)
                    if let mean = group.average {
                        Text(mean.percentage).bold().frame(width: 35, alignment: .trailing)
                        QuotaBarView(summary: mean, tint: group.id.provider.tint).frame(minWidth: 24).frame(height: 7)
                        if let difference = group.difference {
                            Text(difference).foregroundStyle(color(mean)).frame(width: 48, alignment: .trailing)
                        }
                    } else {
                        Text("— " + group.missing)
                        Spacer(minLength: 0)
                    }
                    if family == .systemMedium && group.hasBankedResets {
                        Text("↻+").bold().accessibilityLabel("Hay reinicios guardados")
                    }
                    alert(group)
                }
                .opacity(group.historical ? faded : 1)
                .accessibilityElement(children: .combine)
            }
            more(group)
        }
        .frame(maxHeight: .infinity)
    }

    private func wide(_ group: WidgetPresentation.Section) -> some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 4) {
                    GroupTitle(group: group.id, short: group.more != nil).font(.system(size: 13))
                    alert(group)
                    Spacer(minLength: 0)
                    more(group)
                }
                Link(destination: group.url) {
                    VStack(alignment: .leading, spacing: 5) {
                        if let mean = group.average {
                            HStack(alignment: .firstTextBaseline, spacing: 5) {
                                Text(mean.percentage).font(.system(size: 19, weight: .semibold))
                                Text(mean.idealLabel).foregroundStyle(secondaryInk)
                                if let difference = group.difference {
                                    Text(difference).foregroundStyle(color(mean))
                                }
                            }
                            QuotaBarView(summary: mean, tint: group.id.provider.tint).frame(height: 6)
                        } else {
                            Text("— " + group.missing)
                        }
                    }
                    .opacity(group.historical ? faded : 1)
                    .accessibilityElement(children: .combine)
                }
            }
            .frame(width: 169, alignment: .leading)
            VStack(spacing: 5) {
                ForEach(0..<((group.rows.count + 1) / 2), id: \.self) { line in
                    HStack(spacing: 8) {
                        ForEach(group.rows.dropFirst(line * 2).prefix(2)) { row in
                            account(row, in: group.id, wide: true)
                        }
                        if group.rows.count == line * 2 + 1 {
                            Color.clear.frame(maxWidth: .infinity)
                        }
                    }
                }
            }
        }
        .frame(maxHeight: .infinity)
    }

    private func color(_ summary: PaceSummary?) -> Color {
        fullColor && contrast != .increased ? summary?.pace?.color ?? secondaryInk : ink
    }

    private func account(_ row: WidgetPresentation.Row, in group: QuotaGroup, wide: Bool) -> some View {
        Link(destination: row.url) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: row.bankedLabel == nil ? 6 : 4) {
                    Text(row.name).bold()
                        .frame(minWidth: 18, maxWidth: 34, minHeight: 17)
                        .overlay(Capsule().stroke(fullColor ? group.provider.tint : ink, lineWidth: 1))
                    Text(row.percentage).fontWeight(.semibold).frame(width: 36, alignment: .trailing)
                    if let summary = row.summary {
                        QuotaBarView(summary: summary, tint: group.provider.tint).frame(height: 9)
                    } else {
                        Spacer(minLength: 0)
                    }
                    if family != .systemMedium, let label = row.bankedLabel {
                        BankedResetBadge(label: label, urgent: row.bankedUrgent, compact: true)
                            .frame(maxWidth: 52).layoutPriority(1)
                    }
                    if wide {
                        if let reset = row.reset {
                            Text("↻ " + reset).foregroundStyle(secondaryInk).layoutPriority(1)
                        }
                    } else {
                        Text(row.detail).foregroundStyle(row.historical ? secondaryInk : color(row.summary))
                            .frame(width: row.summary == nil ? 150 : 115, alignment: .trailing)
                    }
                }
                if wide {
                    HStack(spacing: 6) {
                        if let difference = row.difference { Text(difference).bold() }
                        Text(row.detail)
                    }
                    .foregroundStyle(row.historical ? secondaryInk : color(row.summary))
                }
            }
            .opacity(row.historical ? faded : 1)
            .padding(.horizontal, wide ? 8 : 0)
            .padding(.vertical, wide ? 6 : 0)
            .background(wide ? ink.opacity(0.07) : .clear, in: RoundedRectangle(cornerRadius: 8))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityLabel(row.spoken)
    }
}
