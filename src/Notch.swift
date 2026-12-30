import AppKit
import SwiftUI

struct NotchView: View {
    @ObservedObject var e: Estado
    @ObservedObject var m: Musica
    @ObservedObject var d: Datos
    let rec: Recordatorios
    let na: NotasApple
    var abrirAmbiente: () -> Void
    @Namespace private var espacio

    // Tamaños: abierto crece desde el notch real; el alto depende de la pestaña
    private let anchoAbierto: CGFloat = 490
    private var altoAbierto: CGFloat {
        let cuerpo: [CGFloat] = [166, 182, 182, 140]
        return e.altoNotch + cuerpo[min(max(e.pestana, 0), 3)]
    }
    private var anchoCerrado: CGFloat {
        d.aviso.isEmpty ? e.anchoNotch + 110 : max(e.anchoNotch + 150, BurbujaAviso.ancho + 28)
    }
    private var altoCerrado: CGFloat { e.altoNotch + (d.aviso.isEmpty ? 0 : BurbujaAviso.alto + 10) }
    private var ancho: CGFloat { e.abierto ? anchoAbierto : anchoCerrado }
    private var alto: CGFloat { e.abierto ? altoAbierto : altoCerrado }
    // Curva cóncava de arriba, para que la forma salga del borde de la pantalla
    private var hombro: CGFloat { e.abierto ? 14 : 6 }

