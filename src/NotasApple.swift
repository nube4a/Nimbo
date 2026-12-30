import AppKit
import SwiftUI

// Sincroniza la pestaña Notas con UNA sola nota de Apple Notes llamada "NotchCris".
// Ninguna otra nota se modifica ni se borra.

// MARK: - Conversión HTML <-> texto plano

enum HTMLNota {
    static let titulo = "NotchCris"

    static func html(_ texto: String) -> String {
        var partes = ["<div><h1>\(titulo)</h1></div>"]
        if !texto.isEmpty {
            let limpio = texto.replacingOccurrences(of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\r", with: "\n")
                .replacingOccurrences(of: "\u{2028}", with: "\n")
                .replacingOccurrences(of: "\t", with: "    ")
            for linea in limpio.split(separator: "\n", omittingEmptySubsequences: false) {
                partes.append("<div>\(linea.isEmpty ? "<br>" : escapar(String(linea)))</div>")
            }
        }
        return partes.joined(separator: "\n")
    }

    // Los espacios iniciales, finales o seguidos van como &nbsp; para que Notas no los junte
    private static func escapar(_ s: String) -> String {
        let c = Array(s)
        var r = ""
        for (i, x) in c.enumerated() {
            switch x {
            case "&": r += "&amp;"
            case "<": r += "&lt;"
            case ">": r += "&gt;"
            case "\"": r += "&quot;"
            case " ": r += (i == 0 || i == c.count - 1 || c[i - 1] == " ") ? "&nbsp;" : " "
            default: r.append(x)
            }
        }
        return r
    }

    static func decodificar(_ s: Substring) -> String {
        var r = ""
        var resto = s
        while let i = resto.firstIndex(of: "&") {
            r += resto[..<i]
            resto = resto[i...]
            guard let fin = resto.prefix(12).firstIndex(of: ";") else { r += "&"; resto = resto.dropFirst(); continue }
            let nombre = String(resto[resto.index(after: resto.startIndex)..<fin])
            var valor: String?
            switch nombre {
            case "amp": valor = "&"
            case "lt": valor = "<"
            case "gt": valor = ">"
            case "quot": valor = "\""
            case "apos": valor = "'"
            case "nbsp": valor = " "
            default:
                if nombre.hasPrefix("#") {
                    let hex = nombre.hasPrefix("#x") || nombre.hasPrefix("#X")
                    if let n = UInt32(nombre.dropFirst(hex ? 2 : 1), radix: hex ? 16 : 10),
                       let u = Unicode.Scalar(n) { valor = String(u) }
                }
            }
            if let valor { r += valor; resto = resto[resto.index(after: fin)...] }
            else { r += "&"; resto = resto.dropFirst() }
        }
        return r + resto
    }

    /// Texto de la nota sin la línea del título.
    static func texto(_ html: String) -> String {
        var lineas: [String] = []
        var linea = ""
        var salto = false
        var divs = 0
        func cerrar() { lineas.append(linea); linea = ""; salto = false }
        var resto = Substring(html)
        while !resto.isEmpty {
            if resto.first == "<", let fin = resto.firstIndex(of: ">") {
                let dentro = resto[resto.index(after: resto.startIndex)..<fin].lowercased()
                resto = resto[resto.index(after: fin)...]
                let cierre = dentro.hasPrefix("/")
                let nombre = String((cierre ? dentro.dropFirst() : dentro[...]).prefix { $0.isLetter || $0.isNumber })
                switch nombre {
                case "div":
                    if cierre { cerrar(); divs = max(0, divs - 1) }
                    else { if !linea.isEmpty || salto { cerrar() }; divs += 1 }
                case "br":
                    if salto { cerrar() }
                    if divs == 0 { cerrar() } else { salto = true }
                case "li":
                    if cierre { if !linea.isEmpty { cerrar() } }
                    else { if !linea.isEmpty { cerrar() }; linea = "• " }
                case "h1", "h2", "h3", "p", "tr", "ul", "ol", "table":
                    if divs == 0, !linea.isEmpty { cerrar() }
                case "td":
                    if cierre { linea += "  " }
                default: break
                }
            } else {
                let hasta = resto.dropFirst().firstIndex(of: "<") ?? resto.endIndex
                let trozo = decodificar(resto[..<hasta])
                    .replacingOccurrences(of: "\n", with: "").replacingOccurrences(of: "\r", with: "")
                    .replacingOccurrences(of: "\u{00a0}", with: " ")
                if !trozo.isEmpty {
                    if salto { cerrar() }
                    linea += trozo
                }
                resto = resto[hasta...]
            }
        }
        if !linea.isEmpty || salto { cerrar() }
        if lineas.first?.trimmingCharacters(in: .whitespaces) == titulo { lineas.removeFirst() }
        return lineas.joined(separator: "\n")
    }

    /// true si, fuera del título, la nota es texto liso y reescribirla no pierde nada.
    /// Las listas de verificación llegan como <ul>, así que cualquier lista bloquea la escritura.
    static func esLisa(_ html: String) -> Bool {
        var cuerpo = Substring(html)
        if let r = cuerpo.range(of: "</div>") ?? cuerpo.range(of: "</h1>") { cuerpo = cuerpo[r.upperBound...] }
        var s = String(cuerpo).lowercased()
        // Renglones vacíos con estilo de título o negrita no tienen nada que perder
        let vacio = "<(b|h1|h2|h3|span)\\b[^>]*>\\s*(<br\\s*/?>)?\\s*</\\1>"
        for _ in 0..<3 { s = s.replacingOccurrences(of: vacio, with: "<br>", options: .regularExpression) }
        let permitidas = ["</?div>", "<br\\s*/?>", "<span>", "</span>", "<span class=\"apple-[^\"]*\"[^>]*>",
                          "<font face=\"[^\"]*emoji[^\"]*\">", "</font>"]
        for p in permitidas { s = s.replacingOccurrences(of: p, with: "", options: .regularExpression) }
        return !s.contains("<")
    }

    static func normalizar(_ t: String) -> String {
        var s = t.replacingOccurrences(of: "\u{00a0}", with: " ").replacingOccurrences(of: "\t", with: "    ")
        while s.hasSuffix("\n") { s.removeLast() }
        return s
    }
}

// MARK: - AppleScript (osascript en un proceso aparte; los datos viajan como argumentos, no dentro del script)

private enum GuionNotas {
    static let fuente = """
    on run argv
        set operacion to item 1 of argv
        set idGuardado to item 2 of argv
        set esperado to item 3 of argv
        set nuevo to item 4 of argv
        set sep to character id 31
        set papeleras to {"Recently Deleted", "Eliminado recientemente", "Eliminados recientemente", "Se elimin" & character id 243 & " recientemente", "Borrado recientemente", "Reci" & character id 233 & "n eliminado"}
        with timeout of 90 seconds
            tell application id "com.apple.Notes"
                set candidatos to {}
                set elegida to missing value
                repeat with cuenta in accounts
                    repeat with carpeta in folders of cuenta
                        set nombreCarpeta to (name of carpeta) as text
                        if papeleras does not contain nombreCarpeta then
                            repeat with n in (notes of carpeta whose name is "NotchCris")
                                set end of candidatos to contents of n
                                if (id of n) is idGuardado then set elegida to contents of n
                            end repeat
                        end if
                    end repeat
                end repeat
                if elegida is missing value and idGuardado is not "" then
                    try
                        set porId to note id idGuardado
                        if papeleras does not contain ((name of container of porId) as text) then set elegida to porId
                    end try
                end if
                if elegida is missing value and operacion is "conectar" then
                    if (count of candidatos) > 1 then return "duplicada" & sep & sep & "0" & sep
                    if (count of candidatos) is 1 then
                        set elegida to item 1 of candidatos
                    else
                        set elegida to make new note at default folder of default account with properties {body:nuevo}
                    end if
                end if
                if elegida is missing value then return "perdida" & sep & sep & "0" & sep
                set ident to id of elegida
                if password protected of elegida then return "bloqueada" & sep & ident & sep & "0" & sep
                if operacion is "mostrar" then
                    show elegida
                    activate
                    return "ok" & sep & ident & sep & "0" & sep
                end if
                set adjuntos to count of attachments of elegida
                set actual to body of elegida
                set estado to "ok"
                if operacion is "escribir" then
                    set igual to false
                    considering case, diacriticals, hyphens, punctuation and white space
                        if actual is esperado then set igual to true
                    end considering
                    if igual and adjuntos is 0 then
                        set body of elegida to nuevo
                        set actual to body of elegida
                    else
                        set estado to "cambiada"
                    end if
                end if
                return estado & sep & ident & sep & (adjuntos as text) & sep & actual
            end tell
        end timeout
    end run
    """

