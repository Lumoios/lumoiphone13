import Foundation
import Combine
import Security
import SwiftUI

enum ProbeState: Equatable, Sendable {
    case waiting, reachable, warning, unavailable
    var title: String {
        switch self {
        case .waiting: return "Не проверено"
        case .reachable: return "Доступен"
        case .warning: return "Ограничен"
        case .unavailable: return "Недоступен"
        }
    }
    var color: Color {
        switch self {
        case .waiting: return .secondary
        case .reachable: return .mint
        case .warning: return .orange
        case .unavailable: return .red
        }
    }
}

struct ServiceStatus: Identifiable, Sendable {
    let id: String
    let name: String
    let symbol: String
    var state: ProbeState = .waiting
    var code: Int?
    var latency: Int?
    var detail = "Ожидает проверки"
    var updated: Date?
}

struct MetricSnapshot: Decodable, Sendable {
    var cpu: Double?
    var ram: Double?
    var disk: Double?
    var state: String?
    var gsm: String?
    var uptimeSeconds: Double?
    var timestamp: Date?
    enum CodingKeys: String, CodingKey {
        case cpu, ram, disk, state, gsm
        case uptimeSeconds = "uptime_seconds"
        case timestamp
    }
    // A real monitor may expose percentages or only the ESP32 state.
    var hasValues: Bool {
        cpu != nil || ram != nil || disk != nil || state != nil || gsm != nil || uptimeSeconds != nil
    }
}

struct StatusEvent: Codable, Identifiable {
    var id = UUID()
    let date: Date
    let service: String
    let text: String
    let severity: String
}

enum MonitorError: LocalizedError {
    case invalidURL, invalidResponse, noMetrics, http(Int)
    var errorDescription: String? {
        switch self {
        case .invalidURL: return "Укажите корректный HTTPS-адрес."
        case .invalidResponse: return "Сервер не вернул HTTP-ответ."
        case .noMetrics: return "Ответ не содержит поддерживаемых метрик."
        case .http(let code): return "HTTP \(code)"
        }
    }
}

// Credentials never follow redirects to an unexpected host.
final class NoRedirectDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

enum SecretStore {
    private static let service = "LumoControl.monitor"
    private static let account = "readOnlyToken"
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service, kSecAttrAccount as String: account]
    }
    static func read() -> String {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }
    @discardableResult
    static func write(_ value: String) -> Bool {
        if value.isEmpty {
            let code = SecItemDelete(query as CFDictionary)
            return code == errSecSuccess || code == errSecItemNotFound
        }
        let bytes = Data(value.utf8)
        let code = SecItemUpdate(query as CFDictionary,
                                 [kSecValueData as String: bytes] as CFDictionary)
        if code == errSecSuccess { return true }
        guard code == errSecItemNotFound else { return false }
        var request = query
        request[kSecValueData as String] = bytes
        request[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(request as CFDictionary, nil) == errSecSuccess
    }
}

