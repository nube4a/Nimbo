import AppKit
import Combine
import SwiftUI

// Reloj propio: Musica solo da la posicion una vez por segundo, aqui se interpola
private final class RelojPista: ObservableObject {
    @Published var actual = -1
    private var base: Double = 0
    private var desde = Date()
    private var corre = false
    private var salto = Date.distantPast
    private var subs = Set<AnyCancellable>()
    private var timer: Timer?
    private weak var m: Musica?

    deinit { timer?.invalidate() }

    var ahora: Double {
        let p = base + (corre ? Date().timeIntervalSince(desde) : 0)
        let d = m?.duracion ?? 0
        return d > 0 ? min(p, d) : p
    }

    func saltar(_ s: Double) {
        base = s; desde = Date(); salto = Date()
        revisar()
    }

    func conectar(_ m: Musica) {
        guard timer == nil else { return }
        self.m = m
        base = m.posicion; desde = Date(); corre = m.sonando
        m.$sonando.removeDuplicates().sink { [weak self] s in
            guard let self else { return }
            self.base = self.ahora; self.desde = Date(); self.corre = s
        }.store(in: &subs)
        m.$posicion.sink { [weak self] s in
            // Justo tras un salto el reproductor aun puede dar la posicion anterior
            guard let self, Date().timeIntervalSince(self.salto) > 0.9 else { return }
            // Si la diferencia es pequeña se corrige poco a poco para que no tiemble
            let e = self.base + (self.corre ? Date().timeIntervalSince(self.desde) : 0)
            let dif = s - e
            if abs(dif) > 1.2 { self.base = s; self.desde = Date() }
            else if self.corre { self.base = e + dif * 0.1; self.desde = Date() }
        }.store(in: &subs)
        let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in self?.revisar() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        revisar()
    }

    private func revisar() {
        guard let m else { return }
        let p = ahora + 0.3
        let i = m.letra.lastIndex { $0.t <= p } ?? -1
        if i != actual { actual = i }
    }
}

// Estado de la interfaz (arrastres y desplazamiento manual)
private final class EstadoPantalla: ObservableObject {
    @Published var volumen: Double?
    @Published var avance: Double?
    @Published var explorando = false
    var ultimoVolumen = Date.distantPast
    private var volver: DispatchWorkItem?

    func explorar(_ activo: Bool) {
        volver?.cancel()
        if activo { explorando = true; return }
        guard explorando else { return }
        let w = DispatchWorkItem { [weak self] in self?.explorando = false }
        volver = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: w)
    }
}

// Ilumina la linea actual letra por letra, de izquierda a derecha
private struct Barrido: TextRenderer {
    var progreso: Double

    func draw(layout: Text.Layout, in ctx: inout GraphicsContext) {
        var total = 0
        for linea in layout { for tramo in linea { total += tramo.count } }
        let avance = progreso * Double(total)
        var i = 0
        for linea in layout {
            for tramo in linea {
                for glifo in tramo {
                    var c = ctx
                    c.opacity = 0.45 + 0.55 * max(0, min(1, avance - Double(i)))
                    c.draw(glifo)
                    i += 1
                }
            }
        }
    }
}

// Letra sincronizada. Es Equatable para que la posicion (5 veces por segundo) no la vuelva a calcular
private struct LetraPantalla: View, Equatable {
    let m: Musica
    @ObservedObject var reloj: RelojPista
    @ObservedObject var ui: EstadoPantalla
    let lineas: [Linea]
    let pista: String
    let sonando: Bool
    let duracion: Double
    let tam: CGSize

    static func == (a: LetraPantalla, b: LetraPantalla) -> Bool {
        a.pista == b.pista && a.sonando == b.sonando && a.duracion == b.duracion && a.tam == b.tam
            && a.lineas.map(\.t) == b.lineas.map(\.t) && a.lineas.first?.texto == b.lineas.first?.texto
    }

