import AppKit
import SwiftUI

// La app Reloj de Apple no deja que otra app lea sus temporizadores: aqui solo se abre.
// El temporizador que se muestra es el propio de NotchCris (Datos).
func abrirReloj() {
    guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.clock") else { return }
    NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
}

// Vista compacta del temporizador: anillo con el tiempo a la izquierda, botones a la derecha
struct VistaReloj: View {
    @ObservedObject var d: Datos
    var color: Color

    private var parte: CGFloat { d.total > 0 ? CGFloat(d.restante) / CGFloat(d.total) : 0 }

    var body: some View {
        HStack(spacing: 20) {
            ZStack {
                Circle().stroke(.white.opacity(0.12), lineWidth: 6)
                Circle().trim(from: 0, to: parte)
                    .stroke(color, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.linear(duration: 0.5), value: parte)
                Text(d.total > 0 ? d.reloj : "0:00")
                    .font(.system(size: 24, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white)
                    .minimumScaleFactor(0.6).lineLimit(1)
                    .padding(.horizontal, 10)
            }
            .frame(width: 104, height: 104)

            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    ForEach([1, 5, 10, 25], id: \.self) { n in
                        boton("\(n) min") { d.iniciar(n) }
                    }
                }
                HStack(spacing: 8) {
                    boton("Abrir Reloj", icono: "clock") { abrirReloj() }
                    if d.total > 0 { boton("Parar", icono: "stop.fill", tinte: .red) { d.parar() } }
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func boton(_ titulo: String, icono: String? = nil, tinte: Color = .clear, _ accion: @escaping () -> Void) -> some View {
        Button(action: accion) {
            HStack(spacing: 5) {
                if let icono { Image(systemName: icono) }
                Text(titulo)
            }
            .font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
            .padding(.horizontal, 13).frame(height: 30)
            .background(Capsule().fill(tinte.opacity(0.55)))
            .vidrio(Capsule())
        }
        .buttonStyle(Rebote())
    }
}

// Burbuja de aviso: se cierra con un clic o sola. Solo ocupa su tamaño y no toma el teclado.
struct BurbujaAviso: View {
    var texto: String
    var color: Color
    var segundos: Double = 10
    var cerrar: () -> Void

    static let ancho: CGFloat = 320
    static let alto: CGFloat = 56

    private var esTiempo: Bool { texto == "Se acabó el tiempo" }

    var body: some View {
        Button(action: cerrar) {
            HStack(spacing: 10) {
                Image(systemName: esTiempo ? "timer" : "bell.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.black)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(color))
                VStack(alignment: .leading, spacing: 1) {
                    Text(esTiempo ? "Temporizador" : "Recordatorio")
                        .font(.system(size: 10, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
                    Text(texto)
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                        .lineLimit(2).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 6)
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold)).foregroundStyle(.white.opacity(0.6))
            }
            .padding(.horizontal, 12)
            .frame(width: BurbujaAviso.ancho, height: BurbujaAviso.alto)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.black.opacity(0.92)))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(color.opacity(0.55), lineWidth: 1))
        }
        .buttonStyle(Rebote())
        .help("Clic para cerrar")
        // Si cambia el texto, la cuenta empieza de nuevo
        .task(id: texto) {
            try? await Task.sleep(nanoseconds: UInt64(segundos * 1_000_000_000))
            if !Task.isCancelled { cerrar() }
        }
    }
}
