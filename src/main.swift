import AppKit
import SwiftUI
import Combine
import IOKit.pwr_mgt

final class Panel: NSPanel {
    override var canBecomeKey: Bool { true }
}

// Ventanas del bloqueo: nunca toman el teclado (la contraseña es solo del sistema)
final class PanelBloqueo: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

// Acepta el primer clic aunque la ventana no sea la activa
final class VistaClic<V: View>: NSHostingView<V> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

// Coloca una ventana por encima de la pantalla de bloqueo (API privada de macOS)
enum SobreBloqueo {
    typealias Conexion = @convention(c) () -> Int32
    typealias Crear = @convention(c) (Int32, Int32, CFDictionary?) -> Int32
    typealias Nivel = @convention(c) (Int32, Int32, Int32) -> Int32
    typealias Mostrar = @convention(c) (Int32, CFArray) -> Int32
    typealias Agregar = @convention(c) (Int32, Int32, CFArray, Int32) -> Int32

    static var espacio: Int32 = 0

    static func elevar(_ w: NSWindow) -> Bool {
        guard let h = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight", RTLD_NOW),
              let a = dlsym(h, "SLSMainConnectionID"), let b = dlsym(h, "SLSSpaceCreate"),
              let c = dlsym(h, "SLSSpaceSetAbsoluteLevel"), let d = dlsym(h, "SLSShowSpaces"),
              let e = dlsym(h, "SLSSpaceAddWindowsAndRemoveFromSpaces") else { return false }
        let conexion = unsafeBitCast(a, to: Conexion.self)()
        if espacio == 0 {
            espacio = unsafeBitCast(b, to: Crear.self)(conexion, 1, nil)
            _ = unsafeBitCast(c, to: Nivel.self)(conexion, espacio, 400)
            _ = unsafeBitCast(d, to: Mostrar.self)(conexion, [espacio] as CFArray)
        }
        _ = unsafeBitCast(e, to: Agregar.self)(conexion, espacio, [w.windowNumber] as CFArray, 7)
        return true
    }
}

final class App: NSObject, NSApplicationDelegate {
    let estado = Estado()
    let musica = Musica()
    let datos = Datos()
    let recordatorios = Recordatorios()
    let notasApple = NotasApple()
    var notch: Panel!
    var ambiente: Panel?
    var bloqueo: PanelBloqueo?
    var fondoBloqueo: PanelBloqueo?
    var bloqueado = false
    var modoBloqueo = 0
    var vigilaPista: AnyCancellable?
    var vigilaSonando: AnyCancellable?
    // Pantalla encendida con el bloqueo puesto y música sonando
    var despierto: IOPMAssertionID?
    var soltarPendiente: DispatchWorkItem?
    var pantallaDormida = false
    var tamanoBloqueo = CGSize.zero
    var raton: Timer?
    var sinSiesta: NSObjectProtocol?
    let revelador = Revelador()
    var vigilaAviso: AnyCancellable?
    var bloqueaApertura = false    // tras Esc, no reabrir hasta sacar el puntero
    var clics: [Any] = []
    // Apertura intencional: dónde y desde cuándo descansa el puntero, y desde cuándo está fuera
    var reposo: (punto: NSPoint, desde: TimeInterval)?
    var avisadoReposo = false
    var fueraDesde: TimeInterval?

    // Puede no haber ninguna pantalla (tapa cerrada, monitor desconectado)
    var pantalla: NSScreen? { NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.screens.first }

