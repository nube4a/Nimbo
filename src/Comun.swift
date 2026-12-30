import AppKit
import SwiftUI

func minutos(_ s: Double) -> String { String(format: "%d:%02d", Int(s) / 60, Int(s) % 60) }

// Solo para --captura: la foto de la vista no sabe dibujar el vidrio y deja todo transparente
var sinVidrio = false

// En --captura no se conecta con Recordatorios ni Notas, ni se guarda nada del usuario
let modoCaptura = CommandLine.arguments.contains("--captura")

// Vidrio de macOS; en versiones antiguas usa material
extension View {
    @ViewBuilder func vidrio<S: Shape>(_ forma: S) -> some View {
        if sinVidrio {
            self.background(.white.opacity(0.06), in: forma)
        } else if #available(macOS 26.0, *) {
            self.glassEffect(.regular, in: forma)
        } else {
            self.background(.ultraThinMaterial, in: forma)
        }
    }
}

struct Portada: View {
    @ObservedObject var m: Musica
    var lado: CGFloat
    var radio: CGFloat? = nil
    var body: some View {
        ZStack {
            if let img = m.caratula {
                Image(nsImage: img).resizable().scaledToFill()
            } else {
                LinearGradient(colors: [m.color.opacity(0.9), m.color.opacity(0.25)], startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: "music.note").font(.system(size: lado * 0.4)).foregroundStyle(.white.opacity(0.85))
            }
        }
        .frame(width: lado, height: lado)
        .clipShape(RoundedRectangle(cornerRadius: radio ?? lado * 0.18, style: .continuous))
    }
}

// macOS no deja controlar el reproductor. El boton solo va donde se puede pulsar (no en el bloqueo)
struct AvisoPermiso: View {
    var app: String
    var conBoton: Bool
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "lock.fill").font(.system(size: 16, weight: .semibold))
            Text("Permite controlar \(app) en Ajustes > Privacidad y seguridad > Automatización")
                .font(.system(size: 13, weight: .medium))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if conBoton {
                Button {
                    if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
                        NSWorkspace.shared.open(u)
                    }
                } label: {
                    Text("Abrir Ajustes").font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 14).padding(.vertical, 6)
                        .background(.white.opacity(0.18), in: Capsule())
                }
                .buttonStyle(Rebote())
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
    }
}

struct Barra: View {
    @ObservedObject var m: Musica
    var body: some View {
        HStack(spacing: 8) {
            Text(minutos(m.posicion))
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.14))
                    Capsule().fill(m.color).frame(width: max(5, g.size.width * min(1, m.posicion / max(1, m.duracion))))
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onEnded { v in
                    guard m.duracion > 0 else { return }
                    let s = Int(max(0, min(1, v.location.x / g.size.width)) * m.duracion)
                    m.posicion = Double(s)
                    m.orden("set player position to \(s)")
                })
            }
            .frame(height: 6)
            Text(minutos(m.duracion))
        }
        .font(.system(size: 10, weight: .semibold).monospacedDigit())
        .foregroundStyle(.white.opacity(0.55))
    }
}

struct Controles: View {
    @ObservedObject var m: Musica
    var body: some View {
        HStack(spacing: 34) {
            boton("backward.fill", 17) { m.orden("previous track") }
            boton(m.sonando ? "pause.fill" : "play.fill", 24) { m.orden("playpause") }
            boton("forward.fill", 17) { m.orden("next track") }
        }
    }
    func boton(_ icono: String, _ t: CGFloat, _ accion: @escaping () -> Void) -> some View {
        Button(action: accion) {
            Image(systemName: icono).font(.system(size: t)).contentTransition(.symbolEffect(.replace)).frame(width: 32, height: 28)
        }
        .buttonStyle(Rebote()).foregroundStyle(.white)
    }
}

struct Rebote: ButtonStyle {
    func makeBody(configuration c: Configuration) -> some View {
        c.label
            .contentShape(Rectangle())
            .scaleEffect(c.isPressed ? 0.78 : 1)
            .brightness(c.isPressed ? 0.25 : 0)
            .animation(.spring(response: 0.28, dampingFraction: 0.45), value: c.isPressed)
    }
}

struct FormaNotch: Shape {
    var radio: CGFloat
    var animatableData: CGFloat {
        get { radio }
        set { radio = newValue }
    }
    func path(in r: CGRect) -> Path {
        UnevenRoundedRectangle(bottomLeadingRadius: radio, bottomTrailingRadius: radio, style: .continuous).path(in: r)
    }
}


// Cambio "tipo tarjetas": la que sale se va a la izquierda girando y la nueva entra desde la derecha
struct PoseTarjeta: ViewModifier {
    var x: CGFloat
    var giro: Double
    var escala: CGFloat
    var opacidad: Double
    func body(content: Content) -> some View {
        content
            .scaleEffect(escala)
            .rotation3DEffect(.degrees(giro * 2.5), axis: (x: 0, y: 1, z: 0), perspective: 0.5)
            .rotationEffect(.degrees(giro), anchor: .bottom)
            .offset(x: x)
            .opacity(opacidad)
    }
}

extension AnyTransition {
    static var tarjeta: AnyTransition {
        let quieta = PoseTarjeta(x: 0, giro: 0, escala: 1, opacidad: 1)
        return .asymmetric(
            insertion: .modifier(active: PoseTarjeta(x: 130, giro: 9, escala: 0.82, opacidad: 0), identity: quieta),
            removal: .modifier(active: PoseTarjeta(x: -130, giro: -9, escala: 0.82, opacidad: 0), identity: quieta))
    }
}
