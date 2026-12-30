import AppKit
import Combine
import SwiftUI

// Pantalla de bloqueo. Modos (@AppStorage "modoBloqueo"): 0 mini, 1 caratula + letra, 2 caratula.
// Modos grandes: contenido pegado arriba (debajo del reloj). Mini: pegado abajo.
// Todas las ventanas comparten el borde inferior, así al cambiar de tamaño nada salta.
struct BloqueoView: View {
    @ObservedObject var m: Musica
    @AppStorage("modoBloqueo") private var modo = 0
    @StateObject private var baraja: Baraja

    init(m: Musica, revelador: Revelador = Revelador()) {
        self.m = m
        self.revelador = revelador
        _baraja = StateObject(wrappedValue: Baraja(m))
    }

    // Aire alrededor del contenido dentro de la ventana, para que las tarjetas no salgan cortadas.
    // Es transparente, así que los clics lo atraviesan.
    static let holguraLados: CGFloat = 220
    static let holguraArriba: CGFloat = 60
    static let holguraAbajo: CGFloat = 70

    // Zona de la ventana: deja libres el reloj (parte superior) y la contraseña (20 % inferior)
    static let margenInferior: CGFloat = 0.145
    static let altoZona: CGFloat = 0.545
    // El mini se queda donde estaba, por encima de la foto y la contraseña
    static let subidaMini: CGFloat = 0.055

    // Alto reservado bajo la carátula para el reproductor grande y su separación
    private static let altoReproductor: CGFloat = 206
    static let anchoMini: CGFloat = 360

    // Carátula: lo más grande posible sin que el reproductor se salga de la zona
    static func lado(_ p: CGSize) -> CGFloat {
        min(p.height * 0.38, p.width * 0.30, p.height * altoZona - altoReproductor)
    }
    static func anchoColumna(_ p: CGSize) -> CGFloat { max(340, lado(p)) }
    static func separacion(_ p: CGSize) -> CGFloat { p.width * 0.04 }
    static func anchoLetra(_ p: CGSize) -> CGFloat { min(820, p.width * 0.42) }

    static func tamano(modo: Int, pantalla: CGSize) -> CGSize {
        let c = anchoColumna(pantalla), alto = pantalla.height * altoZona
        switch modo {
        case 1: return CGSize(width: min(pantalla.width, c + separacion(pantalla) + anchoLetra(pantalla) + 60), height: alto)
        case 2: return CGSize(width: c + 100, height: alto)
        default: return CGSize(width: anchoMini, height: 208 + pantalla.height * subidaMini)
        }
    }

    static func ventana(modo: Int, pantalla: CGSize) -> CGSize {
        let t = tamano(modo: modo, pantalla: pantalla)
        return CGSize(width: min(pantalla.width, t.width + holguraLados * 2),
                      height: t.height + holguraArriba + holguraAbajo)
    }

    static var pantallaPrueba: CGSize?     // capturas de otros modelos de Mac

    private var pantalla: CGSize {
        if let p = Self.pantallaPrueba { return p }
        let s = NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.screens.first
        return s?.frame.size ?? CGSize(width: 1512, height: 982)
    }

    private static let resorte = Animation.spring(response: 0.55, dampingFraction: 0.82)

    private func cambiarModo() {
        // Con la contraseña destapada, el botón vuelve a la vista grande sin cambiar de modo
        if revelador.visible && modo != 0 && !m.avisarPermiso { revelador.ocultar(); return }
        withAnimation(Self.resorte) { modo = (modo + 1) % 3 }
    }

    // Uno solo para la tarjeta y el fondo: lo crea la app
    @ObservedObject var revelador: Revelador

    var body: some View {
        // Cada modo es una tarjeta distinta: la anterior sale mientras entra la nueva
        let visto = revelador.visible && !m.avisarPermiso ? 0 : modo
        return ZStack {
            tarjeta(visto)
                .id(visto)
                .transition(.tarjeta)
        }
        .animation(Self.resorte, value: visto)
        .padding(.top, Self.holguraArriba)
        .padding(.bottom, Self.holguraAbajo)
        .environment(\.colorScheme, .dark)
        .focusEffectDisabled()
    }