    struct Respuesta { var estado, id: String; var adjuntos: Int; var cuerpo: String }
    enum Fallo: Error { case denegado, otro(String) }

    private static let cola = DispatchQueue(label: "pe.cris.notchcris.notas", qos: .userInitiated)

    static func ejecutar(_ operacion: String, id: String, esperado: String = "", nuevo: String = "",
                         _ listo: @escaping (Result<Respuesta, Fallo>) -> Void) {
        cola.async {
            let r = correr([operacion, id, esperado, nuevo])
            DispatchQueue.main.async { listo(r) }
        }
    }

    private static func correr(_ args: [String]) -> Result<Respuesta, Fallo> {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-"] + args
        let entrada = Pipe(), salida = Pipe(), errores = Pipe()
        p.standardInput = entrada; p.standardOutput = salida; p.standardError = errores
        do {
            try p.run()
            try entrada.fileHandleForWriting.write(contentsOf: Data(fuente.utf8))
            try entrada.fileHandleForWriting.close()
        } catch { return .failure(.otro(error.localizedDescription)) }
        let guardian = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 100, execute: guardian)
        let datos = salida.fileHandleForReading.readDataToEndOfFile()
        let err = String(decoding: errores.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        guardian.cancel()
        if p.terminationStatus != 0 {
            if err.contains("-1743") { return .failure(.denegado) }
            return .failure(.otro(err.contains("-1712") || err.isEmpty ? "Notas no respondió" : "Notas devolvió un error"))
        }
        var s = String(decoding: datos, as: UTF8.self)
        if s.unicodeScalars.last == "\n" { s.unicodeScalars.removeLast() }   // salto que agrega osascript
        let c = s.split(separator: "\u{1f}", maxSplits: 3, omittingEmptySubsequences: false).map(String.init)
        guard c.count == 4 else { return .failure(.otro("Respuesta de Notas no válida")) }
        return .success(Respuesta(estado: c[0], id: c[1], adjuntos: Int(c[2]) ?? 0, cuerpo: c[3]))
    }
}

// MARK: - Modelo

final class NotasApple: ObservableObject {
    enum Fase: Equatable {
        case desconectada, conectando, lista, conflicto, denegada
        case soloLectura(String)
        case error(String)
    }

