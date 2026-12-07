// QbtBar — affiche dans la barre de menu la vitesse de transfert de qBittorrent
// (réception ↓ / émission ↑) et, en option, l'ETA du prochain téléchargement.
import AppKit
import ServiceManagement

// MARK: - Configuration

struct Config: Codable {
    var host: String
    var port: Int
    var username: String
    var password: String
    var https: Bool?
    var refreshSeconds: Double?

    var baseURL: URL? {
        URL(string: "\(https == true ? "https" : "http")://\(host):\(port)")
    }
}

enum ConfigStore {
    static let dir = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/QbtBar")
    static let file = dir.appendingPathComponent("config.json")
    static let mmqbtFile = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/MMqBt/qbt_settings.json")

    /// Lit la config ; à la première ouverture, reprend celle de MMqBt si elle existe.
    static func load() -> Config? {
        if let data = try? Data(contentsOf: file),
           let cfg = try? JSONDecoder().decode(Config.self, from: data) {
            return cfg
        }
        var cfg = Config(host: "localhost", port: 8080, username: "admin", password: "", https: false, refreshSeconds: 2)
        if let data = try? Data(contentsOf: mmqbtFile),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let h = obj["host"] as? String { cfg.host = h }
            if let p = obj["port"] as? Int { cfg.port = p }
            if let u = obj["username"] as? String { cfg.username = u }
            if let pw = obj["password"] as? String { cfg.password = pw }
        }
        save(cfg)
        return cfg
    }

    static func save(_ cfg: Config) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(cfg) {
            try? data.write(to: file, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        }
    }
}

// MARK: - API qBittorrent

struct TransferInfo: Decodable {
    let dl_info_speed: Int
    let up_info_speed: Int
    let dl_info_data: Int64      // total reçu pendant la session
    let up_info_data: Int64      // total envoyé pendant la session
    let connection_status: String?
    let dht_nodes: Int?
    let last_external_address_v4: String?
}

struct ServerState: Decodable {
    let free_space_on_disk: Int64?
    let use_alt_speed_limits: Bool?
}

struct MainData: Decodable {
    let server_state: ServerState?
}

struct Torrent: Decodable {
    let name: String
    let eta: Int
    let progress: Double
    let dlspeed: Int
    let upspeed: Int
    let state: String
}

enum QbtError: LocalizedError {
    case badConfig, loginFailed, http(Int)
    var errorDescription: String? {
        switch self {
        case .badConfig: return "Configuration invalide"
        case .loginFailed: return "Identifiants refusés par qBittorrent"
        case .http(let c): return "Erreur HTTP \(c)"
        }
    }
}

final class QbtClient {
    let cfg: Config
    let base: URL
    private let session: URLSession
    private var loggedIn = false

    init(cfg: Config) throws {
        guard let base = cfg.baseURL else { throw QbtError.badConfig }
        self.cfg = cfg
        self.base = base
        let c = URLSessionConfiguration.ephemeral   // cookies (SID) gardés en mémoire
        c.timeoutIntervalForRequest = 5
        session = URLSession(configuration: c)
    }

    private func formEncode(_ s: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._*")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    func login() async throws {
        var req = URLRequest(url: base.appendingPathComponent("api/v2/auth/login"))
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.setValue(base.absoluteString, forHTTPHeaderField: "Referer")
        req.httpBody = "username=\(formEncode(cfg.username))&password=\(formEncode(cfg.password))".data(using: .utf8)
        let (data, resp) = try await session.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        // Selon la version, qBittorrent répond 200 « Ok. » ou 204 sans corps ; « Fails. » = refus.
        guard (200..<300).contains(code), String(data: data, encoding: .utf8)?.hasPrefix("Fails") != true else {
            throw QbtError.loginFailed
        }
        loggedIn = true
    }

    func get<T: Decodable>(_ path: String, query: [URLQueryItem] = []) async throws -> T {
        if !loggedIn { try await login() }
        var comps = URLComponents(url: base.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { comps.queryItems = query }
        var req = URLRequest(url: comps.url!)
        req.setValue(base.absoluteString, forHTTPHeaderField: "Referer")
        var (data, resp) = try await session.data(for: req)
        if (resp as? HTTPURLResponse)?.statusCode == 403 {   // session expirée
            try await login()
            (data, resp) = try await session.data(for: req)
        }
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw QbtError.http(code) }
        return try JSONDecoder().decode(T.self, from: data)
    }
}

// MARK: - Formatage

enum Fmt {
    static func number(_ v: Double, decimals: Int) -> String {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.minimumFractionDigits = decimals
        f.maximumFractionDigits = decimals
        return f.string(from: NSNumber(value: v)) ?? "?"
    }

    /// Unités binaires comme qBittorrent : o, Kio, Mio, Gio, Tio.
    static func bytes(_ n: Int64, decimals: Int) -> String {
        let units = ["o", "Kio", "Mio", "Gio", "Tio", "Pio"]
        var v = Double(n), i = 0
        while v >= 1024 && i < units.count - 1 { v /= 1024; i += 1 }
        return i == 0 ? "\(Int(v)) o" : "\(number(v, decimals: decimals)) \(units[i])"
    }

