import AppKit
import SwiftUI
import UserNotifications

struct Linea: Identifiable {
    let id: Int
    let t: Double
    let texto: String
}

private let idMusic = "com.apple.Music"
private let idSpotify = "com.spotify.client"

// Los avisos de los reproductores se entregan al instante: esta app casi nunca esta "activa"
// y, con el modo por defecto, macOS los retendria
private final class AvisosReproductor: NSObject {
    var alAvisar: ((_ app: String, _ sonando: Bool) -> Void)?
    override init() {
        super.init()
        for n in ["com.apple.Music.playerInfo", "com.spotify.client.PlaybackStateChanged"] {
            DistributedNotificationCenter.default().addObserver(self, selector: #selector(aviso(_:)), name: .init(n),
                                                                object: nil, suspensionBehavior: .deliverImmediately)
        }
    }
    @objc private func aviso(_ n: Notification) {
        let app = n.name.rawValue.hasPrefix("com.spotify") ? idSpotify : idMusic
        let sonando = n.userInfo?["Player State"] as? String == "Playing"
        DispatchQueue.main.async { [weak self] in self?.alAvisar?(app, sonando) }
    }
}

private struct EstadoPista {
    var app = "", titulo = "", artista = "", album = ""
    var duracion = 0.0, posicion = 0.0, volumen = 50.0
    var sonando = false, aleatorio = false, repetir = false, repetirUna = false
    var urlArte = ""      // solo Spotify
    var leido = Date()
}

final class Musica: ObservableObject {
    @Published var titulo = ""
    @Published var artista = ""
    @Published var duracion: Double = 0
    @Published var posicion: Double = 0
    @Published var sonando = false
    @Published var album = ""
    @Published var aleatorio = false
    @Published var repetir = false
    @Published var repetirUna = false   // true: repite solo la cancion (icono repeat.1)
    @Published var volumen: Double = 50
    var appID: String { app }
    // Nombre del reproductor que macOS no deja controlar ("" si todo esta bien)
    @Published var sinPermiso = ""
    @Published var caratula: NSImage?
    @Published var difusa: NSImage?
    @Published var color = Musica.colorBase
    @Published var paleta: [Color] = Musica.paletaBase   // 4 tonos de la caratula para el fondo
    @Published var letra: [Linea] = []
    private var app = ""
    private var clave = ""
    private var congelada = false   // solo para las capturas por modelo de Mac
    func ejemplo() {
        congelada = true
        app = idSpotify; sinPermiso = ""
        titulo = "Canción de ejemplo"; artista = "Artista"; album = ""
        duracion = 214; posicion = 74; sonando = true; volumen = 60
        anclaPos = 74; anclaFecha = Date()
        caratula = nil; difusa = nil; color = Musica.colorBase
        letra = ["Aquí va la letra de la canción", "cada línea avanza sola", "esta es la que suena ahora",
                 "la siguiente espera abajo", "y la pantalla sigue encendida", "hasta que termine el tema"]
            .enumerated().map { Linea(id: $0.offset, t: Double($0.offset) * 30, texto: $0.element) }
    }
    private var timer: Timer?
    // Cancion en curso: las respuestas atrasadas de otra se descartan
    private var serie = 0
    private var arteListo = 0               // serie que ya tiene la caratula del reproductor
    private var arteProvisional = 0         // serie que muestra una caratula de iTunes
    private var urlArte = ""
    private var ultimoEnSonar = ""          // el ultimo que aviso que empezo a sonar
    private let avisos = AvisosReproductor()
    private var datosArte: Data?            // bytes de la caratula publicada
    private var letraSinDuracion = false    // falta repetir la busqueda cuando llegue la duracion
    private var letraExacta = false         // la letra mostrada se eligio conociendo la duracion
    // Lecturas vacias seguidas antes de limpiar
    private var vacios = 0
    private var vacioDesde = Date.distantPast

    static let colorBase = Color(red: 0.45, green: 0.35, blue: 0.95)
    // Tonos neutros y oscuros mientras no hay caratula
    static let paletaBase = [Color(red: 0.24, green: 0.21, blue: 0.30), Color(red: 0.17, green: 0.19, blue: 0.27),
                             Color(red: 0.14, green: 0.13, blue: 0.18), Color(red: 0.22, green: 0.17, blue: 0.23)]

    // Posicion interpolada entre lecturas
    private var anclaPos = 0.0
    private var anclaFecha = Date()
    private var tics = 0
    // AppleScript: siempre fuera del hilo principal (osascript en una cola en serie).
    // El permiso de Automatizacion se sigue atribuyendo a la app, que es quien lanza el proceso
    private static let cola = DispatchQueue(label: "pe.cris.notchcris.applescript", qos: .userInitiated)
    private var consultando = false         // no se solapan lecturas
    private var otraLectura = false         // llego un aviso mientras se leia
    private var epoca = 0                   // una orden invalida las lecturas anteriores a ella
    private var ordenesPendientes = 0
    private var dormido = false             // pantallas apagadas: no se consulta nada
    private var fallos = 0
    private var pausaHasta = Date.distantPast
    // Volumen
    private var volumenHasta = Date.distantPast