    var body: some View {
        let fuente = max(22, min(tam.width / 16.5, tam.height * 0.046))
        return ScrollViewReader { rollo in
            let centrar = {
                withAnimation(.spring(response: 0.7, dampingFraction: 0.9)) {
                    rollo.scrollTo(max(0, reloj.actual), anchor: UnitPoint(x: 0, y: 0.45))
                }
            }
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: fuente * 0.7) {
                    Color.clear.frame(height: tam.height * 0.4)
                    ForEach(lineas) { l in
                        renglon(l, fuente: fuente).id(l.id)
                    }
                    Color.clear.frame(height: tam.height * 0.55)
                }
            }
            .onScrollPhaseChange { _, fase in
                if fase == .interacting { ui.explorar(true) }
                else if fase == .idle { ui.explorar(false) }
            }
            .mask {
                LinearGradient(stops: [
                    .init(color: .clear, location: 0.04),
                    .init(color: .black, location: 0.22),
                    .init(color: .black, location: 0.82),
                    .init(color: .clear, location: 1),
                ], startPoint: .top, endPoint: .bottom)
            }
            .onAppear { DispatchQueue.main.async { centrar() } }
            .onChange(of: reloj.actual) { _, _ in if !ui.explorando { centrar() } }
            .onChange(of: ui.explorando) { _, explorando in if !explorando { centrar() } }
        }
    }

    private func texto(_ l: Linea, fuente: CGFloat) -> some View {
        Text(l.texto)
            .font(.system(size: fuente, weight: .bold))
            .foregroundStyle(.white)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func renglon(_ l: Linea, fuente: CGFloat) -> some View {
        let actual = l.id == reloj.actual
        let lejos = abs(l.id - max(0, reloj.actual))
        // Desenfoque en pocos escalones y solo cerca: las lineas fuera de vista no gastan GPU
        let borroso: CGFloat = actual || ui.explorando || lejos > 8 ? 0 : (lejos <= 1 ? 1.8 : 3.5)
        let siguiente = l.id + 1 < lineas.count ? lineas[l.id + 1].t : max(duracion, l.t + 5)
        // Duracion estimada del canto: segun el largo de la linea, sin pasar de la siguiente
        let canto = max(0.4, min(siguiente - l.t - 0.15, Double(l.texto.count) * 0.085 + 0.8))
        return Button {
            // En centesimas y con division: conserva decimales sin depender de la coma decimal
            m.orden("set player position to (\(Int((l.t * 100).rounded(.up))) / 100)")
            reloj.saltar(l.t)
            ui.explorando = false
        } label: {
            // El texto fijo define el alto; la animacion va encima y no puede encimar lineas
            texto(l, fuente: fuente)
                .opacity(actual ? 0 : 1)
                .overlay(alignment: .topLeading) {
                    if actual {
                        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !sonando)) { _ in
                            texto(l, fuente: fuente)
                                .textRenderer(Barrido(progreso: max(0, min(1, (reloj.ahora - l.t) / canto))))
                        }
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(actual ? 1 : (ui.explorando ? 0.5 : max(0.2, 0.42 - Double(lejos) * 0.04)))
        .blur(radius: borroso)
        .animation(.easeInOut(duration: 0.4), value: reloj.actual)
        .animation(.easeInOut(duration: 0.3), value: ui.explorando)
    }
}

// Vidrio liquido que responde al puntero en las pastillas, con filo de luz
private extension View {
    @ViewBuilder func cristalPastilla() -> some View {
        if #available(macOS 26.0, *), !sinVidrio {
            self.glassEffect(.regular.interactive(), in: Capsule())
        } else {
            self.vidrio(Capsule())
        }
    }

    func pastilla() -> some View {
        cristalPastilla()
            .overlay(Capsule().strokeBorder(LinearGradient(colors: [.white.opacity(0.4), .white.opacity(0.04), .white.opacity(0.18)],
                                                           startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.8)
                .allowsHitTesting(false))
    }
}

// Esc en un panel sin bordes: se atiende la tecla directamente, solo si es de esta ventana
private struct TeclaEsc: NSViewRepresentable {
    var accion: () -> Void

    final class Vista: NSView {
        var accion: () -> Void = {}
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            quitar()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
                guard let self, e.keyCode == 53, e.window === self.window else { return e }
                self.accion()
                return nil
            }
        }

        private func quitar() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
    }

    func makeNSView(context: Context) -> Vista { Vista() }
    func updateNSView(_ v: Vista, context: Context) { v.accion = accion }
}

// Pantalla completa (Letra / Caratula)
struct PantallaView: View {
    @ObservedObject var m: Musica
    var cerrar: () -> Void
    @AppStorage("letraVisible") private var letraVisible = true
    @StateObject private var reloj = RelojPista()
    @StateObject private var ui = EstadoPantalla()
    @Namespace private var espacio

    // Alto de la muesca: esa franja queda en negro y los controles van debajo
    private var muesca: CGFloat {
        NSScreen.screens.first { $0.safeAreaInsets.top > 0 }?.safeAreaInsets.top ?? 0
    }