    func applicationDidFinishLaunching(_ n: Notification) {
        recuperarAjustes()
        medir()
        notch = crear(NSRect(x: 0, y: 0, width: 660, height: 320), nivel: .mainMenu + 3)
        notch.contentView = VistaClic(rootView: NotchView(e: estado, m: musica, d: datos, rec: recordatorios, na: notasApple) { [weak self] in self?.verAmbiente() })
        crearMenuEdicion()
        notch.ignoresMouseEvents = true
        // Solo toma el teclado al hacer clic en un campo de texto
        notch.becomesKeyOnlyIfNeeded = true
        ubicar()
        notch.orderFrontRegardless()

        raton = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in self?.seguirRaton() }
        RunLoop.main.add(raton!, forMode: .common)
        vigilarClics()
        sinSiesta = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                                                          reason: "Respuesta inmediata del notch")

        let dn = DistributedNotificationCenter.default()
        dn.addObserver(self, selector: #selector(alBloquear), name: .init("com.apple.screenIsLocked"), object: nil)
        dn.addObserver(self, selector: #selector(alDesbloquear), name: .init("com.apple.screenIsUnlocked"), object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(cambioPantalla), name: NSApplication.didChangeScreenParametersNotification, object: nil)

        // Música que empieza o se detiene con la pantalla ya bloqueada
        vigilaPista = musica.$titulo.combineLatest(musica.$sinPermiso)
            .map { !$0.isEmpty || !$1.isEmpty }.removeDuplicates().dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] hay in
                guard let self, self.bloqueado else { return }
                if hay { self.mostrarBloqueo() } else { self.quitarBloqueo() }
                self.ajustarDespierto()
            }
        vigilarPantallaEncendida()
        vigilaAviso = datos.$aviso.receive(on: RunLoop.main).sink { [weak self] a in
            if !a.isEmpty && self?.raton?.isValid == true { self?.cerrarAmbiente() }
        }
        let espacio = NSWorkspace.shared.notificationCenter
        espacio.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.cerrarAmbiente()
        }
        espacio.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            let otra = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            if otra?.processIdentifier != ProcessInfo.processInfo.processIdentifier { self?.cerrarAmbiente() }
        }
        NotificationCenter.default.addObserver(self, selector: #selector(cambioAjustes), name: UserDefaults.didChangeNotification, object: nil)

        // Mantiene el panel abierto unos segundos para revisarlo
        if CommandLine.arguments.contains("--demo") {
            raton?.invalidate()
            estado.abierto = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 12) { NSApp.terminate(nil) }
        }
        // Para revisar el diseño: --captura carpeta
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--modelos"), i + 1 < args.count {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.capturarModelos(args[i + 1]) }
        }
        if let i = args.firstIndex(of: "--captura"), i + 1 < args.count {
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) { self.capturar(args[i + 1]) }
        }
    }

    func crear(_ marco: NSRect, nivel: NSWindow.Level) -> Panel {
        let p = Panel(contentRect: marco, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = nivel
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.hidesOnDeactivate = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        return p
    }

    func medir() {
        guard let s = pantalla else { return }
        if s.safeAreaInsets.top > 0 {
            estado.altoNotch = s.safeAreaInsets.top
            let izq = s.auxiliaryTopLeftArea?.width ?? 0, der = s.auxiliaryTopRightArea?.width ?? 0
            estado.anchoNotch = izq > 0 && der > 0 ? s.frame.width - izq - der : 190
        } else {
            estado.altoNotch = max(24, s.frame.maxY - s.visibleFrame.maxY)
            estado.anchoNotch = 90
        }
    }

    func ubicar() {
        guard let f = pantalla?.frame else { return }
        notch.setFrameOrigin(NSPoint(x: f.midX - notch.frame.width / 2, y: f.maxY - notch.frame.height))
    }

    @objc func cambioPantalla() {
        medir()
        ubicar()
        guard let f = pantalla?.frame else { return }
        ambiente?.setFrame(f, display: true)
        // Con otro tamaño (o si al bloquear no había pantalla) las vistas del bloqueo se rehacen
        if bloqueado && (musica.hayPista || musica.avisarPermiso) && (bloqueo == nil || f.size != tamanoBloqueo) {
            mostrarBloqueo()
            ajustarDespierto()
        } else {
            ubicarBloqueo()
        }
    }

    // Zona que abre el notch: la forma negra cerrada (notch y sus orejas) con un pequeño margen
    func sobreNotch(_ p: NSPoint) -> Bool {
        guard let f = pantalla?.frame, p.y <= f.maxY + 1 else { return false }
        return abs(p.x - f.midX) <= estado.anchoNotch / 2 + 55 + 8 && f.maxY - p.y <= estado.altoNotch + 8
    }

    // Burbuja de aviso con el notch cerrado: recibe el clic para cerrarse, pero no abre el panel
    func sobreBurbuja(_ p: NSPoint) -> Bool {
        guard !datos.aviso.isEmpty, let f = pantalla?.frame else { return false }
        let dy = f.maxY - p.y
        return abs(p.x - f.midX) <= BurbujaAviso.ancho / 2
            && dy > estado.altoNotch && dy <= estado.altoNotch + BurbujaAviso.alto + 4
    }

    // La forma visible del panel abierto (y la burbuja debajo)
    func sobreForma(_ p: NSPoint) -> Bool {
        guard let f = pantalla?.frame, p.y <= f.maxY + 1 else { return false }
        let cuerpo: [CGFloat] = [166, 182, 182, 140]
        let dx = abs(p.x - f.midX), dy = f.maxY - p.y
        let alto = estado.altoNotch + cuerpo[min(max(estado.pestana, 0), 3)]
        if dx <= 247 && dy <= alto + 2 { return true }
        return !datos.aviso.isEmpty && dx <= BurbujaAviso.ancho / 2 && dy <= alto + BurbujaAviso.alto + 14
    }

    // Zona que lo mantiene abierto: el panel con un pequeño margen (y la burbuja, si hay)
    func sobrePanel(_ p: NSPoint) -> Bool {
        guard let f = pantalla?.frame, p.y <= f.maxY + 1 else { return false }
        let alto = estado.altoNotch + 196 + (datos.aviso.isEmpty ? 0 : BurbujaAviso.alto)
        return abs(p.x - f.midX) <= 260 && f.maxY - p.y <= alto
    }

    // Mientras se escribe en un campo del panel no se cierra aunque el puntero salga
    var escribiendo: Bool {
        notch.isKeyWindow && (notch.firstResponder is NSText || notch.firstResponder is NSDatePicker)
    }

    // Sin menú de Edición no funcionan copiar, pegar, deshacer ni seleccionar todo en los campos
    func crearMenuEdicion() {
        let edicion = NSMenu(title: "Edición")
        edicion.addItem(withTitle: "Deshacer", action: Selector(("undo:")), keyEquivalent: "z")
        edicion.addItem(withTitle: "Rehacer", action: Selector(("redo:")), keyEquivalent: "Z")
        edicion.addItem(withTitle: "Cortar", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edicion.addItem(withTitle: "Copiar", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edicion.addItem(withTitle: "Pegar", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edicion.addItem(withTitle: "Seleccionar todo", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let item = NSMenuItem()
        item.submenu = edicion
        let menu = NSMenu()
        menu.addItem(item)
        NSApp.mainMenu = menu
    }

    func seguirRaton() {
        // No abrir ni cerrar a mitad de un arrastre, bloqueado o con la vista ambiente
        guard NSEvent.pressedMouseButtons == 0, !bloqueado, ambiente == nil else {
            reposo = nil
            fueraDesde = nil
            return
        }
        let p = NSEvent.mouseLocation
        let ahora = ProcessInfo.processInfo.systemUptime

        if estado.abierto {
            let dentro = sobreForma(p)
            if notch.ignoresMouseEvents == dentro { notch.ignoresMouseEvents = !dentro }
            // Un respiro corto para no cerrarse por salirse un instante del borde
            if sobrePanel(p) || escribiendo { fueraDesde = nil }
            else if let t = fueraDesde { if ahora - t >= 0.2 { cerrarNotch() } }
            else { fueraDesde = ahora }
            return
        }

        let encima = sobreNotch(p)
        // Cerrado solo recibe clics con el puntero encima; el resto del tiempo pasan a lo de debajo
        let clicable = encima || sobreBurbuja(p)
        if notch.ignoresMouseEvents == clicable { notch.ignoresMouseEvents = !clicable }
        guard encima else { reposo = nil; bloqueaApertura = false; return }
        guard !bloqueaApertura else { return }
        // Pasar de largo no abre: hay que quedarse un instante dentro de la zona (se puede mover)
        guard let r = reposo else {
            reposo = (p, ahora)
            avisadoReposo = false
            return
        }
        if ahora - r.desde >= 0.12 {
            abrirNotch()
        } else if ahora - r.desde >= 0.05 && !avisadoReposo {
            // Toque suave en el trackpad: se va a abrir
            avisadoReposo = true
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
    }

    // Clic sobre el notch: abre al instante, sin esperar
    func vigilarClics() {
        let abrirSiToca: () -> Bool = { [weak self] in
            guard let self, self.raton?.isValid == true, !self.bloqueado, self.ambiente == nil,
                  !self.estado.abierto, self.sobreNotch(NSEvent.mouseLocation) else { return false }
            self.abrirNotch()
            return true
        }
        // Clics que van a otras apps y clics que caen en la ventana propia
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown, handler: { [weak self] _ in
            if abrirSiToca() { return }
            // Clic fuera del panel (en otra app): se cierra aunque hubiera un campo en edición
            guard let self, self.raton?.isValid == true, self.estado.abierto,
                  !self.sobrePanel(NSEvent.mouseLocation) else { return }
            self.notch.makeFirstResponder(nil)
            self.cerrarNotch()
        }) {
            clics.append(m)
        }
        // Esc cierra el panel mientras se escribe
        if let m = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] e in
            guard let self, e.keyCode == 53, e.window === self.notch, self.estado.abierto else { return e }
            self.notch.makeFirstResponder(nil)
            self.cerrarNotch()
            self.bloqueaApertura = true
            return nil
        }) {
            clics.append(m)
        }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown, handler: { abrirSiToca() ? nil : $0 }) {
            clics.append(m)
        }
    }

    func abrirNotch() {
        reposo = nil
        fueraDesde = nil
        estado.abierto = true
        notch.ignoresMouseEvents = false
    }

    func cerrarNotch() {
        reposo = nil
        fueraDesde = nil
        estado.abierto = false
        notch.ignoresMouseEvents = true
        // Si se estaba escribiendo, se devuelve el teclado a la app de antes
        if notch.isKeyWindow { notch.orderOut(nil); notch.orderFrontRegardless() }
    }

    func verAmbiente() {
        cerrarAmbiente()
        guard let marco = pantalla?.frame else { return }
        cerrarNotch()
        let p = crear(marco, nivel: .screenSaver)
        p.contentView = VistaClic(rootView: PantallaView(m: musica) { [weak self] in self?.cerrarAmbiente() })
        p.makeKeyAndOrderFront(nil)
        ambiente = p
        estado.ambiente = true
    }

    func cerrarAmbiente() { ambiente?.orderOut(nil); ambiente?.contentView = nil; ambiente = nil; estado.ambiente = false }

    @objc func alBloquear() {
        cerrarAmbiente()
        bloqueado = true
        estado.bloqueado = true
        revelador.empezar()
        cerrarNotch()
        if musica.hayPista || musica.avisarPermiso { mostrarBloqueo() }
        ajustarDespierto()
    }

    @objc func alDesbloquear() {
        bloqueado = false
        estado.bloqueado = false
        revelador.parar()
        quitarBloqueo()
        soltarDespierto()
    }

    // MARK: Pantalla encendida
    // Solo frena el apagado por inactividad de la pantalla: no toca el bloqueo ni los ajustes del sistema

    func vigilarPantallaEncendida() {
        vigilaSonando = musica.$sonando.removeDuplicates().dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.ajustarDespierto() }
        let centro = NSWorkspace.shared.notificationCenter
        // Si la pantalla se apaga a propósito no se retiene nada
        centro.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            self?.pantallaDormida = true
            self?.soltarDespierto()
        }
        centro.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.pantallaDormida = false
            self?.ajustarDespierto()
        }
        // Al cerrar el reproductor se suelta sin esperar
        centro.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            let id = (n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            guard id == "com.spotify.client" || id == "com.apple.Music" else { return }
            let otro = id == "com.spotify.client" ? "com.apple.Music" : "com.spotify.client"
            if NSRunningApplication.runningApplications(withBundleIdentifier: otro).isEmpty { self?.soltarDespierto() }
        }
    }

    func ajustarDespierto() {
        guard bloqueado, !pantallaDormida else { soltarDespierto(); return }
        if bloqueo != nil && musica.sonando {
            soltarPendiente?.cancel()
            soltarPendiente = nil
            guard despierto == nil else { return }
            var id = IOPMAssertionID(0)
            let r = IOPMAssertionCreateWithName(kIOPMAssertPreventUserIdleDisplaySleep as CFString,
                                                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                                "Nimbo: música en la pantalla de bloqueo" as CFString, &id)
            if r == kIOReturnSuccess { despierto = id }
        } else if despierto != nil && soltarPendiente == nil {
            // Margen para el cambio de canción
            let w = DispatchWorkItem { [weak self] in self?.soltarDespierto() }
            soltarPendiente = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 30, execute: w)
        }
    }

    func soltarDespierto() {
        soltarPendiente?.cancel()
        soltarPendiente = nil
        if let id = despierto { IOPMAssertionRelease(id) }
        despierto = nil
    }

    func crearBloqueo<V: View>(_ vista: V, nivel: NSWindow.Level) -> PanelBloqueo {
        let p = PanelBloqueo(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = nivel
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.hidesOnDeactivate = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        p.canBecomeVisibleWithoutLogin = true
        let host = VistaClic(rootView: vista)
        host.sizingOptions = []
        p.contentView = host
        return p
    }

    // Contenido: zona central, entre el reloj y la contraseña
    func marcoBloqueo(_ modo: Int) -> NSRect {
        let f = pantalla?.frame ?? .zero
        let t = BloqueoView.ventana(modo: modo, pantalla: f.size)
        let y = f.minY + f.height * BloqueoView.margenInferior - BloqueoView.holguraAbajo
        return NSRect(x: f.midX - t.width / 2, y: y, width: t.width, height: t.height)
    }

    func ubicarBloqueo() {
        // El fondo cubre toda la pantalla; no recibe clics ni teclado
        guard let marco = pantalla?.frame else { return }
        fondoBloqueo?.setFrame(marco, display: true)
        bloqueo?.setFrame(marcoBloqueo(modoBloqueo), display: true)
    }

    func mostrarBloqueo() {
        quitarBloqueo()
        guard let tamano = pantalla?.frame.size else { return }
        tamanoBloqueo = tamano
        modoBloqueo = UserDefaults.standard.integer(forKey: "modoBloqueo")
        let fondo = crearBloqueo(FondoBloqueo(m: musica, revelador: revelador), nivel: .screenSaver)
        fondo.ignoresMouseEvents = true
        let p = crearBloqueo(BloqueoView(m: musica, revelador: revelador), nivel: .screenSaver + 1)
        fondoBloqueo = fondo
        bloqueo = p
        ubicarBloqueo()
        fondo.orderFrontRegardless()
        if !SobreBloqueo.elevar(fondo) { fondo.orderOut(nil); fondoBloqueo = nil }
        p.orderFrontRegardless()
        if !SobreBloqueo.elevar(p) { quitarBloqueo() }
    }

    func quitarBloqueo() {
        bloqueo?.orderOut(nil); bloqueo?.contentView = nil; bloqueo = nil
        fondoBloqueo?.orderOut(nil); fondoBloqueo?.contentView = nil; fondoBloqueo = nil
    }

    // Al cambiar de modo: la ventana crece enseguida y se encoge cuando termina la animación
    @objc func cambioAjustes() {
        DispatchQueue.main.async {
            let nuevo = UserDefaults.standard.integer(forKey: "modoBloqueo")
            guard nuevo != self.modoBloqueo else { return }
            self.modoBloqueo = nuevo
            guard let p = self.bloqueo else { return }
            let destino = self.marcoBloqueo(nuevo)
            p.setFrame(p.frame.union(destino), display: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                guard self.modoBloqueo == nuevo else { return }
                self.bloqueo?.setFrame(destino, display: true)
            }
        }
    }

    // Si una captura anterior se cortó, devuelve los ajustes que había
    func recuperarAjustes() {
        let ud = UserDefaults.standard
        guard let respaldo = ud.dictionary(forKey: "respaldoCaptura") else { return }
        for k in ["letraVisible", "modoBloqueo"] {
            if let v = respaldo[k] { ud.set(v, forKey: k) } else { ud.removeObject(forKey: k) }
        }
        ud.removeObject(forKey: "respaldoCaptura")
    }

    func applicationWillTerminate(_ n: Notification) {
        soltarDespierto()
        recuperarAjustes()
    }

    // Datos inventados para las capturas; en ese modo no se guarda nada
    func ejemplos() {
        datos.tareas = [Tarea(texto: "Repasar subredes", fecha: Date().addingTimeInterval(7200)),
                        Tarea(texto: "Llevar el DNI", hecha: true)]
        datos.nota = "Ideas para la exposición:\n- Docker\n- Máquina virtual"
    }

    // Cómo se vería en otros Mac: escritorio y bloqueo simulados a su tamaño, con datos de ejemplo
    func capturarModelos(_ carpeta: String) {
        try? FileManager.default.createDirectory(atPath: carpeta, withIntermediateDirectories: true)
        let ud = UserDefaults.standard
        let propios = ud.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "") ?? [:]
        ud.set(propios.filter { ["letraVisible", "modoBloqueo"].contains($0.key) }, forKey: "respaldoCaptura")
        raton?.invalidate()
        sinVidrio = true
        musica.ejemplo()
        let modelos: [(String, CGSize, Bool)] = [
            ("air13_2020", CGSize(width: 1440, height: 900), false),
            ("air13_nuevo", CGSize(width: 1470, height: 956), true),
            ("pro14", CGSize(width: 1512, height: 982), true),
            ("air15", CGSize(width: 1710, height: 1112), true),
            ("pro16", CGSize(width: 1728, height: 1117), true)]
        var pasos: [(Double, () -> Void)] = []
        var ventana: Panel?
        for (nombre, tam, notchReal) in modelos {
            for vista in ["cerrado", "abierto", "bloqueo"] {
                pasos.append((0.2, {
                    self.estado.altoNotch = notchReal ? 32 : 24
                    self.estado.anchoNotch = notchReal ? 185 : 90
                    self.estado.pestana = 0
                    self.estado.abierto = vista == "abierto"
                    BloqueoView.pantallaPrueba = tam
                    ud.set(1, forKey: "modoBloqueo")
                    let contenido: AnyView = vista == "bloqueo"
                        ? AnyView(MaquetaBloqueo(m: self.musica, pantalla: tam, modo: 1))
                        : AnyView(ZStack(alignment: .top) {
                            LinearGradient(colors: [.indigo, .teal], startPoint: .topLeading, endPoint: .bottomTrailing)
                            Rectangle().fill(.white.opacity(0.25)).frame(height: self.estado.altoNotch)
                            NotchView(e: self.estado, m: self.musica, d: self.datos, rec: self.recordatorios, na: self.notasApple) {}
                                .frame(width: 660, height: 320)
                        }.frame(width: tam.width, height: tam.height))
                    let v = self.crear(NSRect(origin: .zero, size: tam), nivel: .screenSaver)
                    let host = NSHostingView(rootView: contenido)
                    host.sizingOptions = []
                    v.contentView = host
                    v.setContentSize(tam)
                    v.orderFrontRegardless()
                    ventana = v
                }))
                pasos.append((2.0, {
                    if let h = ventana?.contentView, let r = h.bitmapImageRepForCachingDisplay(in: h.bounds) {
                        h.cacheDisplay(in: h.bounds, to: r)
                        try? r.representation(using: .png, properties: [:])?
                            .write(to: URL(fileURLWithPath: "\(carpeta)/\(nombre)_\(vista).png"))
                    }
                    ventana?.orderOut(nil); ventana = nil
                }))
            }
        }
        func seguir(_ i: Int) {
            guard i < pasos.count else { self.recuperarAjustes(); NSApp.terminate(nil); return }
            DispatchQueue.main.asyncAfter(deadline: .now() + pasos[i].0) { pasos[i].1(); seguir(i + 1) }
        }
        seguir(0)
    }

    // Para revisar el diseño: fotografia cada vista sin tocar la reproducción y deja los ajustes como estaban
    func capturar(_ carpeta: String) {
        func foto(_ v: NSView?, _ nombre: String) {
            guard let v, v.bounds.width > 0, v.bounds.height > 0,
                  let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) else {
                NSLog("NotchCris: no se pudo capturar %@", nombre)
                return
            }
            v.cacheDisplay(in: v.bounds, to: r)
            try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: carpeta + "/" + nombre))
        }
        try? FileManager.default.createDirectory(atPath: carpeta, withIntermediateDirectories: true)
        let ud = UserDefaults.standard
        let propios = ud.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "") ?? [:]
        ud.set(propios.filter { ["letraVisible", "modoBloqueo"].contains($0.key) }, forKey: "respaldoCaptura")
        var pasos: [(Double, () -> Void)] = []
        var ventana: Panel?
        var vista: NSView?
        raton?.invalidate()
        estado.abierto = false
        sinVidrio = true
        pasos.append((1.0, { foto(self.notch.contentView, "notch_cerrado.png"); self.estado.abierto = true }))
        pasos.append((1.5, { foto(self.notch.contentView, "notch.png"); self.ejemplos(); self.estado.pestana = 1 }))
        pasos.append((1.2, { foto(self.notch.contentView, "tareas_local.png")
            self.recordatorios.acceso = .concedido
            self.recordatorios.pendientes = [
                Recordatorio(id: "1", titulo: "Entregar informe de Redes", fecha: Date().addingTimeInterval(3600), conHora: true),
                Recordatorio(id: "2", titulo: "Exposición de servidores", fecha: Date().addingTimeInterval(-90000), conHora: false),
                Recordatorio(id: "3", titulo: "Comprar cable de red", fecha: nil, conHora: false)]
            self.recordatorios.conHora = true
        }))
        pasos.append((1.2, { foto(self.notch.contentView, "tareas_apple.png"); self.estado.pestana = 2 }))
        pasos.append((1.2, { foto(self.notch.contentView, "notas_local.png")
            self.notasApple.muestra(.lista, "Nota de ejemplo\nsegunda línea") }))
        pasos.append((0.8, { foto(self.notch.contentView, "notas_apple.png")
            self.notasApple.muestra(.conflicto, "Nota de ejemplo") }))
        pasos.append((0.8, { foto(self.notch.contentView, "notas_conflicto.png"); self.estado.pestana = 3; self.datos.iniciar(5) }))
        pasos.append((1.2, { foto(self.notch.contentView, "temporizador.png")
            self.datos.aviso = "Pronto: entregar el informe de Redes y Comunicación de Datos antes de las 6" }))
        pasos.append((1.0, { foto(self.notch.contentView, "burbuja_abierto.png"); self.estado.abierto = false }))
        pasos.append((1.5, { foto(self.notch.contentView, "burbuja_cerrado.png"); self.datos.aviso = ""; self.datos.parar(); self.estado.pestana = 0
            ud.set(true, forKey: "letraVisible"); self.verAmbiente() }))
        pasos.append((2.0, { foto(self.ambiente?.contentView, "pantalla_letra.png"); ud.set(false, forKey: "letraVisible") }))
        // Si la vista se cerró mientras tanto (Esc o bloqueo), ese paso se salta sin fallar
        pasos.append((2.0, { foto(self.ambiente?.contentView, "pantalla_caratula.png"); self.cerrarAmbiente() }))
        for modo in 0...2 {
            pasos.append((0.3, {
                ud.set(modo, forKey: "modoBloqueo")
                guard let f = self.pantalla?.frame else { return }
                let v = self.crear(f, nivel: .screenSaver)
                let host = NSHostingView(rootView: MaquetaBloqueo(m: self.musica, pantalla: f.size, modo: modo))
                host.sizingOptions = []
                v.contentView = host
                v.setFrame(f, display: true)
                v.orderFrontRegardless()
                ventana = v; vista = host
            }))
            pasos.append((2.5, { foto(vista, "bloqueo_\(modo).png"); ventana?.orderOut(nil); vista = nil }))
        }
        pasos.append((0.3, {
            let v = self.crear(NSRect(x: 0, y: 0, width: 420, height: 140), nivel: .screenSaver)
            let host = NSHostingView(rootView: AvisoPermiso(app: "Spotify", conBoton: true)
                .frame(width: 420, height: 140).background(.black))
            v.contentView = host
            v.orderFrontRegardless()
            ventana = v; vista = host
        }))
        pasos.append((1.0, { foto(vista, "aviso_permiso.png"); ventana?.orderOut(nil); vista = nil }))
        func seguir(_ i: Int) {
            guard i < pasos.count else {
                self.recuperarAjustes()
                NSApp.terminate(nil)
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + pasos[i].0) { pasos[i].1(); seguir(i + 1) }
        }
        seguir(0)
    }
}