    var hayPista: Bool { !titulo.isEmpty }
    // Falta el permiso y no hay nada sonando que mostrar
    var avisarPermiso: Bool { !sinPermiso.isEmpty && !hayPista }
    var lineaActual: Int { letra.lastIndex { $0.t <= posicion + 0.3 } ?? -1 }

    init() {
        arrancarReloj()
        seguirVolumen()
        // Los reproductores avisan al cambiar de cancion o pausar: asi se actualiza al instante
        avisos.alAvisar = { [weak self] id, suena in
            guard let self else { return }
            if suena { self.ultimoEnSonar = id }
            self.pausaHasta = .distantPast
            self.leer()
        }
        let centro = NSWorkspace.shared.notificationCenter
        centro.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            self?.dormido = true
            self?.timer?.invalidate()
            self?.timer = nil
        }
        centro.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.dormido = false
            self.pausaHasta = .distantPast
            self.arrancarReloj()
            self.leer()
        }
    }

    private func arrancarReloj() {
        timer?.invalidate()
        let t = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in self?.tic() }
        t.tolerance = 0.03
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tic() {
        tics += 1
        seguirVolumen()
        if tics % (sonando || vacios > 0 ? 5 : 10) == 0 { leer() }
        guard sonando else { return }
        var p = anclaPos + Date().timeIntervalSince(anclaFecha)
        if duracion > 0 { p = min(p, duracion) }
        avanzar(p)
    }

    // Una correccion pequena hacia atras no retrocede la letra: se espera a que el reloj la alcance
    private func avanzar(_ p: Double) {
        if p >= posicion || posicion - p >= 0.7 { fijar(\.posicion, p) }
    }

    private func abierta(_ id: String) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty
    }

    private static var denegado = false     // ultimo error -1743; solo desde `cola`

    // Ejecuta un AppleScript en un proceso aparte, con doble limite de tiempo.
    // Bloquea: llamar solo desde `cola`. nil = error o tiempo agotado
    private static func osascript(_ fuente: String, limite: Int = 2) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", "with timeout of \(limite) seconds\n\(fuente)\nend timeout"]
        let salida = Pipe()
        p.standardOutput = salida
        let errores = Pipe()
        p.standardError = errores
        do { try p.run() } catch { return nil }
        let corte = DispatchWorkItem { if p.isRunning { kill(p.processIdentifier, SIGKILL) } }
        DispatchQueue.global().asyncAfter(deadline: .now() + .seconds(limite + 3), execute: corte)
        let datos = salida.fileHandleForReading.readDataToEndOfFile()
        let error = String(data: errores.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        p.waitUntilExit()
        corte.cancel()
        denegado = error.contains("-1743")
        guard p.terminationStatus == 0, var r = String(data: datos, encoding: .utf8) else { return nil }
        if r.hasSuffix("\n") { r.removeLast() }
        return r
    }

    private static func consulta(_ id: String) -> String {
        let spotify = id == idSpotify
        let alea = spotify ? "shuffling" : "shuffle enabled"
        let rep = spotify ? "set r to repeating" : "set r to (song repeat is not off)\nset u to (song repeat is one)"
        let arte = spotify ? "set au to (artwork url of t) as text" : ""
        // "is running" evita reabrir el reproductor si se acaba de cerrar.
        // Se devuelve un texto con un separador que no aparece en los titulos
        return """
        set sp to character id 31
        if application id "\(id)" is not running then return ""
        tell application id "\(id)"
            if player state is stopped then return ""
            set t to current track
            set a to false
            set r to false
            set u to false
            set v to 50
            set al to ""
            set d to 0
            set pp to 0
            set au to ""
            try
                \(arte)
            end try
            try
                set al to (album of t) as text
            end try
            try
                set d to (duration of t) as text
            end try
            try
                set pp to (player position) as text
            end try
            try
                set a to \(alea)
            end try
            try
                \(rep)
            end try
            try
                set v to sound volume
            end try
            return (name of t) & sp & (artist of t) & sp & al & sp & d & sp & pp & sp & ((player state is playing) as text) & sp & (a as text) & sp & (r as text) & sp & (u as text) & sp & (v as text) & sp & au
        end tell
        """
    }

    // nil = error al consultar; .some(nil) = reproductor detenido. Bloquea: solo desde `cola`
    private static func estado(_ id: String) -> EstadoPista?? {
        let antes = Date()
        guard let r = osascript(consulta(id)) else { return nil }
        let d = r.components(separatedBy: "\u{1F}")
        guard d.count == 11 else { return .some(nil) }
        // El texto de un numero puede traer coma decimal segun la region
        func num(_ i: Int) -> Double {
            let x = Double(d[i].replacingOccurrences(of: ",", with: ".")) ?? 0
            return x.isFinite ? x : 0
        }
        var e = EstadoPista()
        e.app = id
        e.titulo = d[0]; e.artista = d[1]; e.album = d[2]
        e.duracion = id == idSpotify ? num(3) / 1000 : num(3)
        e.posicion = num(4)
        e.sonando = d[5] == "true"; e.aleatorio = d[6] == "true"
        e.repetir = d[7] == "true"; e.repetirUna = d[8] == "true"
        e.volumen = num(9)
        e.urlArte = d[10] == "missing value" ? "" : d[10]
        e.leido = antes.addingTimeInterval(Date().timeIntervalSince(antes) / 2)
        return .some(e.titulo.isEmpty ? nil : e)
    }

    private func fijar<T: Equatable>(_ k: ReferenceWritableKeyPath<Musica, T>, _ v: T) {
        if self[keyPath: k] != v { self[keyPath: k] = v }
    }

    // Se llama en el hilo principal: consulta en segundo plano y publica al volver
    func leer() {
        guard !congelada, !dormido, Date() >= pausaHasta else { return }
        if consultando { otraLectura = true; return }
        // Primero el reproductor actual, para no saltar al otro cuando ambos estan en pausa
        let actual = app, reciente = ultimoEnSonar
        func rango(_ id: String) -> Int { id == reciente ? 0 : id == actual ? 1 : 2 }
        let candidatas = [idSpotify, idMusic].filter(abierta).sorted { rango($0) < rango($1) }
        if candidatas.isEmpty { fijar(\.sinPermiso, ""); publicar(nil, huboError: false); return }
        consultando = true
        let antes = epoca, mostrando = !clave.isEmpty
        Musica.cola.async { [weak self] in
            var elegido: EstadoPista?
            var huboError = false
            var falloActual = false
            var negado = ""
            for id in candidatas {
                guard let r = Musica.estado(id) else {
                    huboError = true
                    if id == actual { falloActual = true }
                    if Musica.denegado { negado = id == idSpotify ? "Spotify" : "Música" }
                    continue
                }
                // "Detenido" un instante entre canciones: no saltar al otro reproductor
                guard let e = r else { if id == actual && mostrando { falloActual = true }; continue }
                if elegido == nil || e.sonando { elegido = e }
                if e.sonando { break }
            }
            // Si el actual fallo un momento, no se salta a otro que ni siquiera suena
            if falloActual && elegido?.sonando != true { elegido = nil }
            DispatchQueue.main.async {
                guard let self else { return }
                self.consultando = false
                let repetirLectura = self.otraLectura || antes != self.epoca
                self.otraLectura = false
                self.fijar(\.sinPermiso, negado)
                // Lo leido antes de una orden ya no vale
                if antes == self.epoca { self.publicar(elegido, huboError: huboError) }
                if repetirLectura { self.leer() }
            }
        }
    }

    private func publicar(_ elegido: EstadoPista?, huboError: Bool) {
        guard let e = elegido else {
            // Si se cerro el reproductor se limpia ya
            if !app.isEmpty && !abierta(app) { limpiar(); return }
            if huboError {
                // Fallo pasajero: se conserva lo mostrado; si persiste, se limpia y se espera
                fallos += 1
                if fallos < 8 { return }
                pausaHasta = Date().addingTimeInterval(5)
            } else if !clave.isEmpty {
                // Entre cancion y cancion el reproductor puede decir "detenido" un instante.
                // Los avisos pueden leer dos veces seguidas: ademas debe pasar un momento
                if vacios == 0 { vacioDesde = Date() }
                vacios += 1
                if vacios < 3 || Date().timeIntervalSince(vacioDesde) < 8 { return }
            }
            limpiar()
            return
        }
        fallos = 0
        vacios = 0
        app = e.app
        // Sin el album: en streaming llega tarde y reiniciaria la cancion
        let nueva = [e.app, e.titulo, e.artista].joined(separator: "|")
        let cambio = nueva != clave
        fijar(\.titulo, e.titulo)
        fijar(\.artista, e.artista)
        fijar(\.album, e.album)
        fijar(\.duracion, e.duracion)
        anclaPos = e.posicion
        anclaFecha = e.leido
        if cambio { fijar(\.posicion, e.posicion) } else { avanzar(e.posicion) }
        fijar(\.sonando, e.sonando)
        fijar(\.aleatorio, e.aleatorio)
        fijar(\.repetir, e.repetir)
        fijar(\.repetirUna, e.repetirUna)
        let otraArte = !cambio && e.urlArte != urlArte && !e.urlArte.isEmpty
        urlArte = e.urlArte
        if cambio {
            clave = nueva
            serie += 1
            let n = serie
            // La letra se borra ya; la caratula anterior se queda hasta que llegue la nueva
            if !letra.isEmpty { letra = [] }
            letraExacta = false
            letraSinDuracion = e.duracion <= 0
            // En el siguiente ciclo, para que el titulo se pinte primero
            DispatchQueue.main.async { [weak self] in
                guard let self, self.serie == n else { return }
                self.buscarLetra(n)
            }
            // Un poco despues, para no frenar la animacion del cambio
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                guard let self, self.serie == n else { return }
                self.buscarCaratula(n)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in self?.sinArte(n) }
        } else {
            if letraSinDuracion && e.duracion > 0 {
                letraSinDuracion = false
                buscarLetra(serie)
            }
            if otraArte { arteListo = 0; buscarCaratula(serie) }
        }
    }

    private func limpiar() {
        clave = ""; anclaPos = 0; vacios = 0; urlArte = ""
        serie += 1
        datosArte = nil
        fijar(\.titulo, ""); fijar(\.artista, ""); fijar(\.album, "")
        fijar(\.duracion, 0); fijar(\.posicion, 0); fijar(\.sonando, false)
        fijar(\.aleatorio, false); fijar(\.repetir, false); fijar(\.repetirUna, false)
        if caratula != nil { caratula = nil }
        if difusa != nil { difusa = nil }
        if !letra.isEmpty { letra = [] }
        fijar(\.color, Musica.colorBase)
        fijar(\.paleta, Musica.paletaBase)
    }

    func orden(_ o: String) {
        let id = app
        // Si el reproductor no responde no se acumulan ordenes
        guard !id.isEmpty, abierta(id), ordenesPendientes < 4 else { return }
        ordenesPendientes += 1
        epoca += 1
        adelantar(o)
        pausaHasta = .distantPast
        Musica.cola.async { [weak self] in
            _ = Musica.osascript("if application id \"\(id)\" is running then tell application id \"\(id)\" to \(o)")
            DispatchQueue.main.async {
                guard let self else { return }
                self.ordenesPendientes -= 1
                self.epoca += 1
                self.pausaHasta = .distantPast
                self.leer()
            }
        }
    }

    // Al saltar en la barra o en la letra, la posicion cambia ya, sin esperar la lectura
    private func adelantar(_ o: String) {
        let prefijo = "set player position to "
        guard o.hasPrefix(prefijo) else { return }
        let x = o.dropFirst(prefijo.count).trimmingCharacters(in: CharacterSet(charactersIn: "() "))
        let partes = x.components(separatedBy: "/").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        guard let n = partes.first else { return }
        let destino = partes.count == 2 && partes[1] != 0 ? n / partes[1] : n
        anclaPos = destino
        anclaFecha = Date()
        posicion = destino
    }

    func alternarAleatorio() {
        let p = app == idSpotify ? "shuffling" : "shuffle enabled"
        orden("set \(p) to not \(p)")
        if !app.isEmpty { aleatorio.toggle() }   // respuesta inmediata; la lectura confirma
    }

    // Apple Music: apagado -> todas -> una. Spotify: apagado <-> encendido
    func alternarRepetir() {
        guard !app.isEmpty else { return }
        if app == idSpotify {
            orden("set repeating to not repeating")
            repetir.toggle()
        } else {
            let nuevo = !repetir ? "all" : (repetirUna ? "off" : "one")
            orden("set song repeat to \(nuevo)")
            repetir = nuevo != "off"
            repetirUna = nuevo == "one"
        }
    }

    func ponerVolumen(_ v: Double) {
        guard v.isFinite else { return }
        let n = min(100, max(0, v.rounded()))
        volumenHasta = Date().addingTimeInterval(0.4)
        volumen = n
        VolumenMac.poner(n)
    }

    // Sigue a las teclas de volumen y al Centro de control
    private func seguirVolumen() {
        guard Date() >= volumenHasta, let v = VolumenMac.leer() else { return }
        fijar(\.volumen, v)
    }

    // MARK: Caratula y color

    private static func url(_ base: String, _ q: [String: String]) -> URL {
        var c = URLComponents(string: base)!
        c.queryItems = q.map { URLQueryItem(name: $0.key, value: $0.value) }
        // "+" se interpretaria como espacio en el servidor
        c.percentEncodedQuery = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return c.url!
    }

    private static func json(_ u: URL, _ fin: @escaping (Any?) -> Void) {
        var r = URLRequest(url: u, timeoutInterval: 12)
        r.setValue("NotchCris/1.0", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: r) { d, resp, _ in
            guard let d, (resp as? HTTPURLResponse)?.statusCode == 200 else { fin(nil); return }
            fin(try? JSONSerialization.jsonObject(with: d))
        }.resume()
    }

    // Momentos de los reintentos en Music, contados desde el cambio de cancion
    private static let intentosArte = [0.5, 1.0, 3.0, 7.0]

    // Primero la del propio reproductor: Spotify da su direccion y Music los datos de la imagen
    private func buscarCaratula(_ n: Int, intento: Int = 0) {
        guard serie == n, arteListo != n else { return }
        if app == idSpotify {
            var dir = urlArte
            if dir.hasPrefix("http://") { dir = "https://" + dir.dropFirst(7) }
            guard let u = URL(string: dir), u.scheme == "https" else { reintentarCaratula(n, intento: intento); return }
            let pedida = urlArte
            URLSession.shared.dataTask(with: URLRequest(url: u, timeoutInterval: 12)) { [weak self] datos, _, _ in
                let img = datos.flatMap { NSImage(data: $0) }
                DispatchQueue.main.async {
                    guard let self, self.serie == n, self.urlArte == pedida else { return }
                    if let img, let datos { self.aplicar(img, datos, n, definitiva: true) }
                    else { self.reintentarCaratula(n, intento: intento) }
                }
            }.resume()
            return
        }
        guard abierta(idMusic), !dormido else { reintentarCaratula(n, intento: intento); return }
        let t = titulo, a = artista
        Musica.cola.async { [weak self] in
            let arte = Musica.arteDeMusic(titulo: t, artista: a)
            DispatchQueue.main.async {
                guard let self, self.serie == n, self.arteListo != n else { return }
                if let (img, datos) = arte { self.aplicar(img, datos, n, definitiva: true) }
                else { self.reintentarCaratula(n, intento: intento) }
            }
        }
    }

    private func reintentarCaratula(_ n: Int, intento: Int) {
        // En streaming la caratula puede tardar: se reintenta y, mientras, se busca en iTunes
        if intento == 1 { buscarEnItunes(n) }
        let t = Musica.intentosArte
        guard intento + 1 < t.count else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + (t[intento + 1] - t[intento])) { [weak self] in
            self?.buscarCaratula(n, intento: intento + 1)
        }
    }

    // La imagen pasa por un archivo temporal. Se comprueban nombre y artista para no
    // tomar la de otra cancion. Bloquea: solo desde `cola`
    private static func arteDeMusic(titulo: String, artista: String) -> (NSImage, Data)? {
        let ruta = FileManager.default.temporaryDirectory
            .appendingPathComponent("notchcris-arte-\(ProcessInfo.processInfo.processIdentifier)")
        defer { try? FileManager.default.removeItem(at: ruta) }
        let fuente = """
        if application id "com.apple.Music" is not running then return ""
        tell application id "com.apple.Music"
            set t to current track
            set n to name of t
            set ar to artist of t
            set d to raw data of artwork 1 of t
        end tell
        set f to open for access (POSIX file "\(ruta.path)") with write permission
        try
            set eof f to 0
            write d to f
            close access f
        on error
            close access f
            return ""
        end try
        return n & (character id 31) & ar
        """
        guard let r = osascript(fuente, limite: 3), r == "\(titulo)\u{1F}\(artista)",
              let datos = try? Data(contentsOf: ruta), let img = NSImage(data: datos) else { return nil }
        return (img, datos)
    }

    // Primer artista, sin mayusculas ni tildes
    private static func principal(_ a: String) -> String {
        a.components(separatedBy: CharacterSet(charactersIn: ",&;"))[0]
            .trimmingCharacters(in: .whitespaces)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    // Respaldo para lo que el reproductor no da (radio, archivos locales)
    private func buscarEnItunes(_ n: Int) {
        let u = Musica.url("https://itunes.apple.com/search", ["term": "\(artista) \(Musica.limpiar(titulo))", "entity": "song", "limit": "15"])
        let buscado = Musica.principal(artista)
        let disco = Musica.principal(album), cancion = Musica.principal(Musica.limpiar(titulo))
        Musica.json(u) { [weak self] j in
            let res = (j as? [String: Any])?["results"] as? [[String: Any]] ?? []
            // Solo del mismo artista: es preferible no mostrar caratula a mostrar la de otro.
            // Entre ellas gana el mismo album y despues el mismo titulo
            func puntos(_ d: [String: Any]) -> Int {
                let a = Musica.principal((d["collectionName"] as? String) ?? "")
                let t = Musica.principal(Musica.limpiar((d["trackName"] as? String) ?? ""))
                return (!disco.isEmpty && a == disco ? 2 : 0) + (t == cancion ? 1 : 0)
            }
            let propias = res.filter { Musica.principal(($0["artistName"] as? String) ?? "") == buscado }
            let r = propias.enumerated().max { (puntos($0.element), -$0.offset) < (puntos($1.element), -$1.offset) }?.element
            guard let s = r?["artworkUrl100"] as? String,
                  let grande = URL(string: s.replacingOccurrences(of: "100x100", with: "600x600")) else { return }
            URLSession.shared.dataTask(with: grande) { datos, _, _ in
                guard let datos, let img = NSImage(data: datos) else { return }
                DispatchQueue.main.async { self?.aplicar(img, datos, n, definitiva: false) }
            }.resume()
        }
    }

    // No hay caratula (todavia): se quita la anterior. Si llega despues, se aplica igual
    private func sinArte(_ n: Int) {
        guard serie == n, arteListo != n, arteProvisional != n else { return }
        datosArte = nil
        if caratula != nil { caratula = nil }
        if difusa != nil { difusa = nil }
        fijar(\.color, Musica.colorBase)
        fijar(\.paleta, Musica.paletaBase)
    }

    private static let contextoCI = CIContext()

    // El desenfoque y el color se calculan fuera del hilo principal
    // definitiva: la del reproductor. La de iTunes nunca la pisa
    private func aplicar(_ img: NSImage, _ datos: Data, _ n: Int, definitiva: Bool) {
        guard serie == n, arteListo != n else { return }
        if definitiva { arteListo = n } else { arteProvisional = n }
        // Misma imagen (mismo album): no se toca nada, asi no se repite la animacion
        if datos == datosArte && caratula != nil { return }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var borrosa: NSImage?
            var tono = Musica.colorBase
            var tonos = Musica.paletaBase
            if let c = img.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                let original = CIImage(cgImage: c)
                let escala = min(1, 300 / max(original.extent.width, 1))
                let ci = original.transformed(by: CGAffineTransform(scaleX: escala, y: escala))
                let salida = ci.clampedToExtent()
                    .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: ci.extent.width / 12])
                    .cropped(to: ci.extent)
                if let r = Musica.contextoCI.createCGImage(salida, from: ci.extent) { borrosa = NSImage(cgImage: r, size: img.size) }
                tono = Musica.colorDominante(c)
                tonos = Musica.paletaDe(c)
            }
            DispatchQueue.main.async {
                guard let self, self.serie == n, definitiva || self.arteListo != n else { return }
                // Todo a la vez, para una sola transicion
                self.datosArte = datos
                self.caratula = img
                self.difusa = borrosa
                self.color = tono
                self.paleta = tonos
            }
        }
    }

    // Tono con mas presencia (no el promedio, que sale pardo), con saturacion y brillo suaves
    static func colorDominante(_ img: CGImage) -> Color {
        let n = 32
        var px = [UInt8](repeating: 0, count: n * n * 4)
        let ok = px.withUnsafeMutableBytes { b -> Bool in
            guard let ctx = CGContext(data: b.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: n, height: n))
            return true
        }
        guard ok else { return colorBase }
        var peso = [Double](repeating: 0, count: 24), x = peso, y = peso, sat = peso
        for i in stride(from: 0, to: px.count, by: 4) {
            let r = Double(px[i]) / 255, g = Double(px[i + 1]) / 255, b = Double(px[i + 2]) / 255
            let maximo = max(r, g, b), delta = maximo - min(r, g, b)
            guard maximo > 0.18, delta / maximo > 0.18 else { continue }
            var h: Double
            if maximo == r { h = (g - b) / delta }
            else if maximo == g { h = (b - r) / delta + 2 }
            else { h = (r - g) / delta + 4 }
            h /= 6
            if h < 0 { h += 1 }
            let s = delta / maximo, w = s * maximo, c = min(23, Int(h * 24))
            peso[c] += w
            x[c] += w * cos(h * 2 * .pi); y[c] += w * sin(h * 2 * .pi)
            sat[c] += w * s
        }
        // Caratulas en blanco y negro: gris azulado claro
        guard peso.reduce(0, +) > Double(n * n) * 0.02 else { return Color(hue: 0.62, saturation: 0.12, brightness: 0.9) }
        func vecinos(_ a: [Double], _ i: Int) -> Double { a[(i + 23) % 24] + a[i] + a[(i + 1) % 24] }
        let m = (0..<24).max { vecinos(peso, $0) < vecinos(peso, $1) } ?? 0
        var h = atan2(vecinos(y, m), vecinos(x, m)) / (2 * .pi)
        if h < 0 { h += 1 }
        let s = vecinos(sat, m) / max(vecinos(peso, m), 0.0001)
        return Color(hue: h, saturation: min(0.65, max(0.38, s)), brightness: 0.94)
    }

    // Un tono por cuadrante de la caratula (arriba izq., arriba der., abajo izq., abajo der.),
    // oscurecido lo suficiente para que el texto blanco se lea incluso con portadas blancas
    static func paletaDe(_ img: CGImage) -> [Color] {
        let n = 32, mitad = 16
        var px = [UInt8](repeating: 0, count: n * n * 4)
        let ok = px.withUnsafeMutableBytes { b -> Bool in
            guard let ctx = CGContext(data: b.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: n, height: n))
            return true
        }
        guard ok else { return paletaBase }
        return (0..<4).map { q in
            // Se agrupa por tono para no mezclar colores opuestos (saldria pardo)
            var peso = [Double](repeating: 0, count: 12), r = peso, g = peso, b = peso
            var medio = (r: 0.0, g: 0.0, b: 0.0)
            for fila in 0..<mitad {
                for col in 0..<mitad {
                    let i = ((q / 2 * mitad + fila) * n + q % 2 * mitad + col) * 4
                    let cr = Double(px[i]) / 255, cg = Double(px[i + 1]) / 255, cb = Double(px[i + 2]) / 255
                    medio.r += cr; medio.g += cg; medio.b += cb
                    let maximo = max(cr, cg, cb), delta = maximo - min(cr, cg, cb)
                    guard maximo > 0.15, delta / maximo > 0.2 else { continue }
                    var h: Double
                    if maximo == cr { h = (cg - cb) / delta }
                    else if maximo == cg { h = (cb - cr) / delta + 2 }
                    else { h = (cr - cg) / delta + 4 }
                    if h < 0 { h += 6 }
                    let w = delta, c = min(11, Int(h * 2))   // delta = saturacion x brillo
                    peso[c] += w; r[c] += w * cr; g[c] += w * cg; b[c] += w * cb
                }
            }
            let total = Double(mitad * mitad)
            var rgb = (medio.r / total, medio.g / total, medio.b / total)
            let k = (0..<12).max { peso[$0] < peso[$1] } ?? 0
            if peso[k] > total * 0.015 { rgb = (r[k] / peso[k], g[k] / peso[k], b[k] / peso[k]) }
            return tonoFondo(rgb.0, rgb.1, rgb.2)
        }
    }

    private static func tonoFondo(_ r: Double, _ g: Double, _ b: Double) -> Color {
        let maximo = max(r, g, b), delta = maximo - min(r, g, b)
        let s = maximo > 0 ? delta / maximo : 0
        // Los grises siguen grises; los colores ganan un poco de vida sin chillar
        let sat = s < 0.12 ? s : min(0.72, max(0.35, s * 1.1))
        let brillo = min(0.48, max(0.18, maximo * 0.6))
        var h = 0.0
        if delta > 0 {
            if maximo == r { h = (g - b) / delta }
            else if maximo == g { h = (b - r) / delta + 2 }
            else { h = (r - g) / delta + 4 }
            h /= 6
            if h < 0 { h += 1 }
        }
        // Amarillos, verdes y cianes se perciben mas claros: se bajan segun su luminancia
        func canal(_ desfase: Double) -> Double {
            let x = (desfase + h * 6).truncatingRemainder(dividingBy: 6)
            return brillo * (1 - sat * max(0, min(1, min(x, 4 - x))))
        }
        let luma = 0.2126 * canal(5) + 0.7152 * canal(3) + 0.0722 * canal(1)
        return Color(hue: h, saturation: sat, brightness: brillo * min(1, 0.33 / max(luma, 0.001)))
    }

    // MARK: Letra

    // Quita "(from ...)", "(... Version)", "- Remastered 2011", etc.
    static func limpiar(_ t: String) -> String {
        let claves = "(from|version|versión|remaster(ed)?|feat\\.?|ft\\.|with|live|edit|mix|bonus|soundtrack|deluxe|mono|stereo|en vivo|en directo|remasterizad[oa])"
        var r = t.replacingOccurrences(of: "\\s*[\\(\\[][^\\)\\]]*\\b\(claves)(?![a-z])[^\\)\\]]*[\\)\\]]",
                                       with: "", options: [.regularExpression, .caseInsensitive])
        r = r.replacingOccurrences(of: "\\s+-\\s+[^-]*\\b\(claves)(?![a-z]).*$",
                                   with: "", options: [.regularExpression, .caseInsensitive])
        r = r.trimmingCharacters(in: .whitespaces)
        return r.isEmpty ? t : r
    }

    static func lineas(_ lrc: String) -> [Linea] {
        var marcas: [(Double, String)] = []
        for l in lrc.components(separatedBy: .newlines) {
            var resto = Substring(l)
            var tiempos: [Double] = []
            // Una linea puede traer varias marcas: [00:10.00][01:20.00]texto
            while resto.hasPrefix("["), let fin = resto.firstIndex(of: "]") {
                let marca = resto[resto.index(after: resto.startIndex)..<fin].split(separator: ":")
                guard marca.count == 2, let m = Double(marca[0]), let seg = Double(marca[1]) else { break }
                tiempos.append(m * 60 + seg)
                resto = resto[resto.index(after: fin)...]
            }
            let texto = resto.trimmingCharacters(in: .whitespaces)
            for t in tiempos { marcas.append((t, texto.isEmpty ? "♪" : texto)) }
        }
        return marcas.sorted { $0.0 < $1.0 }.enumerated().map { Linea(id: $0.offset, t: $0.element.0, texto: $0.element.1) }
    }

    static func descargarLetra(titulo: String, artista: String, duracion: Double, _ fin: @escaping ([Linea]) -> Void) {
        func sincronizada(_ d: [String: Any]) -> [Linea]? {
            guard let s = d["syncedLyrics"] as? String else { return nil }
            let l = lineas(s)
            return l.isEmpty ? nil : l
        }
        func diferencia(_ d: [String: Any]) -> Double {
            guard duracion > 0, let x = (d["duration"] as? NSNumber)?.doubleValue else { return 0 }
            return abs(x - duracion)
        }
        func buscar(_ consultas: [[String: String]]) {
            guard let q = consultas.first else { fin([]); return }
            json(url("https://lrclib.net/api/search", q)) { j in
                let validas = (j as? [[String: Any]] ?? [])
                    .filter { diferencia($0) <= 3 && sincronizada($0) != nil }
                if let mejor = validas.min(by: { diferencia($0) < diferencia($1) }), let l = sincronizada(mejor) {
                    fin(l)
                } else {
                    buscar(Array(consultas.dropFirst()))
                }
            }
        }
        json(url("https://lrclib.net/api/get", ["track_name": titulo, "artist_name": artista])) { j in
            if let d = j as? [String: Any], diferencia(d) <= 3, let l = sincronizada(d) { fin(l); return }
            let corto = limpiar(titulo)
            let principal = artista.components(separatedBy: CharacterSet(charactersIn: ",&;"))[0].trimmingCharacters(in: .whitespaces)
            var consultas = [["track_name": corto, "artist_name": artista]]
            if principal != artista && !principal.isEmpty { consultas.append(["track_name": corto, "artist_name": principal]) }
            consultas.append(["q": "\(principal) \(corto)"])
            buscar(consultas)
        }
    }

    private func buscarLetra(_ n: Int, reintento: Bool = false) {
        let exacta = duracion > 0
        Musica.descargarLetra(titulo: titulo, artista: artista, duracion: duracion) { [weak self] l in
            DispatchQueue.main.async {
                // Una respuesta sin duracion que llegue tarde no pisa a la exacta
                guard let self, self.serie == n else { return }
                if l.isEmpty && !reintento {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
                        guard let self, self.serie == n, self.letra.isEmpty else { return }
                        self.buscarLetra(n, reintento: true)
                    }
                }
                guard !l.isEmpty, exacta || !self.letraExacta else { return }
                self.letraExacta = exacta
                self.letra = l
            }
        }
    }
}

