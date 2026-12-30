import AppKit
import SwiftUI

// Reloj de la deriva: solo avanza mientras suena, asi al reanudar no hay saltos
private final class Deriva: ObservableObject {
    private var fase = 0.0
    private var ultima: Date?

    func avanzar(_ ahora: Date, sonando: Bool) -> Double {
        if sonando, let u = ultima { fase += min(0.2, max(0, ahora.timeIntervalSince(u))) }
        ultima = ahora
        return fase
    }
}

// Fondo vivo al estilo Apple Music: malla de colores suaves de la caratula que se mueve despacio
struct Fondo: View {
    @ObservedObject var m: Musica
    @StateObject private var deriva = Deriva()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 15, paused: !m.sonando)) { c in
            let t = deriva.avanzar(c.date, sonando: m.sonando)
            ZStack {
                Color(red: 0.11, green: 0.10, blue: 0.12)
                // Al cambiar de cancion la malla nueva se funde sobre la anterior
                malla(t, m.paleta)
                    .id(m.paleta)
                    .transition(.opacity)
            }
            .animation(.easeInOut(duration: 1.2), value: m.paleta)
        }
        .allowsHitTesting(false)
    }

    private func malla(_ t: Double, _ p: [Color]) -> some View {
        let c = p.count >= 4 ? p : Musica.paletaBase
        func onda(_ velocidad: Double, _ desfase: Double, _ amplitud: Double) -> Float {
            Float(sin(t * velocidad + desfase) * amplitud)
        }
        // Las esquinas quedan fijas y los bordes solo se deslizan sobre si mismos: nunca asoma un hueco
        let puntos: [SIMD2<Float>] = [
            [0, 0], [0.5 + onda(0.17, 0.0, 0.22), 0], [1, 0],
            [0, 0.5 + onda(0.13, 1.9, 0.22)],
            [0.5 + onda(0.19, 4.1, 0.24), 0.5 + onda(0.15, 2.6, 0.24)],
            [1, 0.5 + onda(0.11, 5.2, 0.22)],
            [0, 1], [0.5 + onda(0.14, 3.3, 0.22), 1], [1, 1]
        ]
        let colores: [Color] = [
            c[0], c[0].mix(with: c[1], by: 0.5), c[1],
            c[2].mix(with: .black, by: 0.2), c[3].mix(with: c[0], by: 0.35), c[0].mix(with: .black, by: 0.25),
            c[2], c[3].mix(with: .black, by: 0.15), c[1].mix(with: c[3], by: 0.5)
        ]
        return MeshGradient(width: 3, height: 3, points: puntos, colors: colores,
                            smoothsColors: true, colorSpace: .perceptual)
    }
}
