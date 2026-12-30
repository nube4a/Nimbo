import AppKit
import SwiftUI

// Mascota propia: una nubecita que flota, parpadea y canta
struct Nubecita: View {
    var color: Color
    var cantando = false
    var pausada = false
    var body: some View {
        TimelineView(.animation(minimumInterval: cantando ? 1.0 / 30 : 1.0 / 12, paused: pausada)) { c in
            let t = c.date.timeIntervalSinceReferenceDate
            let parpadeo = t.truncatingRemainder(dividingBy: 3.6) < 0.14
            ZStack {
                ZStack {
                    Circle().frame(width: 17, height: 17).offset(x: -9, y: 3)
                    Circle().frame(width: 23, height: 23).offset(x: 1, y: -3)
                    Circle().frame(width: 15, height: 15).offset(x: 11, y: 4)
                    Capsule().frame(width: 36, height: 14).offset(y: 6)
                }
                .foregroundStyle(LinearGradient(colors: [.white, Color(red: 0.72, green: 0.85, blue: 1)], startPoint: .top, endPoint: .bottom))
                .compositingGroup()
                .shadow(color: color.opacity(0.7), radius: 5 + 2 * sin(t * 2))
                ForEach([-5.0, 7.0], id: \.self) { x in
                    Capsule().fill(Color(red: 0.1, green: 0.14, blue: 0.3))
                        .frame(width: 3.2, height: parpadeo ? 1 : 5).offset(x: x, y: 1)
                }
                Circle().fill(.pink.opacity(0.55)).frame(width: 4, height: 4).offset(x: -10, y: 6)
                Circle().fill(.pink.opacity(0.55)).frame(width: 4, height: 4).offset(x: 12, y: 6)
                Capsule().fill(Color(red: 0.1, green: 0.14, blue: 0.3))
                    .frame(width: 4, height: cantando ? 2 + 2.5 * abs(sin(t * 6)) : 1.6).offset(x: 1, y: 6.5)
                if cantando {
                    let f = t.truncatingRemainder(dividingBy: 1.8) / 1.8
                    Image(systemName: "music.note").font(.system(size: 8, weight: .bold)).foregroundStyle(color)
                        .offset(x: 18 + 3 * sin(f * 6), y: 2 - 14 * f).opacity(1 - f)
                }
            }
            .offset(y: 1.8 * sin(t * 2.2))
        }
        .frame(width: 46, height: 30)
    }
}

