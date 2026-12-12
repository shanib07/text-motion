import Foundation
import Security

enum SceneProvider: String {
    case qwen, editrr
}

enum SceneError: LocalizedError {
    case invalidKey, invalidWorkspace, keychain, resources, credentials, timeout, response, interrupted
    case incomplete, declined, request(Int), generationUnavailable

    var errorDescription: String? {
        switch self {
        case .invalidKey: "Enter a valid API key."
        case .invalidWorkspace: "Enter the Singapore workspace ID from Alibaba Model Studio."
        case .keychain: "Flow Motion could not store the API key in Keychain."
        case .resources: "The app is missing its animation resources. Rebuild Flow Motion."
        case .credentials: "The provider rejected the credentials or model. Check AI Provider settings."
        case .generationUnavailable: "Generation is unavailable right now. Try again later."
        case .timeout: "The connection timed out while waiting for the provider."
        case .response: "The model did not return a complete HTML document."
        case .interrupted: "The provider’s response stopped before it finished. Try again."
        case .incomplete: "The model ran out of response space. Try a shorter or simpler scene."
        case .declined: "The provider could not generate a scene for this brief."
        case .request(202): "The provider queued this request and did not return a stream."
        case .request(402): "Check the balance or free quota for this API key."
        case .request(429): "The API is rate limited. Try again shortly."
        case .request(502...504): "The model provider is temporarily unavailable. Try again shortly."
        case .request(let status): "The model request failed (HTTP \(status))."
        }
    }
}

struct DeviceCredential {
    let service: String
    let account: String

    private var match: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    func load() -> String? {
        var query = match
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let bytes = result as? Data else {
            return nil
        }
        return String(data: bytes, encoding: .utf8)
    }

    func save(_ key: String) throws {
        guard !key.isEmpty, key.utf8.allSatisfy({ (33...126).contains($0) }) else { throw SceneError.invalidKey }
        let value = [kSecValueData as String: Data(key.utf8)]
        var status = SecItemUpdate(match as CFDictionary, value as CFDictionary)
        if status == errSecItemNotFound {
            var item = match.merging(value) { _, data in data }
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw SceneError.keychain }
    }

    func remove() throws {
        let status = SecItemDelete(match as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw SceneError.keychain }
    }
}

enum SceneCredentials {
    private static func vault() -> DeviceCredential {
        let service: String
        #if DEBUG && targetEnvironment(simulator)
        service = SceneAPI.fixturePort == nil ? "TextMotion.SceneAPI" : "TextMotion.SceneAPI.Fixture"
        #else
        service = "TextMotion.SceneAPI"
        #endif
        return DeviceCredential(service: service, account: SceneProvider.qwen.rawValue)
    }

    static func key() -> String? {
        #if DEBUG && targetEnvironment(simulator)
        if SceneAPI.fixturePort != nil && ProcessInfo.processInfo.environment["TEXT_MOTION_SCENE_FIXTURE_KEY"] == "1" {
            return SceneAPI.fixtureKey
        }
        #endif
        let key = vault().load()
        #if DEBUG && targetEnvironment(simulator)
        if key == SceneAPI.fixtureKey && SceneAPI.fixturePort == nil { return nil }
        #endif
        return key
    }

    static func save(_ key: String) throws {
        try vault().save(key)
    }
}

final class SceneRedirectDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct SceneRequest {
    fileprivate let urlRequest: URLRequest
    fileprivate let resourceTimeout: TimeInterval
    fileprivate let provider: SceneProvider

    func authorization() throws -> String? {
        if provider == .editrr { return nil }
        guard let key = SceneCredentials.key() else { throw SceneError.credentials }
        return key
    }
}

enum SceneResponseEvent: Sendable {
    case connected
    case reasoning
    case content(String)
}

struct HyperMotionRevision {
    let basePageID: UUID
    let currentHTML: String
    let notes: String
}

struct SceneRepair {
    let previousSource: String?
    let diagnostic: String
}