struct Tarea: Identifiable, Codable {
    var id = UUID()
    var texto: String
    var fecha: Date?
    var hecha = false
    var avisada = false
}

final class Datos: ObservableObject {
    @Published var tareas: [Tarea] = [] { didSet { guardarTareas() } }
    @Published var nota = UserDefaults.standard.string(forKey: "nota") ?? "" {
        didSet { if !modoCaptura { UserDefaults.standard.set(nota, forKey: "nota") } }
    }
    @Published var nueva = ""
    @Published var conHora = false {
        // La hora propuesta no debe quedarse en el pasado si la app lleva horas abierta
        didSet { if conHora && !oldValue && hora <= Date() { hora = Date().addingTimeInterval(3600) } }
    }
    @Published var hora = Date().addingTimeInterval(3600)
    @Published var aviso = ""
    @Published var restante = 0
    @Published var total = 0
    private var fin: Date?
    private var timer: Timer?
    private var numeroAviso = 0

    init() {
        if let d = UserDefaults.standard.data(forKey: "tareas"),
           let t = try? JSONDecoder().decode([Tarea].self, from: d) { tareas = t }
        if !modoCaptura { UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in } }
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.tic() }
        timer?.tolerance = 0.1
        RunLoop.main.add(timer!, forMode: .common)
    }

    private func guardarTareas() {
        guard !modoCaptura else { return }
        UserDefaults.standard.set(try? JSONEncoder().encode(tareas), forKey: "tareas")
    }

    func agregar() {
        let t = nueva.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        tareas.append(Tarea(texto: t, fecha: conHora ? hora : nil))
        nueva = ""; conHora = false
        hora = Date().addingTimeInterval(3600)
    }

    func iniciar(_ minutos: Int) {
        total = minutos * 60; restante = total
        fin = Date().addingTimeInterval(Double(total))
    }

    func parar() { fin = nil; restante = 0; total = 0 }

    var reloj: String { String(format: "%d:%02d", restante / 60, restante % 60) }

    private func tic() {
        if let f = fin {
            // Hacia arriba: llega a 0:00 justo al terminar, no medio segundo antes
            let r = max(0, Int(f.timeIntervalSinceNow.rounded(.up)))
            if r != restante { restante = r }
            if r == 0 { parar(); avisar("Se acabó el tiempo") }
        }
        guard !modoCaptura else { return }
        var pendientes: [String] = []
        var copia = tareas
        // Las importadas a Recordatorios ya las avisa Apple: no se repiten aquí
        let importadas = Set(UserDefaults.standard.stringArray(forKey: Recordatorios.claveImportadas) ?? [])
        for i in copia.indices {
            guard let f = copia[i].fecha, !copia[i].hecha, !copia[i].avisada,
                  !importadas.contains(copia[i].id.uuidString),
                  f.timeIntervalSinceNow <= 600 else { continue }
            copia[i].avisada = true
            pendientes.append((f.timeIntervalSinceNow < -60 ? "Pendiente: " : "Pronto: ") + copia[i].texto)
        }
        // Varios avisos a la vez se juntan para que ninguno tape a otro
        if !pendientes.isEmpty {
            tareas = copia
            avisar(pendientes.joined(separator: " · "))
        }
    }

    func avisar(_ texto: String) {
        aviso = texto
        numeroAviso += 1
        let numero = numeroAviso
        NSSound(named: "Glass")?.play()
        let c = UNMutableNotificationContent()
        c.title = "Nimbo"; c.body = texto; c.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil))
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self] in
            if self?.numeroAviso == numero { self?.aviso = "" }
        }
    }
}

final class Estado: ObservableObject {
    @Published var abierto = false
    @Published var pestana = 0
    @Published var bloqueado = false
    @Published var ambiente = false
    @Published var anchoNotch: CGFloat = 200
    @Published var altoNotch: CGFloat = 32
}