    @Published private(set) var fase: Fase = .desconectada
    @Published private(set) var texto = ""
    @Published private(set) var guardando = false

    private let ud = UserDefaults.standard
    private var idNota: String { get { ud.string(forKey: "notasAppleID") ?? "" } set { ud.set(newValue, forKey: "notasAppleID") } }
    private var base = ""            // HTML tal como se leyó de Notas la última vez
    private var sincronizado = ""    // texto que corresponde a `base`
    private var remoto = ""          // HTML externo pendiente de resolver en un conflicto
    private var remotoAdjuntos = 0
    private var ocupado = false
    private var espera: DispatchWorkItem?
    private var reloj: Timer?

    private var pendiente: Bool { texto != sincronizado }
    var conectada: Bool {
        switch fase { case .lista, .conflicto, .soloLectura: return true; default: return false }
    }

    // La pestaña se muestra: reconecta solo si el usuario ya pulsó "Conectar" alguna vez
    func aparecer() {
        guard !modoCaptura else { return }
        if fase == .desconectada, ud.bool(forKey: "notasAppleActiva") { conectar() }
        else { actualizar() }
        reloj?.invalidate()
        reloj = Timer(timeInterval: 8, repeats: true) { [weak self] _ in
            // El sondeo no vuelve a abrir Notas si el usuario la cerró
            if !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Notes").isEmpty { self?.actualizar() }
        }
        RunLoop.main.add(reloj!, forMode: .common)
    }