    var body: some View {
        GeometryReader { g in
            let w = g.size.width
            let franja = muesca
            let h = g.size.height - franja
            let lado = max(180, min(w * 0.28, h * 0.46))
            let conLetra = letraVisible && !m.letra.isEmpty && m.hayPista

            VStack(spacing: 0) {
                Color.black.frame(height: franja)
                ZStack {
                    Fondo(m: m)
                        .frame(width: w, height: h)
                        .allowsHitTesting(false)

                    if m.hayPista {
                        // El contenedor queda fijo: solo la tarjeta de la letra entra y sale por la derecha
                        ZStack {
                            if conLetra {
                                LetraPantalla(m: m, reloj: reloj, ui: ui, lineas: m.letra,
                                          pista: m.titulo + m.artista, sonando: m.sonando,
                                          duracion: m.duracion, tam: CGSize(width: w * 0.45, height: h))
                                .equatable()
                                .id(m.titulo + m.artista)
                                .transition(.ficha(entra: w * 0.1, sale: w * 0.1, giro: 5, escala: 0.9))
                            }
                        }
                        .frame(width: w * 0.45, height: h)
                        .position(x: w * 0.735, y: h / 2)

                        // Al cambiar de modo (no al llegar la letra) la columna se cambia como una tarjeta
                        ZStack {
                            columna(lado: lado)
                                .id(letraVisible)
                                .transition(.tarjeta)
                        }
                        .frame(width: lado)
                        .position(x: conLetra ? w * 0.25 : w * 0.5, y: h * 0.505)
                    } else {
                        Text("Pon una canción para verla aquí")
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(.white.opacity(0.55))
                    }

                    VStack {
                        HStack {
                            botonCerrar
                            Spacer()
                            volumen
                        }
                        Spacer()
                        HStack {
                            Spacer()
                            selectorModo
                        }
                    }
                    .padding(8)
                }
                .frame(width: w, height: h)
                .clipped()
            }
            .animation(.spring(response: 0.65, dampingFraction: 0.86), value: conLetra)
            .animation(.spring(response: 0.65, dampingFraction: 0.86), value: letraVisible)
        }
        .ignoresSafeArea()
        .background { TeclaEsc(accion: cerrar) }
        .environment(\.colorScheme, .dark)
        .focusEffectDisabled()
        .onAppear { reloj.conectar(m) }
    }

    // MARK: - Columna del reproductor

    private func columna(lado: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            portada(lado: lado)

            VStack(alignment: .leading, spacing: 1) {
                Text(m.titulo).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white.opacity(0.92))
                Text(m.album.isEmpty ? m.artista : "\(m.artista) — \(m.album)")
                    .font(.system(size: 14)).foregroundStyle(.white.opacity(0.55))
            }
            .lineLimit(1)
            .padding(.top, 24)