    var body: some View {
        let forma = Isla(arriba: hombro, abajo: e.abierto ? 30 : 12)
        VStack(spacing: 0) {
            // El contenido se dibuja en un lienzo fijo; solo la forma cambia de tamaño
            ZStack(alignment: .top) {
                cerrado
                    .frame(width: anchoCerrado, height: altoCerrado, alignment: .top)
                    .opacity(e.abierto ? 0 : 1)
                    .animation(e.abierto ? .easeOut(duration: 0.08) : .easeOut(duration: 0.18).delay(0.16), value: e.abierto)
                    .allowsHitTesting(false)
                // La burbuja va fuera de "cerrado" para que reciba el clic
                if !e.abierto && !d.aviso.isEmpty {
                    burbuja.padding(.top, e.altoNotch + 2)
                }
                if e.abierto {
                    panel
                        .frame(width: anchoAbierto - 28, height: altoAbierto, alignment: .top)
                        .transition(.asymmetric(
                            insertion: .modifier(active: Aparicion(avance: 0), identity: Aparicion(avance: 1))
                                .animation(.spring(response: 0.38, dampingFraction: 0.86).delay(0.08)),
                            removal: .modifier(active: Aparicion(avance: 0), identity: Aparicion(avance: 1))
                                .animation(.easeOut(duration: 0.12))))
                }
            }
            .frame(width: 520, height: 266, alignment: .top)
            .frame(width: ancho, height: alto, alignment: .top)
            .background(FondoPanel(m: m, forma: forma, abierto: e.abierto, altoNotch: e.altoNotch))
            .clipShape(forma)
            .overlay(brillo(forma))
            .contentShape(forma)
            .background(sombra(forma))
            // Con el panel abierto la burbuja queda debajo, sin tapar controles
            if e.abierto && !d.aviso.isEmpty {
                burbuja.padding(.top, 8).transition(.opacity)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(e.abierto
                   ? .spring(response: 0.42, dampingFraction: 0.76)
                   : .spring(response: 0.36, dampingFraction: 0.9), value: [ancho, alto])
        .environment(\.colorScheme, .dark)
        .focusEffectDisabled()
    }

    private var burbuja: some View {
        BurbujaAviso(texto: d.aviso, color: m.color) { d.aviso = "" }
    }

    // Reflejo especular en el borde inferior; arriba se apaga para fundirse con el notch
    private func brillo(_ forma: Isla) -> some View {
        ZStack {
            forma.stroke(LinearGradient(stops: [.init(color: .clear, location: 0.45),
                                                .init(color: .white.opacity(0.16), location: 1)],
                                        startPoint: .top, endPoint: .bottom), lineWidth: 8)
                .blur(radius: 5)
            forma.stroke(LinearGradient(stops: [.init(color: .clear, location: 0.2),
                                            .init(color: .white.opacity(0.10), location: 0.55),
                                            .init(color: .white.opacity(0.45), location: 1)],
                                    startPoint: .top, endPoint: .bottom), lineWidth: 1.6)
        }
            .clipShape(forma)
            .opacity(e.abierto ? 1 : 0)
            .allowsHitTesting(false)
    }

    // Solo la sombra exterior: un relleno negro debajo taparía la transparencia del vidrio
    private func sombra(_ forma: Isla) -> some View {
        forma.fill(.black)
            .shadow(color: .black.opacity(e.abierto ? 0.45 : 0), radius: 10, y: 5)
            .mask {
                Rectangle().padding(-30)
                    .overlay(forma.fill(.black).blendMode(.destinationOut))
                    .compositingGroup()
            }
            .allowsHitTesting(false)
    }

    // MARK: Cerrado

    var cerrado: some View {
        VStack(spacing: 0) {
            HStack {
                if m.sonando {
                    CaratulaMini(img: m.caratula, color: m.color, lado: e.altoNotch - 10)
                } else {
                    Nubecita(color: m.color, pausada: e.bloqueado || e.abierto || e.ambiente).scaleEffect(0.7).frame(width: 34, height: e.altoNotch)
                }
                Spacer()
                if d.total > 0 {
                    Text(d.reloj).font(.system(size: 13, weight: .bold, design: .rounded).monospacedDigit()).foregroundStyle(m.color)
                } else if m.sonando {
                    Ecualizador(color: m.color, sonando: !e.bloqueado && !e.abierto && !e.ambiente).scaleEffect(0.85)
                }
            }
            .padding(.horizontal, 16)
            .frame(height: e.altoNotch)
        }
    }

    // MARK: Abierto

    var panel: some View {
        VStack(spacing: 0) {
            cabecera.frame(height: max(e.altoNotch, 28))
            ZStack(alignment: .top) {
                Group {
                    switch e.pestana {
                    case 0: musica
                    case 1: tareas
                    case 2: notas
                    default: temporizador
                    }
                }
                .id(e.pestana)
                .transition(.opacity.combined(with: .offset(y: 8)))
            }
            .padding(.horizontal, 18)
            .padding(.top, 8)
            .padding(.bottom, 12)
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    // Cabecera a los lados del notch: pestañas a la izquierda, nube y botones a la derecha
    var cabecera: some View {
        HStack(spacing: 0) {
            HStack(spacing: 1) {
                ForEach(Array(["music.note", "checklist", "note.text", "timer"].enumerated()), id: \.offset) { i, icono in
                    Button { withAnimation(.spring(response: 0.36, dampingFraction: 0.82)) { e.pestana = i } } label: {
                        Image(systemName: icono).font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white.opacity(e.pestana == i ? 1 : 0.55))
                            .frame(width: 26, height: 20)
                            .background {
                                if e.pestana == i {
                                    Capsule().fill(.white.opacity(0.18))
                                        .overlay(Capsule().stroke(filo, lineWidth: 0.8))
                                        .matchedGeometryEffect(id: "pestana", in: espacio)
                                }
                            }
                    }
                    .buttonStyle(Rebote())
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Color.clear.frame(width: e.anchoNotch, height: 1)
            HStack(spacing: 4) {
                Nubecita(color: m.color, cantando: m.sonando)
                    .scaleEffect(0.6).frame(width: 30, height: 20)
                    .padding(.trailing, 6)
                botonCabecera("arrow.up.left.and.arrow.down.right", "Vista ambiente", abrirAmbiente)
                botonCabecera("power", "Salir") { NSApp.terminate(nil) }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 10)
    }

    private func botonCabecera(_ icono: String, _ ayuda: String, _ accion: @escaping () -> Void) -> some View {
        Button(action: accion) {
            Image(systemName: icono).font(.system(size: 10, weight: .bold))
                .foregroundStyle(.white.opacity(0.7))
                .frame(width: 20, height: 20)
                .modifier(Cristal(forma: Circle()))
        }
        .buttonStyle(Rebote())
        .help(ayuda)
    }

    // MARK: Música

    var musica: some View {
        VStack(spacing: 0) {
            if m.avisarPermiso {
                AvisoPermiso(app: m.sinPermiso, conBoton: true)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if m.hayPista {
                HStack(spacing: 14) {
                    Caratula(m: m, lado: 52)
                        .shadow(color: .black.opacity(0.35), radius: 6, y: 3)
                        .zIndex(1)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(m.titulo).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                        Text(m.artista).font(.system(size: 13)).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Ecualizador(color: .white.opacity(0.8), sonando: m.sonando)
                }
                .padding(.horizontal, 6)
                Progreso(m: m).padding(.top, 10)
                HStack(spacing: 30) {
                    botonMusica("backward.fill", 15) { m.orden("previous track") }
                    botonMusica(m.sonando ? "pause.fill" : "play.fill", 23) { m.orden("playpause") }
                    botonMusica("forward.fill", 15) { m.orden("next track") }
                }
                .padding(.top, 6)
                Volumen(m: m).padding(.top, 4)
            } else {
                Text("Pon una canción en Música o Spotify")
                    .font(.system(size: 13)).foregroundStyle(.white.opacity(0.7))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func botonMusica(_ icono: String, _ tam: CGFloat, _ accion: @escaping () -> Void) -> some View {
        Button(action: accion) {
            Image(systemName: icono).font(.system(size: tam))
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(.white)
                .frame(width: tam > 22 ? 58 : 44, height: 34)
                .modifier(Cristal(forma: Capsule()))
        }
        .buttonStyle(Rebote())
    }

    // MARK: Otras pestañas

    var tareas: some View {
        RecordatoriosVista(r: rec, tareas: d.tareas, tinte: m.color) { tareasLocales }
    }

    private var tareasLocales: some View {
        VStack(spacing: 8) {
            HStack {
                TextField("Nueva tarea", text: $d.nueva).textFieldStyle(.roundedBorder).onSubmit { d.agregar() }
                Toggle("Hora", isOn: $d.conHora).toggleStyle(.checkbox).foregroundStyle(.white)
                if d.conHora { DatePicker("", selection: $d.hora).labelsHidden() }
                Button("Agregar") { d.agregar() }
            }
            ScrollView {
                VStack(spacing: 6) {
                    ForEach($d.tareas) { $t in
                        HStack {
                            Button { t.hecha.toggle() } label: { Image(systemName: t.hecha ? "checkmark.circle.fill" : "circle").foregroundStyle(m.color) }
                                .buttonStyle(Rebote())
                            Text(t.texto).strikethrough(t.hecha).foregroundStyle(.white)
                            Spacer()
                            if let f = t.fecha { Text(f, format: .dateTime.day().month().hour().minute()).font(.caption).foregroundStyle(.white.opacity(0.7)) }
                            Button { let id = t.id; d.tareas.removeAll { $0.id == id } } label: { Image(systemName: "xmark").foregroundStyle(.white.opacity(0.6)) }
                                .buttonStyle(Rebote())
                        }
                    }
                }
            }
        }
    }

    var notas: some View {
        VistaNotasApple(n: na, local: $d.nota)
    }

    var temporizador: some View {
        VistaReloj(d: d, color: m.color)
    }
}

// Filo de luz de las piezas de vidrio
private let filo = LinearGradient(colors: [.white.opacity(0.55), .white.opacity(0.06), .white.opacity(0.22)],
                                  startPoint: .topLeading, endPoint: .bottomTrailing)

private struct Cristal<S: Shape>: ViewModifier {
    var forma: S
    func body(content: Content) -> some View {
        content
            .background(forma.fill(.white.opacity(0.10)))
            .vidrio(forma)
            .overlay(forma.stroke(filo, lineWidth: 0.8).allowsHitTesting(false))
    }
}

// Cerrado: negro. Abierto: vidrio teñido con los colores del álbum, negro alrededor del notch
private struct FondoPanel: View {
    @ObservedObject var m: Musica
    var forma: Isla
    var abierto: Bool
    var altoNotch: CGFloat

    // Baja el brillo para que el texto blanco se lea incluso con carátulas blancas
    private static func apagado(_ c: Color) -> Color {
        guard let n = NSColor(c).usingColorSpace(.sRGB) else { return Color(white: 0.16) }
        let r = n.redComponent, g = n.greenComponent, b = n.blueComponent
        let luz = 0.2126 * r + 0.7152 * g + 0.0722 * b
        let k = min(1, 0.30 / max(luz, 0.001))
        return Color(.sRGB, red: r * k, green: g * k, blue: b * k)
    }

    var body: some View {
        let base = m.hayPista && m.paleta.count >= 4 ? m.paleta : Array(repeating: m.color, count: 4)
        let c = base.prefix(4).map(Self.apagado)
        ZStack(alignment: .top) {
            if abierto {
                Color.clear.vidrio(forma).transition(.opacity)
            }
            ZStack {
                MeshGradient(width: 2, height: 2,
                             points: [[0, 0], [1, 0], [0, 1], [1, 1]],
                             colors: c)
                LinearGradient(colors: [.white.opacity(0.07), .clear, .black.opacity(0.10)],
                               startPoint: .bottomLeading, endPoint: .topTrailing)
            }
            .opacity(0.86)
            .animation(.easeInOut(duration: 0.6), value: c)
            VStack(spacing: 0) {
                Color.black.frame(height: altoNotch)
                LinearGradient(stops: [.init(color: .black, location: 0),
                                       .init(color: .black.opacity(0.82), location: 0.25),
                                       .init(color: .black.opacity(0.45), location: 0.55),
                                       .init(color: .black.opacity(0.14), location: 0.8),
                                       .init(color: .clear, location: 1)],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: 58)
                Spacer(minLength: 0)
            }
            Color.black.opacity(abierto ? 0 : 1)
        }
        .allowsHitTesting(false)
    }
}

// Volumen de la Mac: clic o arrastre; los altavoces bajan o suben de 10 en 10
private struct Volumen: View {
    @ObservedObject var m: Musica
    var body: some View {
        let v = CGFloat(min(100, max(0, m.volumen)))
        HStack(spacing: 8) {
            boton(v == 0 ? "speaker.slash.fill" : "speaker.fill", "Bajar volumen") { m.ponerVolumen(m.volumen - 10) }
            GeometryReader { g in
                let perilla: CGFloat = 16
                let x = max(0, g.size.width - perilla) * v / 100
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.22)).frame(height: 5)
                    Capsule().fill(.white.opacity(0.9)).frame(width: x + perilla / 2, height: 5)
                    Capsule().fill(.white).frame(width: perilla, height: 10)
                        .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
                        .offset(x: x)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { d in
                    m.ponerVolumen(Double((d.location.x - perilla / 2) / max(1, g.size.width - perilla)) * 100)
                })
            }
            .frame(height: 20)
            boton("speaker.wave.3.fill", "Subir volumen") { m.ponerVolumen(m.volumen + 10) }
        }
        .frame(width: 250)
    }

    private func boton(_ icono: String, _ ayuda: String, _ accion: @escaping () -> Void) -> some View {
        Button(action: accion) {
            Image(systemName: icono).font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(0.75))
                .frame(width: 22, height: 20)
        }
        .buttonStyle(Rebote())
        .help(ayuda)
    }
}

// Forma tipo Dynamic Island: hombros cóncavos arriba y esquinas redondas abajo
private struct Isla: Shape {
    var arriba: CGFloat
    var abajo: CGFloat
    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(arriba, abajo) }
        set { arriba = newValue.first; abajo = newValue.second }
    }
    func path(in r: CGRect) -> Path {
        let a = max(0, min(arriba, r.height / 2))
        let b = max(0, min(abajo, r.height - a, r.width / 2 - a))
        let k: CGFloat = 0.62 // suavidad de la curva
        let izq = r.minX + a, der = r.maxX - a
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: izq, y: r.minY + a), control: CGPoint(x: izq, y: r.minY))
        p.addLine(to: CGPoint(x: izq, y: r.maxY - b))
        p.addCurve(to: CGPoint(x: izq + b, y: r.maxY),
                   control1: CGPoint(x: izq, y: r.maxY - b * (1 - k)),
                   control2: CGPoint(x: izq + b * (1 - k), y: r.maxY))
        p.addLine(to: CGPoint(x: der - b, y: r.maxY))
        p.addCurve(to: CGPoint(x: der, y: r.maxY - b),
                   control1: CGPoint(x: der - b * (1 - k), y: r.maxY),
                   control2: CGPoint(x: der, y: r.maxY - b * (1 - k)))
        p.addLine(to: CGPoint(x: der, y: r.minY + a))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY), control: CGPoint(x: der, y: r.minY))
        p.closeSubpath()
        return p
    }
}

