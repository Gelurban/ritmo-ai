import SwiftUI

extension View {
    func panelKeys(_ activate: @escaping () -> Void) -> some View {
        focusable(true, interactions: [.activate, .edit])
            .onKeyPress(keys: [.space, .return], phases: .down) { _ in
                activate()
                return .handled
            }
    }
}

struct PanelButton: View {
    let title: LocalizedStringKey
    let action: () -> Void

    init(_ title: LocalizedStringKey, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(title, action: action).panelKeys(action)
    }
}

struct ConnectionViews: View {
    @Bindable var state: PanelState
    let send: (PanelAction) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            if state.page != .summary {
                PanelButton("‹ Volver") { _ = state.goBack() }
            }
            switch state.page {
            case .settings: settings
            case .guide: guide
            case .summary, .connect: setup
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var widgetNote: some View {
        Text("Haz clic secundario en el escritorio, selecciona «Editar widgets» y busca Ritmo.")
            .foregroundStyle(Color.muted)
    }

    private func option(_ title: LocalizedStringKey, value: Bool, action: @escaping (Bool) -> PanelAction) -> some View {
        Toggle(title, isOn: Binding(get: { value }, set: { send(action($0)) }))
            .panelKeys { send(action(!value)) }
    }

    @ViewBuilder private var login: some View {
        option("Abrir al iniciar sesión", value: state.loginEnabled, action: PanelAction.login)
        if let message = state.loginMessage {
            Text(message).foregroundStyle(Color.orange)
        }
    }

    @ViewBuilder private var setup: some View {
        Text("Conectar a Ritmo Server").font(.title3.bold())
        Text("Introduce el origen HTTPS del servidor. Puedes incluir el puerto.")
            .foregroundStyle(Color.muted)
        TextField("https://ritmo.example.invalid:8446", text: $state.candidate)
            .textFieldStyle(.roundedBorder)
            .accessibilityLabel("Origen HTTPS")
            .autocorrectionDisabled()
            .onSubmit { if !state.testing { send(.testCandidate) } }
        HStack {
            PanelButton("Probar conexión") { send(.testCandidate) }
                .disabled(state.testing)
            if state.testing { ProgressView().controlSize(.small) }
        }
        if let error = state.connectionError { Text(error).foregroundStyle(Color.orange) }
        if let validation = state.validation {
            Text(validation).fontWeight(.semibold)
            login
            widgetNote
            PanelButton("Guardar y abrir el resumen") { send(.save) }
                .buttonStyle(.borderedProminent)
                .disabled(state.testing)
        }
        if state.connection == .unconfigured {
            Divider()
            PanelButton("Probar con datos ficticios") { send(.demo) }
            Text("La demostración funciona sin conexión.").foregroundStyle(Color.muted)
        }
    }

    @ViewBuilder private var settings: some View {
        Text("Ajustes").font(.title3.bold())
        Text(state.connection.description).fontWeight(.semibold)
        if state.connection != .demo && state.connection != .unconfigured {
            if let warning = state.warning { Text(warning.message).foregroundStyle(Color.orange) }
            HStack {
                PanelButton("Probar conexión") { send(.testCurrent) }.disabled(state.refreshing)
                PanelButton("Cambiar de servidor") { state.page = .connect }
            }
            if let result = state.currentResult { Text(result) }
            HStack {
                PanelButton("Desvincular") { send(.unlink) }
                PanelButton("Probar con datos ficticios") { send(.demo) }
            }
            Text("Ambas opciones eliminan la conexión y la copia local.").foregroundStyle(Color.muted)
        } else {
            PanelButton("Conectar a Ritmo Server") { state.page = .connect }
            if state.connection == .demo {
                PanelButton("Salir de la demostración") { send(.unlink) }
            }
        }
        Divider()
        option("Barra de menús compacta", value: state.compact, action: PanelAction.compact)
        option("Mostrar alias en widgets", value: state.showAliases, action: PanelAction.aliases)
        login
        widgetNote
        if let status = state.containerStatus { Text(status).foregroundStyle(Color.muted) }
    }

    @ViewBuilder private var guide: some View {
        Text("Guía de barras").font(.headline)
        Text("El color sólido indica la cuota disponible y las rayas muestran el gasto. La marca blanca representa la parte del ciclo que queda.")
        Text("Hasta cinco puntos de diferencia, el consumo va a ritmo. Cada cuenta se renueva por separado.")
        Text("En «Abrir web» puedes ajustar el peso de cada cuenta. Si todas tienen peso, se ponderan el disponible y la marca blanca. Si falta alguno, se usa la media simple.")
        Text("!  Cuota agotada\n?  Sin lectura vigente\n↘  Gasto alto")
    }
}