struct SceneAPI {
    typealias Observer = @MainActor @Sendable (SceneResponseEvent) -> Void

    #if DEBUG && targetEnvironment(simulator)
    static let fixtureKey = "sk-text-motion-ui-fixture"
    static var fixturePort: Int? {
        guard let port = ProcessInfo.processInfo.environment["TEXT_MOTION_SCENE_TEST_PORT"].flatMap(Int.init),
              (1024...65535).contains(port) else { return nil }
        return port
    }
    #endif

    static var editrrEndpoint: URL? {
        #if DEBUG && targetEnvironment(simulator)
        if let port = fixturePort, ProcessInfo.processInfo.environment["TEXT_MOTION_EDITRR_FIXTURE"] == "1" {
            return URL(string: "http://127.0.0.1:\(port)/editrr/generate")
        }
        #endif
        guard let configured = Bundle.main.object(forInfoDictionaryKey: "EditrrGenerationURL") as? String,
              let parts = URLComponents(string: configured.trimmingCharacters(in: .whitespacesAndNewlines)),
              parts.scheme == "https", let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil else {
            return nil
        }
        return parts.url
    }

    private struct StreamChunk: Decodable {
        struct Choice: Decodable {
            struct Delta: Decodable {
                let content: String?
                let reasoning: String?
                let reasoning_content: String?
            }

            let delta: Delta?
            let finish_reason: String?
        }

        struct Failure: Decodable {}
        let choices: [Choice]?
        let error: Failure?
        let object: String?
    }