// Entrada y salida del contenido: aparece enfocándose mientras crece un poco
private struct Aparicion: ViewModifier {
    var avance: Double
    func body(content: Content) -> some View {
        content
            .scaleEffect(0.88 + 0.12 * avance, anchor: .top)
            .blur(radius: 6 * (1 - avance))
            .opacity(avance)
    }
}

// Versión corta de la animación de tarjetas, para piezas pequeñas que no deben recortarse
extension AnyTransition {
    static func ficha(entra: CGFloat, sale: CGFloat, giro: Double = 8, escala: CGFloat = 0.75) -> AnyTransition {
        let quieta = PoseTarjeta(x: 0, giro: 0, escala: 1, opacidad: 1)
        return .asymmetric(
            insertion: .modifier(active: PoseTarjeta(x: entra, giro: giro, escala: escala, opacidad: 0), identity: quieta),
            removal: .modifier(active: PoseTarjeta(x: sale, giro: -giro, escala: escala, opacidad: 0), identity: quieta))
    }
}

// Carátula del notch cerrado. Recibe la imagen como valor para que la tarjeta que sale conserve la anterior
private struct CaratulaMini: View {
    var img: NSImage?
    var color: Color
    var lado: CGFloat
    var body: some View {
        let id = img.map(ObjectIdentifier.init)
        ZStack {
            ZStack {
                if let img {
                    Image(nsImage: img).resizable().scaledToFill()
                } else {
                    LinearGradient(colors: [color.opacity(0.9), color.opacity(0.25)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: "music.note").font(.system(size: lado * 0.4)).foregroundStyle(.white.opacity(0.85))
                }
            }
            .frame(width: lado, height: lado)
            .clipShape(RoundedRectangle(cornerRadius: lado * 0.18, style: .continuous))
            .id(id)
            .transition(.ficha(entra: 8, sale: -8))
        }
        .frame(width: lado, height: lado)
        .animation(.spring(response: 0.45, dampingFraction: 0.8), value: id)
    }
}

// Carátula redonda con el icono de la app que está sonando
private struct Caratula: View {
    @ObservedObject var m: Musica
    var lado: CGFloat
    private static var iconos: [String: NSImage] = [:]

