import SwiftUI
import QuotaCore

public struct RitmoPanelView: View {
    private let snapshot: QuotaSnapshot
    @Bindable private var state: PanelState
    private let send: (PanelAction) -> Void
    private let quit: () -> Void

    private let refresh: () -> Void
    private let useIndices: Bool
    @FocusState private var focus: PanelFocus?
    @ScaledMetric private var textSize = 12.0

    public init(snapshot: QuotaSnapshot, state: PanelState, useIndices: Bool = false,
                send: @escaping (PanelAction) -> Void = { _ in },
                refresh: @escaping () -> Void, quit: @escaping () -> Void) {
        self.useIndices = useIndices
        self.send = send
        self.refresh = refresh
        self.snapshot = snapshot
        self.state = state
        self.quit = quit
    }

    public var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if state.page == .summary && state.connection != .unconfigured {
                if let warning = state.warning {
                    banner(warning)
                } else if let result = state.currentResult {
                    Text(result).padding(10)
                }
                if snapshot.groups.isEmpty {
                    if state.warning == nil {
                        Text(state.refreshing ? "Consultando el servidor…" : "Sin cuentas disponibles")
                            .padding(24)
                    }
                } else if state.warning != .denied {
                    summary
                }
            } else {
                ViewThatFits(in: .vertical) {
                    ConnectionViews(state: state, send: send)
                    ScrollView { ConnectionViews(state: state, send: send) }
                }
            }
            Divider()
            footer
        }
        .onChange(of: state.focus, initial: true) { _, target in
            if focus != target { focus = target }
        }
        .onChange(of: focus) { _, target in
            if state.focus != target { state.focus = target }
        }
        .onKeyPress(keys: [.tab]) { key in
            guard let next = state.nextFocus(after: focus, backwards: key.modifiers.contains(.shift), in: snapshot)
            else { return .ignored }
            focus = next
            return .handled
        }
        .font(.system(size: min(14, textSize)))
        .monospacedDigit()
        .frame(width: 410)
        .frame(maxHeight: 560)
        .foregroundStyle(.white)
        .background(Color.base)
        .environment(\.colorScheme, .dark)
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text("Ritmo").font(.system(size: 19, weight: .bold))
                if state.connection == .demo {
                    Text("Demo · Datos ficticios").foregroundStyle(Provider.claude.tint)
                } else {
                    Text("Cuota semanal disponible").foregroundStyle(Color.muted)
                }
            }
            Spacer()
            if state.connection == .demo && state.page == .summary {
                PanelButton("Conectar servidor") { state.page = .connect }
                    .focused($focus, equals: .connect)
            }
            if state.connection.isActive {
                if let date = snapshot.receivedAt { Text(Format.time(date)).fontWeight(.semibold) }
                Button(action: refresh) {
                    Image(systemName: "arrow.clockwise").font(.title3)
                }
                .buttonStyle(.plain)
                .panelKeys(refresh)
                .focused($focus, equals: .refresh)
                .keyboardShortcut("r")
                .accessibilityLabel("Actualizar")
                .help("Actualizar")
                .opacity(state.refreshing ? 0.6 : 1)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 11)
    }

    private func banner(_ warning: PanelWarning) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(warning.label(copy: snapshot.receivedAt))
                .foregroundStyle(Color.orange)
                .fixedSize(horizontal: false, vertical: true)
            if let result = state.currentResult { Text(result) }
            HStack {
                if let title = warning.retryTitle {
                    PanelButton(LocalizedStringKey(title)) {
                        if warning == .denied { send(.testCurrent) } else { refresh() }
                    }.disabled(state.refreshing)
                    .focused($focus, equals: .retry)
                }
                PanelButton("Ajustes") { state.showSettings() }
                    .focused($focus, equals: .settings)
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
    }

    private var summary: some View {
        ViewThatFits(in: .vertical) {
            groups.fixedSize(horizontal: false, vertical: true)
            ScrollViewReader { reader in
                ScrollView { groups }
                    .onChange(of: state.highlightedProvider, initial: true) { _, selected in
                        if let selected { reader.scrollTo(selected.weekly, anchor: .top) }
                    }
                    .onChange(of: focus) { _, selected in
                        if case .row(let row) = selected { reader.scrollTo(row) }
                    }
                    .onChange(of: state.expanded, initial: true) { _, selected in
                        if let selected { reader.scrollTo(selected, anchor: .center) }
                    }
            }
        }
        .onChange(of: state.expanded) { previous, selected in
            if let row = selected ?? previous { focus = .row(row) }
        }
        .background(Color.surface)
    }

    private var groups: some View {
        VStack(spacing: 0) {
            ForEach(snapshot.groups) { group in
                VStack(spacing: 4) {
                    GroupPaceBarView(group: group)
                    ForEach(group.rows) { row in
                        account(row).id(row.id)
                    }
                }
                .padding(.horizontal, 15)
                .padding(.vertical, group.id == .claudeFable ? 6 : 10)
                .background(group.id.provider.tint.opacity(state.highlightedProvider == group.id.provider ? 0.13 : 0))
                .id(group.id)
                if group.id != .claudeWeekly && group.id != snapshot.groups.last?.id {
                    Divider().padding(.horizontal, 15)
                }
            }
        }
    }

    private func account(_ row: QuotaRow) -> some View {
        let expanded = state.expanded == row.id
        return VStack(spacing: 4) {
            Button {
                state.toggle(row.id)
            } label: {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 7) {
                        AccountMeter(row: row, displayAlias: row.displayAlias(useIndices: useIndices))
                        Text(row.summary == nil ? row.reading.checkedAt.map(Format.time) ?? "—" : "↻ " + row.reset)
                            .foregroundStyle(Color.muted).frame(width: 65)
                        Text(row.prediction).foregroundStyle(row.summary?.pace?.color ?? .muted)
                            .frame(width: 105, alignment: .trailing)
                    }
                    .frame(height: 30)
                    if let label = row.planLabel {
                        Text(label).foregroundStyle(row.reading.group.provider.tint)
                            .padding(.leading, 32).padding(.bottom, 3)
                    }
                    if let credits = row.resetPresentation {
                        BankedResetBadge(label: credits.panelLabel, urgent: credits.urgent)
                            .padding(.leading, 32).padding(.bottom, 3)
                    }
                }
                .font(.system(size: min(13, textSize - 0.5), weight: .medium))
                .lineLimit(1).minimumScaleFactor(0.85)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .panelKeys { state.toggle(row.id) }
            .focused($focus, equals: .row(row.id))
            .accessibilityLabel(row.spoken(useIndices: useIndices) + (row.planLabel.map { " " + $0 } ?? ""))
            .accessibilityHint(expanded ? "Replegar detalle" : "Ampliar detalle")
            if expanded { detail(row) }
        }
    }

    private func detail(_ row: QuotaRow) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("\(row.reading.group.name) · Cuenta \(row.displayAlias(useIndices: useIndices))").bold()
            if let summary = row.summary, let quota = row.reading.quota {
                Text("\(summary.percentage) disponible · \(Format.percent(1 - summary.remaining)) consumido · Quedan \(row.reset)")
                Text("\(summary.idealLabel) · \(summary.detailDelta) · \(summary.pace?.label ?? "Sin ritmo")")
                    .foregroundStyle(summary.pace?.color ?? .muted)
                if summary.remaining == 0 {
                    Text("Se ha consumido toda la cuota de este límite. Las demás cuotas son independientes.")
                } else if row.forecast != nil {
                    Text("\(row.prediction). La previsión supone que se mantiene el consumo medio desde el inicio del ciclo hasta la lectura.")
                } else {
                    Text("Se necesitan la fecha de reinicio y al menos 12 horas de ciclo para estimar el consumo.")
                }
                if let reset = row.localReset() {
                    Text("Reinicio local · \(reset) · Lectura \(Format.time(quota.checkedAt))")
                        .foregroundStyle(Color.muted)
                }
            } else {
                Text(row.unavailableLabel)
                if let date = row.reading.checkedAt {
                    Text("Lectura " + Format.time(date)).foregroundStyle(Color.muted)
                }
            }
            if let credits = row.resetPresentation {
                Divider()
                HStack {
                    Text("Reinicios guardados").bold()
                    Spacer()
                    Text(credits.total)
                }
                let lines = credits.details()
                ForEach(lines.indices, id: \.self) { index in
                    Text(lines[index]).foregroundStyle(Color.muted)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .padding(11)
        .background(Color.base, in: RoundedRectangle(cornerRadius: 9))
        .accessibilityElement(children: .combine)
    }

    private var footer: some View {
        HStack {
            Legend()
            Spacer()
            if state.connection.isActive {
                PanelButton("Abrir web") { send(.openWeb) }
                    .focused($focus, equals: .web)
            }
            Menu {
                Button("Ajustes") { state.showSettings() }.keyboardShortcut(",")
                Button("Guía de barras") { state.page = .guide }
                Divider()
                Button("Salir", action: quit).keyboardShortcut("q")
            } label: {
                Image(systemName: "gearshape").font(.system(size: 15))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .focusable(true, interactions: [.activate, .edit])
            .focused($focus, equals: .options)
            .accessibilityLabel("Opciones")
        }
        .padding(.horizontal, 16).frame(height: 44)
    }
}