    private func tarjeta(_ modo: Int) -> some View {
        let p = pantalla
        let lado = Self.lado(p)
        let grande = modo == 1 || modo == 2
        return HStack(alignment: .top, spacing: Self.separacion(p)) {
            if m.avisarPermiso {
                AvisoPermiso(app: m.sinPermiso, conBoton: false)
                    .padding(.vertical, 18)
                    .frame(width: Self.anchoMini)
                    .modifier(VidrioBloqueo(forma: RoundedRectangle(cornerRadius: 26, style: .continuous), tinte: m.color))
            } else if m.hayPista {
                VStack(spacing: 14) {
                    if grande {
                        caratula(lado)
                    }
                    reproductor(ancho: grande ? Self.anchoColumna(p) : Self.anchoMini, grande: grande)
                }
                if modo == 1 && !m.letra.isEmpty {
                    LetraBloqueo(m: m, ancho: Self.anchoLetra(p), alto: p.height * Self.altoZona,
                                 fuente: min(46, max(34, p.height * 0.037)))
                        .id(m.titulo + m.artista)
                        .transition(.opacity)
                }
            }
        }
        .padding(.bottom, grande ? 0 : 8 + pantalla.height * Self.subidaMini)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: grande && !m.avisarPermiso ? .top : .bottom)
        .animation(.spring(response: 0.5, dampingFraction: 0.85), value: m.letra.isEmpty)
    }

    private func caratula(_ lado: CGFloat) -> some View {
        let forma = RoundedRectangle(cornerRadius: max(12, lado * 0.055), style: .continuous)
        let identidad = baraja.imagen.map { ObjectIdentifier($0) }
        return Button(action: cambiarModo) {
            // Al cambiar de canción, la carátula nueva entra como otra tarjeta
            ZStack {
                ZStack {
                    if let img = baraja.imagen {
                        Image(nsImage: img).resizable().scaledToFill()
                    } else {
                        Portada(m: m, lado: lado, radio: max(12, lado * 0.055))
                    }
                }
                .frame(width: lado, height: lado)
                .background(m.color.opacity(0.35))
                .clipShape(forma)
                .overlay(forma.strokeBorder(.white.opacity(0.18), lineWidth: 1))
                .shadow(color: .black.opacity(0.45), radius: min(28, lado * 0.14), y: min(12, lado * 0.07))
                .id(identidad)
                .transition(.tarjeta)
            }
            .frame(width: lado, height: lado)
            .contentShape(forma)
            .animation(Self.resorte, value: identidad)
        }
        .buttonStyle(.plain)
        .scaleEffect(m.sonando ? 1 : 0.92)
        .animation(.spring(response: 0.5, dampingFraction: 0.7), value: m.sonando)
    }

    private func reproductor(ancho: CGFloat, grande: Bool) -> some View {
        let forma = RoundedRectangle(cornerRadius: grande ? 30 : 26, style: .continuous)
        return VStack(spacing: grande ? 10 : 8) {
            if grande {
                titulos(17, 14, alineado: .center)
                    .padding(.horizontal, 24)
            } else {
                // Mini: miniatura de la carátula junto al título (Música y Spotify)
                HStack(spacing: 12) {
                    caratula(60)
                    titulos(16, 13, alineado: .leading)
                    botonModo("arrow.up.left.and.arrow.down.right")
                }
                .frame(height: 60)
            }
            progreso
            HStack(spacing: 0) {
                boton("shuffle", 13, activo: m.aleatorio) { m.alternarAleatorio() }
                Spacer()
                boton("backward.fill", grande ? 20 : 18) { m.orden("previous track") }
                Spacer()
                botonPlay(grande ? 46 : 40)
                Spacer()
                boton("forward.fill", grande ? 20 : 18) { m.orden("next track") }
                Spacer()
                boton(m.repetirUna ? "repeat.1" : "repeat", 13, activo: m.repetir) { m.alternarRepetir() }
            }
            volumen
        }
        .foregroundStyle(.white)
        .padding(.horizontal, grande ? 20 : 16)
        .padding(.vertical, grande ? 16 : 14)
        .frame(width: ancho)
        .modifier(VidrioBloqueo(forma: forma, tinte: m.color))
        .overlay(forma.strokeBorder(LinearGradient(stops: [.init(color: .white.opacity(0.55), location: 0),
                                                           .init(color: .white.opacity(0.08), location: 0.45),
                                                           .init(color: .white.opacity(0.28), location: 1)],
                                                   startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
            .allowsHitTesting(false))
        .overlay(alignment: .topTrailing) {
            if grande {
                botonModo("rectangle.on.rectangle").padding(8)
            }
        }
        .animation(.easeInOut(duration: 0.6), value: m.color)
    }

    private func titulos(_ grandeT: CGFloat, _ chicoT: CGFloat, alineado: Alignment) -> some View {
        VStack(alignment: alineado == .leading ? .leading : .center, spacing: 2) {
            Text(m.titulo).font(.system(size: grandeT, weight: .bold))
            Text(m.artista).font(.system(size: chicoT, weight: .medium)).foregroundStyle(.white.opacity(0.72))
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: alineado)
        .shadow(color: .black.opacity(0.3), radius: 3, y: 1)
    }

    private func botonModo(_ icono: String) -> some View {
        Button(action: cambiarModo) {
            Image(systemName: icono)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.white.opacity(0.65))
                .frame(width: 26, height: 26)
                .background(.white.opacity(0.12), in: Circle())
        }
        .buttonStyle(Rebote())
    }

    private var progreso: some View {
        HStack(spacing: 8) {
            Text(minutos(m.posicion))
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.22))
                    Capsule().fill(.white.opacity(0.92))
                        .frame(width: max(6, g.size.width * min(1, m.posicion / max(1, m.duracion))))
                }
                .frame(height: 6)
                .frame(maxHeight: .infinity)
                .overlay(Arrastre(suelta: { x in
                    let s = Int(max(0, min(1, x / max(1, g.size.width))) * m.duracion)
                    m.orden("set player position to \(s)")
                }))
            }
            .frame(height: 16)
            Text(minutos(m.duracion))
        }
        .font(.system(size: 11, weight: .semibold).monospacedDigit())
        .foregroundStyle(.white.opacity(0.7))
    }

    // Volumen de la Mac: clic o arrastre; los altavoces bajan o suben de 10 en 10
    private var volumen: some View {
        let v = CGFloat(min(100, max(0, m.volumen)))
        return HStack(spacing: 8) {
            altavoz(v == 0 ? "speaker.slash.fill" : "speaker.fill") { m.ponerVolumen(m.volumen - 10) }
            GeometryReader { g in
                let perilla: CGFloat = 20
                let recorrido = max(1, g.size.width - perilla)
                let x = recorrido * v / 100
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.22)).frame(height: 6)
                    Capsule().fill(.white.opacity(0.92)).frame(width: x + perilla / 2, height: 6)
                    Capsule().fill(.white).frame(width: perilla, height: 13)
                        .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
                        .offset(x: x)
                }
                .frame(maxHeight: .infinity)
                .overlay(Arrastre(cambia: { px in
                    m.ponerVolumen(Double((px - perilla / 2) / recorrido) * 100)
                }))
            }
            .frame(height: 24)
            altavoz("speaker.wave.3.fill") { m.ponerVolumen(m.volumen + 10) }
        }
    }

    private func altavoz(_ icono: String, _ accion: @escaping () -> Void) -> some View {
        Button(action: accion) {
            Image(systemName: icono).font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(0.8))
                .frame(width: 26, height: 24)
        }
        .buttonStyle(Rebote())
    }

    private func botonPlay(_ d: CGFloat) -> some View {
        Button { m.orden("playpause") } label: {
            Image(systemName: m.sonando ? "pause.fill" : "play.fill")
                .font(.system(size: d * 0.48, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: d, height: d)
                .background(.white.opacity(0.18), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(Rebote())
    }

    private func boton(_ icono: String, _ t: CGFloat, activo: Bool? = nil, _ accion: @escaping () -> Void) -> some View {
        Button(action: accion) {
            Image(systemName: icono)
                .font(.system(size: t, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(.white.opacity(activo == false ? 0.45 : 1))
                .frame(width: 40, height: 32)
                .background {
                    if activo == true { RoundedRectangle(cornerRadius: 9, style: .continuous).fill(.white.opacity(0.2)) }
                }
        }
        .buttonStyle(Rebote())
    }
}

// Clic y arrastre con AppKit: responde al primer clic en una ventana que nunca es la activa.
// Entrega la posición horizontal dentro del control.
private struct Arrastre: NSViewRepresentable {
    var cambia: (CGFloat) -> Void = { _ in }
    var suelta: (CGFloat) -> Void = { _ in }

    func makeNSView(context: Context) -> Vista { Vista() }
    func updateNSView(_ v: Vista, context: Context) { v.cambia = cambia; v.suelta = suelta }

    final class Vista: NSView {
        var cambia: ((CGFloat) -> Void)?
        var suelta: ((CGFloat) -> Void)?
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }
        override func mouseDown(with e: NSEvent) { cambia?(x(e)) }
        override func mouseDragged(with e: NSEvent) { cambia?(x(e)) }
        override func mouseUp(with e: NSEvent) { suelta?(x(e)) }
        private func x(_ e: NSEvent) -> CGFloat { convert(e.locationInWindow, from: nil).x }
    }
}

// Carátula que se está mostrando. Al cambiar de canción el modelo la vacía un momento mientras
// busca la nueva: se conserva la anterior para que haya un solo cambio de tarjeta.
private final class Baraja: ObservableObject {
    @Published var imagen: NSImage?
    private var escucha: AnyCancellable?
    private var vaciado: DispatchWorkItem?

    init(_ m: Musica) {
        imagen = m.caratula
        escucha = m.$caratula.sink { [weak self] nueva in
            guard let self else { return }
            self.vaciado?.cancel()
            if let nueva {
                if nueva !== self.imagen { self.imagen = nueva }
            } else if self.imagen != nil {
                // Si de verdad no hay carátula, se pasa a la portada genérica
                let w = DispatchWorkItem { [weak self] in self?.imagen = nil }
                self.vaciado = w
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: w)
            }
        }
    }
}

// Liquid Glass teñido con el color del álbum
private struct VidrioBloqueo<S: Shape>: ViewModifier {
    var forma: S
    var tinte: Color

    private var velo: LinearGradient {
        LinearGradient(colors: [tinte.opacity(0.32), tinte.opacity(0.12)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    @ViewBuilder func body(content: Content) -> some View {
        if sinVidrio {
            content.background(velo, in: forma).background(.black.opacity(0.22), in: forma)
        } else if #available(macOS 26.0, *) {
            content.background(velo, in: forma)
                .glassEffect(.regular.tint(tinte.opacity(0.25)), in: forma)
        } else {
            content.background(velo, in: forma).background(.ultraThinMaterial, in: forma)
        }
    }
}

// Letra en filas fijas: nunca se insertan ni se quitan líneas, solo se desplaza la lista
private struct LetraBloqueo: View {
    @ObservedObject var m: Musica
    var ancho: CGFloat
    var alto: CGFloat
    var fuente: CGFloat

    var body: some View {
        let actual = m.lineaActual
        ScrollViewReader { lector in
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: fuente * 0.8) {
                    ForEach(m.letra) { l in
                        Text(l.texto.isEmpty ? "♪" : l.texto)
                            .font(.system(size: fuente, weight: .bold))
                            .foregroundStyle(.white.opacity(l.id == actual ? 1 : 0.34))
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(width: ancho * 0.94, alignment: .leading)
                            .scaleEffect(l.id == actual ? 1 : 0.94, anchor: .leading)
                            .blur(radius: l.id == actual ? 0 : 0.8)
                            .frame(width: ancho, alignment: .leading)
                            .id(l.id)
                    }
                }
                // Espacio para que la primera y la última línea lleguen a su sitio
                .padding(.top, alto * 0.3)
                .padding(.bottom, alto * 0.7)
            }
            .scrollIndicators(.never)
            .scrollDisabled(true)
            .onAppear { ir(lector, actual) }
            .onChange(of: actual) { _, nueva in
                withAnimation(.spring(response: 0.6, dampingFraction: 0.9)) { ir(lector, nueva) }
            }
        }
        .frame(width: ancho, height: alto)
        .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.16),
                                     .init(color: .black, location: 0.7), .init(color: .clear, location: 1)],
                             startPoint: .top, endPoint: .bottom))
        .animation(.easeInOut(duration: 0.3), value: actual)
        .allowsHitTesting(false)
    }

    private func ir(_ lector: ScrollViewProxy, _ linea: Int) {
        // Antes del primer verso (-1) se muestra el principio
        guard let destino = m.letra.first(where: { $0.id == linea })?.id ?? m.letra.first?.id else { return }
        lector.scrollTo(destino, anchor: UnitPoint(x: 0, y: 0.3))
    }
}