    static func isWorkspace(_ value: String) -> Bool {
        value.utf8.count <= 63 && value.range(of: #"^[a-z0-9]+(?:-[a-z0-9]+)*$"#, options: .regularExpression) != nil
    }

    func makeRequest(_ inputs: ProjectInputs, provider: SceneProvider, workspace: String, format: HyperMotionFormat,
                     revision: HyperMotionRevision?, repair: SceneRepair?) throws -> SceneRequest {
        var data: [String: Any] = [
            "brief": inputs.brief,
            "exactCopy": inputs.exactCopy as Any? ?? NSNull(),
            "assets": inputs.attachments.enumerated().map { index, asset in
                ["index": index, "name": asset.name, "hasTransparency": asset.hasTransparency,
                 "path": HyperMotionPage.assetPath(index)] as [String: Any]
            },
        ]
        if let revision {
            data["currentHtml"] = revision.currentHTML
            data["revisionNotes"] = revision.notes
        }
        if let repair {
            data["previousHtml"] = repair.previousSource
            data["diagnostics"] = repair.diagnostic
        }
        let input = try JSONSerialization.data(withJSONObject: data, options: [.sortedKeys])
        var content: [[String: Any]] = [["type": "text", "text": String(decoding: input, as: UTF8.self)]]
        for image in inputs.attachments {
            content.append(["type": "image_url", "image_url": ["url": "data:image/png;base64,\(image.data.base64EncodedString())"]])
        }
        let instructions = try HyperMotionPage.instructions(for: format)
        return try request(provider: provider, workspace: workspace, instructions: instructions, content: content)
    }

    func makeAudioRequest(_ input: Data, provider: SceneProvider, workspace: String, instructions: String) throws -> SceneRequest {
        try request(provider: provider, workspace: workspace, instructions: instructions,
                    content: [["type": "text", "text": String(decoding: input, as: UTF8.self)]], audio: true)
    }

    private func request(provider: SceneProvider, workspace: String, instructions: String,
                         content: [[String: Any]], audio: Bool = false) throws -> SceneRequest {
        var url: URL?
        var body: [String: Any]
        switch provider {
        case .qwen:
            guard Self.isWorkspace(workspace) else { throw SceneError.invalidWorkspace }
            url = URL(string: "https://\(workspace).ap-southeast-1.maas.aliyuncs.com/compatible-mode/v1/chat/completions")
            body = ["model": audio ? "qwen3.8-max" : "qwen4-max", "enable_thinking": !audio,
                    "stream": true]
        case .editrr:
            guard let endpoint = Self.editrrEndpoint else { throw SceneError.generationUnavailable }
            url = endpoint
            body = ["operation": audio ? "audio" : "composition", "stream": true]
        }
        #if DEBUG && targetEnvironment(simulator)
        if provider == .qwen, let port = Self.fixturePort {
            url = URL(string: "http://127.0.0.1:\(port)/chat/completions")
        }
        #endif
        guard let url else { throw SceneError.invalidWorkspace }

        body["messages"] = [
            ["role": "system", "content": instructions],
            ["role": "user", "content": content]
        ]
        var request = URLRequest(url: url, timeoutInterval: audio ? 30 : 20 * 60)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        return SceneRequest(urlRequest: request, resourceTimeout: audio ? 10 * 60 : 25 * 60,
                            provider: provider)
    }

    func generate(_ scene: SceneRequest, key: String?, observe: Observer? = nil) async throws -> String {
        #if DEBUG && targetEnvironment(simulator)
        if Self.fixturePort != nil && scene.provider == .qwen && key != Self.fixtureKey { throw SceneError.invalidKey }
        #endif
        var request = scene.urlRequest
        if let key, scene.provider == .qwen {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }

        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = request.timeoutInterval
        configuration.timeoutIntervalForResource = scene.resourceTimeout
        configuration.urlCache = nil
        let session = URLSession(configuration: configuration, delegate: SceneRedirectDelegate(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        do {
            return try await receiveStream(session, request: request, observe: observe)
        } catch let error as URLError {
            switch error.code {
            case .timedOut: throw SceneError.timeout
            case .networkConnectionLost: throw SceneError.interrupted
            default: throw error
            }
        } catch SceneError.credentials where scene.provider == .editrr {
            throw SceneError.generationUnavailable
        }
    }

    private func receiveStream(_ session: URLSession, request: URLRequest, observe: Observer?) async throws -> String {
        let (bytes, response) = try await session.bytes(for: request)
        try check(response)
        if (response as? HTTPURLResponse)?.statusCode == 202 { throw SceneError.request(202) }
        guard response.mimeType == "text/event-stream" else { throw SceneError.response }
        if let observe { await observe(.connected) }

        let decoder = JSONDecoder()
        var source = ""
        var size = 0
        var terminalError: SceneError?
        for try await line in bytes.lines {
            guard line.hasPrefix("data:") else { continue }
            let data = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if data == "[DONE]" {
                if let terminalError { throw terminalError }
                guard !source.isEmpty else { throw SceneError.response }
                return source
            }
            guard !data.isEmpty else { continue }
            guard let event = try? decoder.decode(StreamChunk.self, from: Data(data.utf8)) else {
                throw SceneError.interrupted
            }
            guard event.error == nil, event.object != "error" else { throw terminalError ?? SceneError.interrupted }
            guard let choice = event.choices?.first else { continue }
            if let observe, let delta = choice.delta,
               !(delta.reasoning_content ?? delta.reasoning ?? "").isEmpty {
                await observe(.reasoning)
            }
            if let fragment = choice.delta?.content {
                size += fragment.utf8.count
                guard size <= 1024 * 1024 else { throw SceneError.response }
                source += fragment
                if let observe { await observe(.content(fragment)) }
            }
            terminalError = terminalError ?? finishError(choice.finish_reason)
        }
        throw terminalError ?? SceneError.interrupted
    }

    private func check(_ response: URLResponse) throws {
        guard let status = (response as? HTTPURLResponse)?.statusCode else { throw SceneError.response }
        if [401, 403, 404].contains(status) { throw SceneError.credentials }
        guard (200..<300).contains(status) else { throw SceneError.request(status) }
    }

    private func finishError(_ reason: String?) -> SceneError? {
        switch reason {
        case "length": .incomplete
        case "content_filter": .declined
        default: nil
        }
    }
}