    static func speed(_ bps: Int) -> String { bytes(Int64(bps), decimals: 1) + "/s" }
    static func size(_ n: Int64) -> String { bytes(n, decimals: 2) }

    static func eta(_ s: Int) -> String {
        if s < 0 || s >= 8_640_000 { return "∞" }
        if s < 60 { return "\(s) s" }
        if s < 3600 { return "\(s / 60) min" }
        if s < 86_400 { return String(format: "%d h %02d", s / 3600, (s % 3600) / 60) }
        return "\(s / 86_400) j \((s % 86_400) / 3600) h"
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let menu = NSMenu()
    private var client: QbtClient?
    private var lastInfo: TransferInfo?
    private var downloads: [Torrent] = []
    private var lastError: String?
    private var pollTask: Task<Void, Never>?
    private var serverState: ServerState?
    private var pollCount = 0
    private var activeDL = 0   // torrents qui reçoivent en ce moment
    private var activeUP = 0   // torrents qui envoient en ce moment

    private var showCounts: Bool {
        get { UserDefaults.standard.object(forKey: "showCounts") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "showCounts") }
    }

    private var showETA: Bool {
        get { UserDefaults.standard.object(forKey: "showETA") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "showETA") }
    }

    private var showTotals: Bool {
        get { UserDefaults.standard.object(forKey: "showTotals") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "showTotals") }
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        menu.delegate = self
        item.menu = menu
        setTitle("qBt …")
        reloadConfig()
    }

    private func reloadConfig() {
        pollTask?.cancel()
        lastError = nil
        guard let cfg = ConfigStore.load() else { lastError = "Configuration illisible"; render(); return }
        do { client = try QbtClient(cfg: cfg) } catch { lastError = error.localizedDescription; render(); return }
        let interval = max(1, cfg.refreshSeconds ?? 2)
        pollTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                await self?.poll()
                try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
            }
        }
    }

    @MainActor private func poll() async {
        guard let client else { return }
        do {
            let info: TransferInfo = try await client.get("api/v2/transfer/info")
            let ts: [Torrent] = try await client.get("api/v2/torrents/info", query: [
                URLQueryItem(name: "filter", value: "downloading"),
                URLQueryItem(name: "sort", value: "eta"),
            ])
            // « active » = torrents qui transfèrent des données en ce moment.
            let active: [Torrent] = try await client.get("api/v2/torrents/info", query: [
                URLQueryItem(name: "filter", value: "active"),
            ])
            activeDL = active.filter { $0.dlspeed > 0 }.count
            activeUP = active.filter { $0.upspeed > 0 }.count
            // Espace libre et limites : moins souvent (la réponse contient tous les torrents).
            if pollCount % 15 == 0, let md: MainData = try? await client.get("api/v2/sync/maindata",
                                                                          query: [URLQueryItem(name: "rid", value: "0")]) {
                serverState = md.server_state
            }
            pollCount += 1
            lastInfo = info
            downloads = ts.filter { $0.progress < 1 }
                .sorted { ($0.eta < 0 ? Int.max : $0.eta) < ($1.eta < 0 ? Int.max : $1.eta) }
            lastError = nil
        } catch {
            lastError = (error as? LocalizedError)?.errorDescription ?? "Serveur injoignable"
        }
        render()
    }

    private func setTitle(_ s: String) {
        let font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize - 1, weight: .regular)
        item.button?.attributedTitle = NSAttributedString(string: s, attributes: [.font: font])
    }

    private func render() {
        if lastError != nil || lastInfo == nil {
            setTitle(lastError == nil ? "qBt …" : "qBt ⚠︎")
            return
        }
        guard let info = lastInfo else { return }
        // Comme la barre d'état de qBittorrent : flèche verte ↓ / bleue ↑, vitesse (total de session).
        let font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize - 1, weight: .regular)
        let arrowFont = NSFont.systemFont(ofSize: NSFont.systemFontSize - 1, weight: .heavy)
        let out = NSMutableAttributedString()
        func add(_ s: String, _ f: NSFont = font, _ color: NSColor? = nil) {
            var a: [NSAttributedString.Key: Any] = [.font: f]
            if let color { a[.foregroundColor] = color }
            out.append(NSAttributedString(string: s, attributes: a))
        }
        // Avec le compteur : « ↓ 3 · 2,4 Mio/s (12,41 Gio) » = 3 torrents en réception.
        add("↓", arrowFont, .systemGreen)
        if showCounts { add(" \(activeDL) ·") }
        add(" \(Fmt.speed(info.dl_info_speed))")
        if showTotals { add(" (\(Fmt.size(info.dl_info_data)))") }
        add("   ")
        add("↑", arrowFont, .systemBlue)
        if showCounts { add(" \(activeUP) ·") }
        add(" \(Fmt.speed(info.up_info_speed))")
        if showTotals { add(" (\(Fmt.size(info.up_info_data)))") }
        if showETA, let next = downloads.first(where: { $0.eta >= 0 && $0.eta < 8_640_000 }) {
            add("   ⏱ \(Fmt.eta(next.eta))")
        }
        item.button?.attributedTitle = out
    }

    // Menu reconstruit à chaque ouverture, avec les données les plus récentes.
    func menuWillOpen(_ m: NSMenu) {
        m.removeAllItems()
        if let err = lastError {
            m.addItem(disabled("⚠︎ \(err)"))
            m.addItem(.separator())
        }
        if let info = lastInfo {
            func actifs(_ n: Int) -> String { n == 0 ? "aucun torrent actif" : n == 1 ? "1 torrent actif" : "\(n) torrents actifs" }
            m.addItem(disabled("Réception : \(Fmt.speed(info.dl_info_speed)) (\(Fmt.size(info.dl_info_data))) — \(actifs(activeDL))"))
            m.addItem(disabled("Émission : \(Fmt.speed(info.up_info_speed)) (\(Fmt.size(info.up_info_data))) — \(actifs(activeUP))"))
            m.addItem(.separator())
            if let free = serverState?.free_space_on_disk { m.addItem(disabled("Espace libre : \(Fmt.size(free))")) }
            if let ip = info.last_external_address_v4, !ip.isEmpty { m.addItem(disabled("IP externe : \(ip)")) }
            if let dht = info.dht_nodes { m.addItem(disabled("DHT : \(dht) nœuds")) }
            let status = ["connected": "connecté", "firewalled": "derrière un pare-feu",
                          "disconnected": "déconnecté"][info.connection_status ?? ""] ?? (info.connection_status ?? "?")
            m.addItem(disabled("Connexion : \(status)"))
            if serverState?.use_alt_speed_limits == true { m.addItem(disabled("Limites de vitesse alternatives : activées")) }
            m.addItem(.separator())
            if downloads.isEmpty {
                m.addItem(disabled("Aucun téléchargement en cours"))
            } else {
                m.addItem(disabled("Téléchargements en cours"))
                for t in downloads.prefix(12) {
                    let name = t.name.count > 45 ? String(t.name.prefix(44)) + "…" : t.name
                    let pct = Int(t.progress * 100)
                    let mi = NSMenuItem(title: "\(name) — \(pct) % — \(Fmt.eta(t.eta)) — \(Fmt.speed(t.dlspeed))",
                                        action: #selector(openWebUI), keyEquivalent: "")
                    mi.target = self
                    m.addItem(mi)
                }
                if downloads.count > 12 { m.addItem(disabled("… et \(downloads.count - 12) autres")) }
            }
            m.addItem(.separator())
        }
        m.addItem(action("Ouvrir qBittorrent dans le navigateur", #selector(openWebUI), "o"))
        let eta = action("Afficher l'ETA dans la barre", #selector(toggleETA), "")
        eta.state = showETA ? .on : .off
        m.addItem(eta)
        let cnt = action("Afficher le nombre de transferts actifs", #selector(toggleCounts), "")
        cnt.state = showCounts ? .on : .off
        m.addItem(cnt)
        let tot = action("Afficher les totaux dans la barre", #selector(toggleTotals), "")
        tot.state = showTotals ? .on : .off
        m.addItem(tot)
        let login = action("Ouvrir au démarrage", #selector(toggleLogin), "")
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        m.addItem(login)
        m.addItem(.separator())
        m.addItem(action("Modifier la configuration…", #selector(editConfig), ","))
        m.addItem(action("Recharger la configuration", #selector(reload), "r"))
        m.addItem(action("Quitter QbtBar", #selector(quit), "q"))
    }

    private func disabled(_ t: String) -> NSMenuItem {
        let i = NSMenuItem(title: t, action: nil, keyEquivalent: "")
        i.isEnabled = false
        return i
    }

    private func action(_ t: String, _ sel: Selector, _ key: String) -> NSMenuItem {
        let i = NSMenuItem(title: t, action: sel, keyEquivalent: key)
        i.target = self
        return i
    }

    @objc private func openWebUI() {
        if let url = client?.base { NSWorkspace.shared.open(url) }
    }

    @objc private func toggleETA() { showETA.toggle(); render() }
    @objc private func toggleTotals() { showTotals.toggle(); render() }
    @objc private func toggleCounts() { showCounts.toggle(); render() }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch {
            let a = NSAlert()
            a.messageText = "Impossible de modifier l'ouverture au démarrage"
            a.informativeText = error.localizedDescription
            a.runModal()
        }
    }

    @objc private func editConfig() {
        _ = ConfigStore.load()
        NSWorkspace.shared.open([ConfigStore.file],
                                withApplicationAt: URL(fileURLWithPath: "/System/Applications/TextEdit.app"),
                                configuration: NSWorkspace.OpenConfiguration())
    }

    @objc private func reload() { reloadConfig() }
    @objc private func quit() { NSApp.terminate(nil) }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