// Decide cuándo destapar la contraseña del sistema: tras pulsar una tecla o hacer clic abajo.
// Solo mira hace cuánto hubo un evento (nunca qué tecla), sin permisos ni tomar el teclado.
final class Revelador: ObservableObject {
    @Published var visible = false
    private var timer: Timer?
    private var inicio = Date()
    private var ultimoClic = Date.distantPast
    private static let duracion: TimeInterval = 10

    func empezar() {
        parar()
        inicio = Date()
        ultimoClic = .distantPast
        visible = false
        let t = Timer(timeInterval: 0.15, repeats: true) { [weak self] t in
            guard let self else { t.invalidate(); return }
            self.revisar()
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func parar() { timer?.invalidate(); timer = nil }

    func ocultar() {
        inicio = Date()
        ultimoClic = .distantPast
        visible = false
    }

    deinit { timer?.invalidate() }

    private func hace(_ tipo: CGEventType) -> TimeInterval {
        min(CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: tipo),
            CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: tipo))
    }

    private func revisar() {
        let abierto = Date().timeIntervalSince(inicio)
        // Lo pulsado antes de aparecer (p. ej. el atajo para bloquear) no cuenta
        let tecla = hace(.keyDown)
        let porTecla = tecla < Self.duracion && tecla < abierto - 0.3

        let clic = hace(.leftMouseDown)
        if clic < 0.4 && clic < abierto - 0.3,
           let f = (NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.screens.first)?.frame {
            let p = NSEvent.mouseLocation
            if visible || (p.x >= f.minX && p.x <= f.maxX && p.y >= f.minY && p.y <= f.minY + f.height * 0.13) {
                ultimoClic = Date()
            }
        }
        // Arrastrar el volumen o la barra mantiene la vista destapada
        if visible && NSEvent.pressedMouseButtons != 0 { ultimoClic = Date() }
        let nuevo = porTecla || Date().timeIntervalSince(ultimoClic) < Self.duracion
        if nuevo != visible { visible = nuevo }
    }
}

