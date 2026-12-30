import AppKit
import EventKit
import SwiftUI

// Pestaña de tareas sincronizada con Recordatorios de Apple

struct Recordatorio: Identifiable, Equatable {
    let id: String
    var titulo: String
    var fecha: Date?
    var conHora: Bool

    var vencido: Bool {
        guard let f = fecha else { return false }
        return conHora ? f < Date() : f < Calendar.current.startOfDay(for: Date())
    }
}

final class Recordatorios: ObservableObject {
    enum Acceso { case sinPedir, concedido, denegado }

    @Published var acceso = Acceso.sinPedir
    @Published var pendientes: [Recordatorio] = []
    @Published var nueva = ""
    @Published var conHora = false {
        didSet { if conHora && !oldValue && hora <= Date() { hora = Date().addingTimeInterval(3600) } }
    }
    @Published var hora = Date().addingTimeInterval(3600)
    @Published var error = ""
    @Published var verLocales = false
    @Published private(set) var importadas = Set(UserDefaults.standard.stringArray(forKey: claveImportadas) ?? [])

    static let claveImportadas = "tareasImportadas"

    private var tienda = EKEventStore()
    private var observadores: [NSObjectProtocol] = []
    private var serie = 0                       // descarta lecturas atrasadas
    private var recarga: DispatchWorkItem?
    private var pidiendo = false

    // No muestra ningún diálogo: solo mira el permiso que ya existe
    init() {
        let centro = NotificationCenter.default
        observadores.append(centro.addObserver(forName: .EKEventStoreChanged, object: nil, queue: .main) { [weak self] _ in
            self?.programarCarga()
        })
        observadores.append(centro.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.revisarAcceso()
        })
        guard !modoCaptura else { return }
        acceso = Recordatorios.permiso()
        cargar()
    }

    deinit { observadores.forEach(NotificationCenter.default.removeObserver) }

    private static func permiso() -> Acceso {
        switch EKEventStore.authorizationStatus(for: .reminder) {
        case .fullAccess: return .concedido
        case .notDetermined: return .sinPedir
        default: return .denegado          // denegado, restringido o solo escritura
        }
    }

    // Por si el permiso se cambió en Ajustes del Sistema
    func revisarAcceso() {
        guard !modoCaptura else { return }
        let a = Recordatorios.permiso()
        guard a != acceso else { return }
        acceso = a
        if a == .concedido {
            tienda.reset()
            cargar()
        } else {
            serie += 1
            pendientes = []
        }
    }

    // Llamar solo desde un botón
    func pedirAcceso() {
        guard !pidiendo else { return }
        pidiendo = true
        error = ""
        NSApp.activate(ignoringOtherApps: true)   // app sin Dock: así el diálogo sale al frente
        tienda.requestFullAccessToReminders { [weak self] _, fallo in
            DispatchQueue.main.async {
                guard let self else { return }
                self.pidiendo = false
                if let fallo { self.error = fallo.localizedDescription }
                self.revisarAcceso()
            }
        }
    }

    func abrirAjustes() {
        if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Reminders") {
            NSWorkspace.shared.open(u)
        }
    }

    // iCloud avisa varias veces seguidas: se junta en una sola lectura
    private func programarCarga() {
        recarga?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.cargar() }
        recarga = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: w)
    }

    func cargar() {
        guard !modoCaptura, acceso == .concedido else { return }
        serie += 1
        let n = serie
        let filtro = tienda.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
        tienda.fetchReminders(matching: filtro) { [weak self] r in
            let lista = (r ?? []).map { x -> (Recordatorio, Date) in
                let c = x.dueDateComponents
                let fecha = c.flatMap { ($0.calendar ?? Calendar.current).date(from: $0) }
                return (Recordatorio(id: x.calendarItemIdentifier, titulo: x.title ?? "",
                                     fecha: fecha, conHora: c?.hour != nil),
                        x.creationDate ?? .distantPast)
            }
            // Primero los que tienen fecha (el más próximo arriba); luego los recientes
            .sorted { a, b in
                switch (a.0.fecha, b.0.fecha) {
                case let (x?, y?): return x < y
                case (_?, nil): return true
                case (nil, _?): return false
                default: return a.1 > b.1
                }
            }
            .map(\.0)
            DispatchQueue.main.async {
                guard let self, self.serie == n, self.acceso == .concedido else { return }
                if self.pendientes != lista { self.pendientes = lista }
            }
        }
    }

    private var listaDestino: EKCalendar? {
        tienda.defaultCalendarForNewReminders()
            ?? tienda.calendars(for: .reminder).first { $0.allowsContentModifications }
    }

    private func crear(_ titulo: String, _ fecha: Date?, en lista: EKCalendar) -> EKReminder {
        let r = EKReminder(eventStore: tienda)
        r.title = titulo
        r.calendar = lista
        if let fecha {
            var c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day, .hour, .minute], from: fecha)
            c.timeZone = .current
            r.dueDateComponents = c
            // La alarma es la que hace sonar el aviso en el Mac y el iPhone
            // Se usa la fecha sin segundos, para que suene a la misma hora que se ve
            if let cuando = Calendar(identifier: .gregorian).date(from: c), cuando > Date() {
                r.addAlarm(EKAlarm(absoluteDate: cuando))
            }
        }
        return r
    }

    func agregar() {
        let t = nueva.trimmingCharacters(in: .whitespacesAndNewlines)
        guard acceso == .concedido, !t.isEmpty else { return }
        guard let lista = listaDestino else { error = "No hay una lista donde guardar"; return }
        if conHora && hora <= Date() { error = "Esa hora ya pasó"; return }
        do {
            try tienda.save(crear(t, conHora ? hora : nil, en: lista), commit: true)
            error = ""; nueva = ""; conHora = false
            hora = Date().addingTimeInterval(3600)
            cargar()
        } catch {
            tienda.reset()
            self.error = "No se pudo guardar"
        }
    }

    func completar(_ id: String) {
        guard acceso == .concedido, let r = tienda.calendarItem(withIdentifier: id) as? EKReminder else { cargar(); return }
        r.isCompleted = true
        do {
            try tienda.save(r, commit: true)
            error = ""
            serie += 1
            pendientes.removeAll { $0.id == id }
        } catch {
            tienda.reset()
            self.error = "No se pudo completar"
        }
        cargar()
    }

    func porImportar(_ tareas: [Tarea]) -> [Tarea] {
        tareas.filter { !$0.hecha && !importadas.contains($0.id.uuidString) }
    }

    // Copia las tareas locales pendientes; las originales no se tocan
    func importar(_ tareas: [Tarea]) {
        let nuevas = porImportar(tareas)
        guard acceso == .concedido, !nuevas.isEmpty else { return }
        guard let lista = listaDestino else { error = "No hay una lista donde guardar"; return }
        do {
            for t in nuevas { try tienda.save(crear(t.texto, t.fecha, en: lista), commit: false) }
            try tienda.commit()
            importadas.formUnion(nuevas.map(\.id.uuidString))
            UserDefaults.standard.set(Array(importadas), forKey: Recordatorios.claveImportadas)
            error = ""
        } catch {
            tienda.reset()
            self.error = "No se pudo importar"
        }
        cargar()
    }
}