    private static func icono(_ id: String) -> NSImage? {
        if let i = iconos[id] { return i }
        guard !id.isEmpty, let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        let i = NSWorkspace.shared.icon(forFile: u.path)
        iconos[id] = i
        return i
    }

    var body: some View {
        let img = m.caratula
        let id = img.map(ObjectIdentifier.init)
        ZStack {
            ZStack {
                if let img {
                    Image(nsImage: img).resizable().scaledToFill()
                } else {
                    Color.white.opacity(0.12)
                    Image(systemName: "music.note").font(.system(size: lado * 0.38)).foregroundStyle(.white.opacity(0.7))
                }
            }
            .frame(width: lado, height: lado)
            .clipShape(Circle())
            .id(id)
            .transition(.ficha(entra: 22, sale: -22))
        }
        .frame(width: lado, height: lado)
        .animation(.spring(response: 0.5, dampingFraction: 0.8), value: id)
        .overlay(alignment: .bottomTrailing) {
            if let i = Self.icono(m.appID) {
                Image(nsImage: i).resizable().frame(width: 24, height: 24).offset(x: 6, y: 4)
            }
        }
    }
}

// Barritas que se mueven mientras suena la música
private struct Ecualizador: View {
    var color: Color
    var sonando: Bool
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !sonando)) { c in
            let t = c.date.timeIntervalSinceReferenceDate
            HStack(spacing: 2.5) {
                ForEach(0..<4, id: \.self) { i in
                    let onda = abs(sin(t * [5.3, 7.1, 4.4, 6.2][i] + Double(i) * 1.7))
                    Capsule().fill(color).frame(width: 3, height: sonando ? 4 + 13 * onda : 4)
                }
            }
        }
        .frame(width: 20, height: 18)
    }
}