    func ocultar() {
        reloj?.invalidate(); reloj = nil
        guardar()
    }

    /// Solo desde un botón (o la reconexión de arriba): puede crear la nota y pedir el permiso.
    func conectar() {
        guard !ocupado else { return }
        ocupado = true
        fase = .conectando
        GuionNotas.ejecutar("conectar", id: idNota, nuevo: HTMLNota.html("")) { [weak self] r in
            guard let self else { return }
            self.ocupado = false
            switch r {
            case .success(let v) where v.estado == "ok":
                self.idNota = v.id
                self.ud.set(true, forKey: "notasAppleActiva")
                self.base = ""; self.sincronizado = ""; self.texto = ""
                // Borrador que no llegó a guardarse la vez anterior
                if let b = self.ud.string(forKey: "notasAppleBorrador") {
                    self.texto = b
                    self.base = self.ud.string(forKey: "notasAppleBorradorBase") ?? ""
                    self.sincronizado = HTMLNota.texto(self.base)
                }
                self.fase = .lista
                self.recibir(v)
            default: self.fallar(r)
            }
        }
    }

    func desconectar() {
        // Si hay una lectura o escritura en curso, se desconecta apenas termine (el clic no se pierde)
        guard !ocupado else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                if self?.conectada == true { self?.desconectar() }
            }
            return
        }
        guardarBorrador()
        espera?.cancel()
        ud.set(false, forKey: "notasAppleActiva")
        fase = .desconectada
    }

    func editar(_ nuevo: String) {
        guard nuevo != texto, fase == .lista || fase == .conflicto else { return }
        texto = nuevo
        // Si se volvió a lo ya sincronizado, el borrador viejo no debe pisar la nota al reconectar
        if pendiente { guardarBorrador() } else { borrarBorrador() }
        if fase == .lista { programar() }
    }

    func agregarLocal(_ local: String) {
        guard fase == .lista, !local.isEmpty, !texto.contains(local) else { return }
        editar(texto.isEmpty ? local : texto + "\n" + local)
    }

    func actualizar() {
        guard conectada, !ocupado else { return }
        ocupado = true
        GuionNotas.ejecutar("leer", id: idNota) { [weak self] r in
            guard let self else { return }
            self.ocupado = false
            switch r {
            case .success(let v) where v.estado == "ok": self.recibir(v)
            // Un sondeo que no responde no debe cambiar el editor: se reintenta en el siguiente
            case .failure(.otro): break
            default: self.fallar(r)
            }
        }
    }

    func abrirEnNotas() {
        let abrirApp = {
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Notes") else { return }
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
        }
        guard conectada else { abrirApp(); return }
        guardar()
        GuionNotas.ejecutar("mostrar", id: idNota) { r in
            if case .success(let v) = r, v.estado == "ok" { return }
            abrirApp()
        }
    }

    func abrirAjustes() {
        if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
            NSWorkspace.shared.open(u)
        }
    }

    // Conflicto: se toma lo de Notas y lo escrito aquí queda en el portapapeles
    func usarLaDeNotas() {
        guard fase == .conflicto else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(texto, forType: .string)
        aceptar(remoto, HTMLNota.texto(remoto))
        fase = puedeJuntar ? .lista : .soloLectura(remotoAdjuntos > 0 ? "Tiene adjuntos: edítala en Notas" : "Tiene formato: edítala en Notas")
    }

    // Conflicto: se conservan las dos versiones, una debajo de la otra
    func juntar() {
        guard fase == .conflicto, puedeJuntar else { return }
        let suyo = HTMLNota.texto(remoto)
        base = remoto; sincronizado = suyo
        texto = suyo + "\n\n--- desde el notch ---\n" + texto
        guardarBorrador()
        fase = .lista
        guardar()
    }

    var puedeJuntar: Bool { remotoAdjuntos == 0 && HTMLNota.esLisa(remoto) }

    // Solo para --captura: pinta un estado de ejemplo sin tocar Notas
    func muestra(_ f: Fase, _ t: String) {
        guard modoCaptura else { return }
        texto = t; sincronizado = t; fase = f
    }

    private func aceptar(_ html: String, _ nuevoTexto: String) {
        base = html; sincronizado = nuevoTexto
        if texto != nuevoTexto { texto = nuevoTexto }
        borrarBorrador()
    }

    private func recibir(_ v: GuionNotas.Respuesta) {
        let suyo = HTMLNota.texto(v.cuerpo)
        let lisa = v.adjuntos == 0 && HTMLNota.esLisa(v.cuerpo)
        let mismoTexto = HTMLNota.normalizar(suyo) == HTMLNota.normalizar(texto)
        if pendiente && !mismoTexto {
            if v.cuerpo == base && lisa { fase = .lista; programar() }   // solo hay cambios míos
            else { remoto = v.cuerpo; remotoAdjuntos = v.adjuntos; espera?.cancel(); fase = .conflicto }
            return
        }
        if mismoTexto {
            // Mismo contenido: se renueva la base sin mover el cursor
            base = v.cuerpo; sincronizado = texto
            borrarBorrador()
        } else {
            aceptar(v.cuerpo, suyo)
        }
        fase = lisa ? .lista : .soloLectura(v.adjuntos > 0 ? "Tiene adjuntos: edítala en Notas" : "Tiene formato: edítala en Notas")
    }

    private func guardarBorrador() {
        guard pendiente else { return }
        ud.set(texto, forKey: "notasAppleBorrador")
        ud.set(base, forKey: "notasAppleBorradorBase")
    }

    private func borrarBorrador() {
        ud.removeObject(forKey: "notasAppleBorrador")
        ud.removeObject(forKey: "notasAppleBorradorBase")
    }

    private func programar() {
        espera?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.guardar() }
        espera = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: w)
    }

    private func guardar() {
        espera?.cancel()
        guard fase == .lista, pendiente else { return }
        guard !ocupado else { programar(); return }
        ocupado = true; guardando = true
        let enviado = texto
        GuionNotas.ejecutar("escribir", id: idNota, esperado: base, nuevo: HTMLNota.html(enviado)) { [weak self] r in
            guard let self else { return }
            self.ocupado = false; self.guardando = false
            switch r {
            case .success(let v) where v.estado == "ok":
                self.base = v.cuerpo; self.sincronizado = enviado
                if self.pendiente { self.guardarBorrador(); self.programar() }
                else {
                    self.borrarBorrador()
                }
            case .success(let v) where v.estado == "cambiada": self.recibir(v)
            default: self.fallar(r)
            }
        }
    }

    private func fallar(_ r: Result<GuionNotas.Respuesta, GuionNotas.Fallo>) {
        guardarBorrador()
        espera?.cancel()
        switch r {
        case .failure(.denegado): fase = .denegada
        case .failure(.otro(let m)): fase = .error(m)
        case .success(let v):
            switch v.estado {
            case "duplicada": fase = .error("Hay varias notas \"NotchCris\": deja solo una")
            case "bloqueada": fase = .error("La nota está bloqueada con contraseña")
            default: idNota = ""; fase = .error("No encuentro la nota (¿borrada o renombrada?)")
            }
        }
    }
}