// `local` es la lista de tareas de siempre: se muestra mientras no haya permiso
struct RecordatoriosVista<Local: View>: View {
    @ObservedObject var r: Recordatorios
    var tareas: [Tarea]
    var tinte: Color
    @ViewBuilder var local: () -> Local

    var body: some View {
        VStack(spacing: 6) {
            if r.acceso != .concedido {
                permiso
                local()
            } else if r.verLocales {
                HStack {
                    boton("‹ Recordatorios") { r.verLocales = false }
                    Spacer()
                    Text(r.error).font(.system(size: 10)).foregroundStyle(.red).lineLimit(1)
                    let n = r.porImportar(tareas).count
                    if n > 0 { boton("Importar \(n) a Recordatorios") { r.importar(tareas) } }
                }
                local()
            } else {
                entrada
                lista
                if !tareas.isEmpty || !r.error.isEmpty { pie }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .controlSize(.small)
        .environment(\.colorScheme, .dark)
        .onAppear { r.revisarAcceso(); r.cargar() }
    }

    private var permiso: some View {
        HStack(spacing: 8) {
            Text(!r.error.isEmpty ? r.error
                 : r.acceso == .denegado ? "Sin permiso para Recordatorios"
                 : "Sincroniza con Recordatorios de Apple")
                .lineLimit(1)
            Spacer()
            if r.acceso == .denegado {
                boton("Abrir Ajustes") { r.abrirAjustes() }
            } else {
                boton("Conectar") { r.pedirAcceso() }
            }
        }
        .font(.system(size: 11)).foregroundStyle(.white.opacity(0.75))
    }

    private var entrada: some View {
        HStack(spacing: 6) {
            TextField("Nuevo recordatorio", text: $r.nueva).textFieldStyle(.roundedBorder).onSubmit { r.agregar() }
            Toggle("Hora", isOn: $r.conHora).toggleStyle(.checkbox).foregroundStyle(.white)
            if r.conHora { DatePicker("", selection: $r.hora).labelsHidden().fixedSize() }
            boton("Agregar") { r.agregar() }
        }
    }

    private var lista: some View {
        ScrollView {
            LazyVStack(spacing: 5) {
                if r.pendientes.isEmpty {
                    Text("Nada pendiente").font(.system(size: 12)).foregroundStyle(.white.opacity(0.5)).padding(.top, 14)
                }
                ForEach(r.pendientes) { x in
                    HStack(spacing: 8) {
                        Button { r.completar(x.id) } label: {
                            Image(systemName: "circle").foregroundStyle(tinte).frame(width: 20, height: 20)
                        }
                        .buttonStyle(Rebote())
                        .help("Completar")
                        Text(x.titulo).font(.system(size: 13)).foregroundStyle(.white).lineLimit(1)
                        Spacer(minLength: 4)
                        if let f = x.fecha {
                            Text(f, format: x.conHora ? .dateTime.day().month().hour().minute() : .dateTime.day().month())
                                .font(.system(size: 10))
                                .foregroundStyle(x.vencido ? Color.red : .white.opacity(0.65))
                        }
                    }
                }
            }
        }
        .frame(maxHeight: .infinity)
    }

    private var pie: some View {
        HStack {
            Text(r.error).foregroundStyle(.red).lineLimit(1)
            Spacer()
            if !tareas.isEmpty { boton("Tareas locales (\(tareas.count))") { r.verLocales = true } }
        }
        .font(.system(size: 10))
    }

    private func boton(_ titulo: String, _ accion: @escaping () -> Void) -> some View {
        Button(action: accion) {
            Text(titulo).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                .padding(.horizontal, 9).frame(height: 20)
                .background(Capsule().fill(.white.opacity(0.16)))
        }
        .buttonStyle(Rebote())
    }
}