// Simulación de la pantalla de bloqueo para las capturas: reloj y contraseña de mentira en su sitio
private struct MaquetaBloqueo: View {
    @ObservedObject var m: Musica
    var pantalla: CGSize
    var modo: Int
    var body: some View {
        let t = BloqueoView.ventana(modo: modo, pantalla: pantalla)
        ZStack(alignment: .bottom) {
            Color.indigo
            VStack(spacing: 0) {
                Text("mar 29 dic").font(.system(size: 22, weight: .semibold))
                Text("5:57").font(.system(size: 110, weight: .bold, design: .rounded))
                Spacer()
                Circle().fill(.white.opacity(0.8)).frame(width: 52, height: 52)
                Text("Usa Touch ID o ingresa la contraseña").font(.system(size: 12, weight: .semibold)).padding(.top, 10)
                    .padding(.bottom, pantalla.height * 0.05)
            }
            .padding(.top, pantalla.height * 0.07)
            .foregroundStyle(.white)
            FondoBloqueo(m: m)
            BloqueoView(m: m).frame(width: t.width, height: t.height)
                .padding(.bottom, pantalla.height * BloqueoView.margenInferior - BloqueoView.holguraAbajo)
        }
        .frame(width: pantalla.width, height: pantalla.height)
    }
}

let app = NSApplication.shared
let delegado = App()
app.delegate = delegado
app.setActivationPolicy(.accessory)
app.run()