// MARK: - Vista

struct VistaNotasApple: View {
    @ObservedObject var n: NotasApple
    @Binding var local: String   // la nota local de siempre; nunca se borra

    var body: some View {
        VStack(spacing: 6) {
            editor
            barra.frame(height: 22)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { n.aparecer() }
        .onDisappear { n.ocultar() }
    }

    @ViewBuilder private var editor: some View {
        Group {
            if case .soloLectura = n.fase {
                ScrollView {
                    Text(n.texto).font(.system(size: 13)).foregroundStyle(.white.opacity(0.85))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 5)
                }
            } else if !n.conectada && n.fase != .desconectada && !n.texto.isEmpty {
                ScrollView {
                    Text(n.texto).font(.system(size: 13)).foregroundStyle(.white.opacity(0.85))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 5)
                }
            } else {
                TextEditor(text: n.conectada ? Binding(get: { n.texto }, set: { n.editar($0) }) : $local)
                    .font(.system(size: 13)).scrollContentBackground(.hidden)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.white.opacity(0.10)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .stroke(.white.opacity(0.18), lineWidth: 0.8).allowsHitTesting(false))
    }

    private var barra: some View {
        HStack(spacing: 6) {
            estado.font(.system(size: 10, weight: .medium)).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 4)
            switch n.fase {
            case .desconectada: boton("Conectar con Notas") { n.conectar() }
            case .conectando: ProgressView().controlSize(.mini)
            case .denegada:
                boton("Ajustes") { n.abrirAjustes() }
                boton("Reintentar") { n.conectar() }
            case .error: boton("Reintentar") { n.conectar() }
            case .conflicto:
                boton("Usar la de Notas") { n.usarLaDeNotas() }
                if n.puedeJuntar { boton("Juntar") { n.juntar() } }
            case .lista:
                if !local.isEmpty && !n.texto.contains(local) { boton("Copiar local") { n.agregarLocal(local) } }
                botonIcono("arrow.clockwise", "Actualizar") { n.actualizar() }
                botonIcono("xmark.circle", "Desconectar (usar nota local)") { n.desconectar() }
            case .soloLectura:
                botonIcono("arrow.clockwise", "Actualizar") { n.actualizar() }
                botonIcono("xmark.circle", "Desconectar (usar nota local)") { n.desconectar() }
            }
            boton("Abrir en Notas") { n.abrirEnNotas() }
        }
    }

    private var estado: Text {
        let gris = Color.white.opacity(0.55)
        switch n.fase {
        case .desconectada: return Text("Nota local").foregroundColor(gris)
        case .conectando: return Text("Conectando…").foregroundColor(gris)
        case .lista: return Text(n.guardando ? "Guardando…" : "Notas · NotchCris").foregroundColor(gris)
        case .conflicto: return Text("Cambió en Notas").foregroundColor(.orange)
        case .denegada: return Text("Sin permiso para Notas").foregroundColor(.orange)
        case .soloLectura(let m), .error(let m): return Text(m).foregroundColor(.orange)
        }
    }

    private func boton(_ titulo: String, _ accion: @escaping () -> Void) -> some View {
        Button(action: accion) {
            Text(titulo).font(.system(size: 10, weight: .semibold)).foregroundStyle(.white)
                .fixedSize()
                .padding(.horizontal, 9).frame(height: 20)
                .background(Capsule().fill(.white.opacity(0.14)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func botonIcono(_ icono: String, _ ayuda: String, _ accion: @escaping () -> Void) -> some View {
        Button(action: accion) {
            Image(systemName: icono).font(.system(size: 10, weight: .bold)).foregroundStyle(.white.opacity(0.7))
                .frame(width: 20, height: 20).background(Circle().fill(.white.opacity(0.14)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(ayuda)
    }
}