// Fondo de los modos grandes. Va en su propia ventana, que no recibe clics.
// Tapa toda la pantalla (con su propio reloj) y solo abre la franja de abajo cuando hace falta
// ver la contraseña del sistema.
struct FondoBloqueo: View {
    @ObservedObject var m: Musica
    @AppStorage("modoBloqueo") private var modo = 0
    @ObservedObject var revelador = Revelador()

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .top) {
                if (modo == 1 || modo == 2) && m.hayPista && !m.avisarPermiso {
                    ZStack {
                        Fondo(m: m)
                        Color.black.opacity(0.3)
                    }
                    .opacity(revelador.visible ? 0 : 1)
                    .scaleEffect(revelador.visible ? 1.08 : 1)
                    .transition(.opacity)

                    reloj(alto: g.size.height)
                        .opacity(revelador.visible ? 0 : 1)
                        .offset(y: revelador.visible ? -30 : 0)
                        .transition(.opacity)
                }
            }
            .frame(width: g.size.width, height: g.size.height, alignment: .top)
            .animation(.spring(response: 0.55, dampingFraction: 0.85), value: revelador.visible)
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.45), value: modo)
        .allowsHitTesting(false)
    }

    private func reloj(alto: CGFloat) -> some View {
        TimelineView(.everyMinute) { c in
            VStack(spacing: 0) {
                Text(c.date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)
                    .locale(Locale(identifier: "es_PE"))))
                    .font(.system(size: alto * 0.022, weight: .semibold))
                Text(Self.hora.string(from: c.date))
                    .font(.system(size: alto * 0.11, weight: .bold, design: .rounded))
                    .monospacedDigit()
            }
            .foregroundStyle(.white.opacity(0.95))
        }
        .padding(.top, alto * 0.06)
    }

    // Respeta el formato de 12 o 24 horas del sistema, sin "a. m./p. m." como el reloj de macOS
    private static let hora: DateFormatter = {
        let f = DateFormatter()
        let plantilla = DateFormatter.dateFormat(fromTemplate: "jmm", options: 0, locale: .current) ?? "h:mm"
        f.dateFormat = plantilla.replacingOccurrences(of: "a", with: "").trimmingCharacters(in: .whitespaces)
        return f
    }()
}
