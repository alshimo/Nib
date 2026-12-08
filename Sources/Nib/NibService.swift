import Foundation

/// Where requests go: Nib's hosted service (works without a key, within daily limits)
/// or the user's own OpenAI/OpenRouter keys (everything, no limits).
enum AccessMode: String, Codable {
    case service, ownKeys
}

/// What the service offers right now, from `GET /v1/config`. Cached in UserDefaults so Settings
/// can describe the service before it has been reached.
struct ServiceConfig: Codable, Equatable {
    struct Transcription: Codable, Equatable {
        var enabled: Bool
        var model: String
        var maxSeconds: Int
    }
    struct Limits: Codable, Equatable {
        var requestsPerDay: Int
        var tokensPerDay: Int
        var maxInputChars: Int
        var maxOutputTokens: Int
    }

    var models: [String]
    var defaultModel: String
    var transcription: Transcription
    var limits: Limits
    var paused: Bool? = nil
    var message: String? = nil

    var isPaused: Bool { paused == true }

    /// Matches the server's defaults (nib-server/src/policy.ts); used until the service has answered once.
    static let fallback = ServiceConfig(
        models: ["gpt-5.6-luna", "gpt-5.4-nano", "gpt-4o-mini"], defaultModel: "gpt-5.6-luna",
        transcription: Transcription(enabled: false, model: "", maxSeconds: 120),
        limits: Limits(requestsPerDay: 150, tokensPerDay: 150_000, maxInputChars: 12_000, maxOutputTokens: 4_000))

    /// "gpt-5.6-luna, gpt-5.4-nano and gpt-4o-mini · up to 150 requests a day · voice up to 2 minutes"
    var summary: String {
        let names: String
        switch models.count {
        case 0: names = "no models"
        case 1: names = models[0] + " only"
        default: names = models.dropLast().joined(separator: ", ") + " and " + models[models.count - 1]
        }
        var parts = [names]
        parts.append("up to \(limits.requestsPerDay) requests a day")
        if transcription.enabled {
            let minutes = max(1, transcription.maxSeconds / 60)
            parts.append("voice up to \(minutes) minute\(minutes == 1 ? "" : "s") per recording")
        } else {
            parts.append("no voice")
        }
        return parts.joined(separator: " · ")
    }
}

/// An error the service reported. Messages are written for the user and shown as they are.
struct ServiceError: LocalizedError {
    let status: Int
    let code: String
    let message: String
    var errorDescription: String? { message }
    var isInvalidToken: Bool { code == "invalid_token" }

    /// The error in a reply, or nil for a 2xx.
    static func from(data: Data, response: URLResponse) -> ServiceError? {
        guard let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) else { return nil }
        let error = ((try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? [String: Any]) ?? [:]
        let message = (error["message"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            ?? "\(NibService.name) error \(http.statusCode). Try again in a moment."
        return ServiceError(status: http.statusCode, code: error["code"] as? String ?? "unknown", message: message)
    }
}

/// The client side of nib-server: anonymous install tokens, the config, and request plumbing.
enum NibService {
    static let name = "Nib’s service"
    /// The deployed Worker. `defaults write com.alshimo.nib serviceURL http://localhost:8787` points at a dev server.
    static let defaultURL = URL(string: "https://nib.alireza.sh")!
    static var baseURL: URL {
        UserDefaults.standard.string(forKey: "serviceURL").flatMap(URL.init(string:)) ?? defaultURL
    }
    static let sourceURL = URL(string: "https://github.com/alshimo/nib-server")!
    /// Every POST carries the app version; the service refuses requests without it.
    static let clientHeader = "X-Nib-Client"
    static var clientVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
    }

    static func request(_ path: String, base: URL, token: String? = nil, timeout: TimeInterval = 60) -> URLRequest {
        var request = URLRequest(url: base.appendingPathComponent(path), timeoutInterval: timeout)
        request.setValue(clientVersion, forHTTPHeaderField: clientHeader)
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        return request
    }

    /// Registers this install and returns its token (stored in the Keychain by the caller).
    static func register(base: URL = baseURL) async throws -> String {
        var request = request("v1/install", base: base, timeout: 20)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let (data, response) = try await URLSession.shared.data(for: request)
        if let error = ServiceError.from(data: data, response: response) { throw error }
        guard let token = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["token"] as? String,
              !token.isEmpty else {
            throw AIError("\(name) didn’t issue an install token. Try again later.")
        }
        return token
    }

    static func fetchConfig(base: URL = baseURL) async throws -> ServiceConfig {
        let (data, response) = try await URLSession.shared.data(for: request("v1/config", base: base, timeout: 15))
        if let error = ServiceError.from(data: data, response: response) { throw error }
        return try JSONDecoder().decode(ServiceConfig.self, from: data)
    }
}