            progreso.padding(.top, 20)
            controles.padding(.top, 14)
        }
    }

    private func portada(lado: CGFloat) -> some View {
        let forma = RoundedRectangle(cornerRadius: max(6, lado * 0.02), style: .continuous)
        let img = m.caratula
        let id = img.map(ObjectIdentifier.init)
        return ZStack {
            ZStack {
                if let img {
                    Image(nsImage: img).resizable().scaledToFill()
                } else {
                    Color.white.opacity(0.08)
                    Image(systemName: "music.note").font(.system(size: lado * 0.3)).foregroundStyle(.white.opacity(0.4))
                }
            }
            .frame(width: lado, height: lado)
            .clipShape(forma)
            .overlay(forma.strokeBorder(LinearGradient(colors: [.white.opacity(0.35), .white.opacity(0.03), .white.opacity(0.12)],
                                                       startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1))
            .id(id)
            .transition(.tarjeta)
        }
        .frame(width: lado, height: lado)
        .animation(.spring(response: 0.6, dampingFraction: 0.82), value: id)
        .shadow(color: .black.opacity(0.45), radius: 30, y: 16)
        .scaleEffect(m.sonando ? 1 : 0.86)
        .animation(.spring(response: 0.5, dampingFraction: 0.68), value: m.sonando)
    }

    private var progreso: some View {
        TimelineView(.periodic(from: .now, by: 0.2)) { _ in
            let d = max(1, m.duracion)
            let p = ui.avance.map { $0 * d } ?? min(d, max(0, reloj.ahora))
            VStack(spacing: 5) {
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Rectangle().fill(.white.opacity(0.2))
                        Rectangle().fill(.white.opacity(0.6)).frame(width: g.size.width * p / d)
                    }
                    .frame(height: ui.avance == nil ? 6 : 10)
                    .clipShape(Capsule())
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { v in ui.avance = max(0, min(1, v.location.x / g.size.width)) }
                        .onEnded { v in
                            guard m.duracion > 0 else { ui.avance = nil; return }
                            let s = Int(max(0, min(1, v.location.x / g.size.width)) * m.duracion)
                            m.orden("set player position to \(s)")
                            reloj.saltar(Double(s))
                            ui.avance = nil
                        })
                }
                .frame(height: 12)
                HStack {
                    Text(minutos(p))
                    Spacer()
                    Text("−" + minutos(max(0, m.duracion - p)))
                }
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(.white.opacity(0.45))
            }
        }
    }

    private var controles: some View {
        HStack(spacing: 0) {
            boton("shuffle", 16, activo: m.aleatorio, ayuda: "Aleatorio") { m.alternarAleatorio() }
            Spacer()
            boton("backward.fill", 24, ayuda: "Anterior") { m.orden("previous track") }
            Spacer()
            boton(m.sonando ? "pause.fill" : "play.fill", 36, ayuda: m.sonando ? "Pausar" : "Reproducir") { m.orden("playpause") }
            Spacer()
            boton("forward.fill", 24, ayuda: "Siguiente") { m.orden("next track") }
            Spacer()
            boton(m.repetirUna ? "repeat.1" : "repeat", 16, activo: m.repetir, ayuda: "Repetir") { m.alternarRepetir() }
        }
    }

    private func boton(_ icono: String, _ t: CGFloat, activo: Bool? = nil, ayuda: String, _ accion: @escaping () -> Void) -> some View {
        Button(action: accion) {
            Image(systemName: icono)
                .font(.system(size: t, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(.white.opacity(activo == false ? 0.55 : 0.88))
                .frame(width: 46, height: 42)
                .background {
                    if activo == true { RoundedRectangle(cornerRadius: 8).fill(.white.opacity(0.18)).padding(5) }
                }
        }
        .buttonStyle(Rebote())
        .help(ayuda)
    }

    // MARK: - Pastillas de vidrio

    private var botonCerrar: some View {
        Button(action: cerrar) {
            Image(systemName: "xmark")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 30)
        }
        .buttonStyle(Rebote())
        .pastilla()
        .help("Cerrar (Esc)")
    }

    private var volumen: some View {
        let v = max(0, min(100, ui.volumen ?? m.volumen))
        return HStack(spacing: 10) {
            GeometryReader { g in
                let perilla: CGFloat = 20
                let x = (g.size.width - perilla) * v / 100
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.22)).frame(height: 5)
                    Capsule().fill(.white.opacity(0.85)).frame(width: x + perilla / 2, height: 5)
                    Capsule().fill(.white).frame(width: perilla, height: 11).offset(x: x)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { d in
                        let n = max(0, min(100, (d.location.x - perilla / 2) / (g.size.width - perilla) * 100))
                        ui.volumen = n
                        // No mandar una orden por cada pixel
                        if Date().timeIntervalSince(ui.ultimoVolumen) > 0.12 {
                            ui.ultimoVolumen = Date()
                            m.ponerVolumen(n)
                        }
                    }
                    .onEnded { _ in
                        if let n = ui.volumen { m.ponerVolumen(n) }
                        ui.volumen = nil
                    })
            }
            .frame(width: 110, height: 30)
            Image(systemName: v == 0 ? "speaker.slash.fill" : v < 34 ? "speaker.wave.1.fill" : v < 67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 24, alignment: .leading)
        }
        .padding(.horizontal, 12)
        .pastilla()
    }

    private var selectorModo: some View {
        HStack(spacing: 4) {
            opcion("quote.bubble.fill", conLetra: true, ayuda: m.letra.isEmpty ? "Letra (no hay para esta canción)" : "Letra")
            opcion("photo.fill", conLetra: false, ayuda: "Solo carátula")
        }
        .padding(3)
        .pastilla()
    }

    private func opcion(_ icono: String, conLetra: Bool, ayuda: String) -> some View {
        let elegido = letraVisible == conLetra
        return Button {
            withAnimation(.spring(response: 0.65, dampingFraction: 0.86)) { letraVisible = conLetra }
        } label: {
            Image(systemName: icono)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(elegido ? Color.black.opacity(0.75) : .white.opacity(0.85))
                .frame(width: 28, height: 26)
                .background {
                    if elegido { Capsule().fill(.white.opacity(0.85)).matchedGeometryEffect(id: "modoPantalla", in: espacio) }
                }
        }
        .buttonStyle(Rebote())
        .help(ayuda)
    }
}
