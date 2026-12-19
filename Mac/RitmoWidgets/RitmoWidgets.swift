import SwiftUI
import WidgetKit
import RitmoUI
import QuotaCore

private struct WidgetContent: View {
    let entry: RitmoEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        if let content = entry.content {
            RitmoWidgetView(content: content, family: family)
        } else {
            Text(entry.message ?? "Sin datos")
                .foregroundStyle(renderingMode == .fullColor ? Color.white : .primary)
                .widgetURL(QuotaSnapshot.summaryURL)
                .containerBackground(for: .widget) { Color.black }
        }
    }
}

@main
struct RitmoWidgets: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "RitmoSemanal", intent: RitmoWidgetIntent.self,
                               provider: RitmoTimelineProvider()) { entry in
            WidgetContent(entry: entry)
        }
        .configurationDisplayName("Ritmo semanal")
        .description("Consulta la cuota disponible y el ritmo de cada cuenta.")
        .supportedFamilies([.systemMedium, .systemLarge, .systemExtraLarge])
    }
}