private final class Arrastre: ObservableObject {
    @Published var parte: CGFloat?
}

// Barra fina: transcurrido a la izquierda, restante a la derecha; clic o arrastre para saltar
private struct Progreso: View {
    @ObservedObject var m: Musica
    @StateObject private var arrastre = Arrastre()
    var body: some View {
        let parte = arrastre.parte ?? CGFloat(min(1, max(0, m.posicion / max(1, m.duracion))))
        let posicion = arrastre.parte.map { Double($0) * m.duracion } ?? m.posicion
        HStack(spacing: 10) {
            Text(minutos(posicion)).frame(width: 36, alignment: .leading)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.22))
                    Capsule().fill(.white.opacity(0.92)).frame(width: max(6, g.size.width * parte))
                }
                .frame(height: arrastre.parte == nil ? 5 : 8)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { v in arrastre.parte = max(0, min(1, v.location.x / g.size.width)) }
                    .onEnded { v in
                        arrastre.parte = nil
                        guard m.duracion > 0 else { return }
                        let s = Int(max(0, min(1, v.location.x / g.size.width)) * m.duracion)
                        m.posicion = Double(s)
                        m.orden("set player position to \(s)")
                    })
            }
            .frame(height: 14)
            Text("-" + minutos(max(0, m.duracion - posicion))).frame(width: 36, alignment: .trailing)
        }
        .font(.system(size: 11, weight: .medium).monospacedDigit())
        .foregroundStyle(.white.opacity(0.75))
    }
}