@MainActor
final class ControlModel: ObservableObject {
    @Published var services = [
        ServiceStatus(id: "main", name: "Lumo", symbol: "globe.europe.africa"),
        ServiceStatus(id: "support", name: "Поддержка", symbol: "lifepreserver")
    ]
    @Published private(set) var metric: MetricSnapshot?
    @Published private(set) var metricUpdated: Date?
    @Published var monitorDetail = "API не настроен"
    @Published var events: [StatusEvent] = []
    @Published var refreshing = false
    @Published var lastRefresh: Date?
    @Published var mainURL: String
    @Published var supportURL: String
    @Published var monitorURL: String
    @Published var darkMode: Bool
    @Published var autoRefresh: Bool
    @Published var refreshSeconds: Int
    @Published var token: String
    private let defaults = UserDefaults.standard
    private var generation = UUID()
    private let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 10
        c.timeoutIntervalForResource = 15
        c.urlCache = nil
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.httpCookieStorage = nil
        return URLSession(configuration: c, delegate: NoRedirectDelegate(), delegateQueue: nil)
    }()

    init() {
        let d = UserDefaults.standard
        mainURL = d.string(forKey: "mainURL") ?? "https://mes-lumo.ru/"
        supportURL = d.string(forKey: "supportURL") ?? "https://support.mes-lumo.ru/"
        monitorURL = d.string(forKey: "monitorURL") ?? ""
        darkMode = d.object(forKey: "darkMode") as? Bool ?? true
        autoRefresh = d.object(forKey: "autoRefresh") as? Bool ?? true
        refreshSeconds = [15,30,60].contains(d.integer(forKey: "refreshSeconds")) ? d.integer(forKey: "refreshSeconds") : 30
        token = SecretStore.read()
        if let bytes = d.data(forKey: "events"), let saved = try? JSONDecoder().decode([StatusEvent].self, from: bytes) {
            events = Array(saved.prefix(150))
        }
    }

    static func httpsURL(_ text: String) -> URL? {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let c = URLComponents(string: clean),
              c.scheme?.lowercased() == "https", c.host?.isEmpty == false,
              c.user == nil, c.password == nil, c.fragment == nil, let u = c.url else { return nil }
        return u
    }

    func saveSettings(main: String, support: String, monitor: String, secret: String,
                      dark: Bool, automatic: Bool, interval: Int) -> String? {
        let m = monitor.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let a = Self.httpsURL(main), let b = Self.httpsURL(support),
              m.isEmpty || Self.httpsURL(m) != nil else { return "Адреса должны начинаться с https://." }
        guard SecretStore.write(secret) else { return "Не удалось сохранить токен в Keychain." }
        generation = UUID()
        mainURL = a.absoluteString; supportURL = b.absoluteString
        monitorURL = m; token = secret; darkMode = dark; autoRefresh = automatic; refreshSeconds = interval
        defaults.set(mainURL, forKey: "mainURL")
        defaults.set(supportURL, forKey: "supportURL")
        defaults.set(monitorURL, forKey: "monitorURL")
        defaults.set(darkMode, forKey: "darkMode")
        defaults.set(autoRefresh, forKey: "autoRefresh")
        defaults.set(refreshSeconds, forKey: "refreshSeconds")
        services = [
            ServiceStatus(id: "main", name: "Lumo", symbol: "globe.europe.africa"),
            ServiceStatus(id: "support", name: "Поддержка", symbol: "lifepreserver")
        ]
        metric = nil; metricUpdated = nil; lastRefresh = nil
        monitorDetail = m.isEmpty ? "API не настроен" : "Ожидает проверки"
        return nil
    }

    private func persistEvents() {
        if let data = try? JSONEncoder().encode(events) { defaults.set(data, forKey: "events") }
    }
    func clearEvents() { events = []; persistEvents() }

    private func apply(_ value: ServiceStatus) {
        guard let i = services.firstIndex(where: { $0.id == value.id }) else { return }
        let old = services[i]
        if old.state != value.state || old.code != value.code {
            events.insert(StatusEvent(date: Date(), service: value.name, text: value.detail,
                                      severity: value.state == .reachable ? "ok" : "warning"), at: 0)
            events = Array(events.prefix(150))
            persistEvents()
        }
        services[i] = value
    }

    private func probe(_ current: ServiceStatus, address: String) async -> ServiceStatus {
        var result = current
        result.code = nil; result.latency = nil
        guard let url = Self.httpsURL(address) else {
            result.state = .unavailable; result.detail = "Некорректный HTTPS-адрес"; result.updated = Date(); return result
        }
        let start = Date()
        do {
            var request = URLRequest(url: url)
            request.httpMethod = "GET"
            request.setValue("text/html, application/json;q=0.9", forHTTPHeaderField: "Accept")
            let (bytes, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw MonitorError.invalidResponse }
            result.latency = max(0, Int(Date().timeIntervalSince(start) * 1000))
            result.code = http.statusCode
            if (200..<300).contains(http.statusCode) {
                let body = String(decoding: bytes.prefix(128_000), as: UTF8.self).lowercased()
                let isError = body.contains("<title>lumo — 50") || body.contains("service unavailable") ||
                    body.contains("bad gateway") || body.contains("<title>502") || body.contains("<title>503")
                result.state = isError ? .warning : .reachable
                result.detail = isError ? "HTTP \(http.statusCode) · возможная заглушка" : "HTTP \(http.statusCode) · веб-страница ответила"
            } else if (300..<500).contains(http.statusCode) {
                result.state = .warning; result.detail = "HTTP \(http.statusCode) · требуется проверка"
            } else {
                result.state = .unavailable; result.detail = "HTTP \(http.statusCode)"
            }
        } catch {
            result.state = .unavailable
            result.detail = error.localizedDescription
        }
        result.updated = Date()
        return result
    }

    private func fetchMetrics(url: String, token: String) async throws -> MetricSnapshot {
        guard let endpoint = Self.httpsURL(url) else { throw MonitorError.invalidURL }
        var request = URLRequest(url: endpoint)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.setValue(token, forHTTPHeaderField: "X-Lumo-Token")
        }
        let (bytes, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw MonitorError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else { throw MonitorError.http(http.statusCode) }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let info = try decoder.decode(MetricSnapshot.self, from: bytes)
        guard info.hasValues else { throw MonitorError.noMetrics }
        return info
    }

    func refresh() async {
        guard !refreshing else { return }
        refreshing = true
        let run = generation
        let a = mainURL, b = supportURL, m = monitorURL, secret = token
        let s0 = services[0], s1 = services[1]
        defer { refreshing = false }
        async let r0 = probe(s0, address: a)
        async let r1 = probe(s1, address: b)
        let results = await (r0, r1)
        guard run == generation, !Task.isCancelled else { return }
        withAnimation(.easeInOut(duration: 0.26)) {
            apply(results.0); apply(results.1)
        }
        if !m.isEmpty {
            do {
                let snapshot = try await fetchMetrics(url: m, token: secret)
                guard run == generation, !Task.isCancelled else { return }
                metric = snapshot; metricUpdated = Date()
                monitorDetail = "Данные получены"
            } catch {
                guard run == generation, !Task.isCancelled else { return }
                metric = nil; metricUpdated = nil
                monitorDetail = "API: \(error.localizedDescription)"
            }
        }
        lastRefresh = Date()
    }
}
