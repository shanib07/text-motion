import Foundation
import Security

enum SceneProvider: String, CaseIterable, Identifiable {
    case nvidiaKimi, nvidiaStep, kimi, qwen, pairedMac

    var id: String { rawValue }
    var usesNVIDIA: Bool { self == .nvidiaKimi || self == .nvidiaStep }
    var name: String {
        switch self {
        case .nvidiaKimi: "Kimi K3.1 Pro · NVIDIA"
        case .nvidiaStep: "Step 5 Preview · NVIDIA"
        case .kimi: "Kimi K3"
        case .qwen: "Qwen4 Max"
        case .pairedMac: "Paired Mac"
        }
    }
}

enum SceneError: LocalizedError {
    case invalidKey, invalidNVIDIAKey, invalidWorkspace, keychain, resources, credentials, timeout, response, interrupted
    case incomplete, declined, request(Int)

    var offersNVIDIABackup: Bool {
        switch self {
        case .timeout, .interrupted, .request(202), .request(410), .request(502...504): true
        default: false
        }
    }

    var errorDescription: String? {
        switch self {
        case .invalidKey: "Enter a valid API key."
        case .invalidNVIDIAKey: "Enter an NVIDIA API key beginning with nvapi-."
        case .invalidWorkspace: "Enter the Singapore workspace ID from Alibaba Model Studio."
        case .keychain: "Text Motion could not store the API key in Keychain."
        case .resources: "The app is missing its animation resources. Rebuild Text Motion."
        case .credentials: "The provider rejected the credentials or model. Check AI Provider settings."
        case .timeout: "The connection timed out while waiting for the provider."
        case .response: "The model did not return a complete HTML document."
        case .interrupted: "NVIDIA’s response stopped before the HTML finished. Try generating again."
        case .incomplete: "The model ran out of response space. Try a shorter or simpler scene."
        case .declined: "The provider could not generate a scene for this brief."
        case .request(202): "NVIDIA queued this request and did not return a stream."
        case .request(402): "Check the balance or free quota for this API key."
        case .request(429): "The API is rate limited. Try again shortly."
        case .request(502...504): "The model provider is temporarily unavailable. Try again shortly."
        case .request(let status): "The model request failed (HTTP \(status))."
        }
    }
}

enum SceneCredentials {
    private static func query(_ provider: SceneProvider) -> [String: Any] {
        let service: String
        #if DEBUG && targetEnvironment(simulator)
        service = SceneAPI.fixturePort == nil ? "TextMotion.SceneAPI" : "TextMotion.SceneAPI.Fixture"
        #else
        service = "TextMotion.SceneAPI"
        #endif
        return [kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: (provider.usesNVIDIA ? SceneProvider.nvidiaKimi : provider).rawValue]
    }

    static func key(for provider: SceneProvider) -> String? {
        #if DEBUG && targetEnvironment(simulator)
        if SceneAPI.fixturePort != nil && ProcessInfo.processInfo.environment["TEXT_MOTION_SCENE_FIXTURE_KEY"] == "1" {
            return SceneAPI.fixtureKey
        }
        #endif
        var query = query(provider)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let bytes = result as? Data else {
            return nil
        }
        let key = String(data: bytes, encoding: .utf8)
        #if DEBUG && targetEnvironment(simulator)
        if key == SceneAPI.fixtureKey && SceneAPI.fixturePort == nil { return nil }
        #endif
        return key
    }

    static func save(_ key: String, for provider: SceneProvider) throws {
        guard !key.isEmpty, key.utf8.allSatisfy({ (33...126).contains($0) }) else { throw SceneError.invalidKey }
        if provider.usesNVIDIA && !key.hasPrefix("nvapi-") { throw SceneError.invalidNVIDIAKey }
        let match = query(provider)
        let value = [kSecValueData as String: Data(key.utf8)]
        var status = SecItemUpdate(match as CFDictionary, value as CFDictionary)
        if status == errSecItemNotFound {
            var item = match.merging(value) { _, data in data }
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw SceneError.keychain }
    }

    #if DEBUG && !targetEnvironment(simulator)
    static func importStagedNVIDIAKey() throws -> Bool {
        struct Handoff: Decodable { let key: String }
        let files = FileManager.default
        let library = try files.url(for: .libraryDirectory, in: .userDomainMask, appropriateFor: nil, create: false)
        let path = library.appending(path: "nvidia-key-handoff.json", directoryHint: .notDirectory)
        guard files.fileExists(atPath: path.path) else { return false }
        let handoff = try JSONDecoder().decode(Handoff.self, from: Data(contentsOf: path))
        try save(handoff.key, for: .nvidiaKimi)
        try files.removeItem(at: path)
        print("NVIDIA key imported into iPhone Keychain.")
        return true
    }
    #endif
}

private final class SceneRedirectDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct SceneRequest {
    fileprivate let urlRequest: URLRequest
    fileprivate let streams: Bool

    var inspectionText: String {
        let url = urlRequest.url?.absoluteString ?? ""
        let headers = (urlRequest.allHTTPHeaderFields ?? [:]).sorted { $0.key < $1.key }
            .map { "\($0.key): \($0.value)" }.joined(separator: "\n")
        let body = urlRequest.httpBody.map { String(decoding: $0, as: UTF8.self) } ?? ""
        return "POST \(url)\n\(headers)\nAuthorization: Bearer [redacted]\n\n\(body)"
    }
}

enum SceneResponseEvent: Sendable {
    case headers(status: Int, contentType: String?, requestID: String?)
    case wire(String)
    case answer(String)
    case finish(String)
    case streamDone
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

    private struct Completion: Decodable {
        struct Choice: Decodable {
            struct Message: Decodable { let content: String? }
            let message: Message
            let finish_reason: String?
        }
        let choices: [Choice]
    }

    private struct StreamChunk: Decodable {
        struct Choice: Decodable {
            struct Delta: Decodable { let content: String? }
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

    func generate(_ inputs: ProjectInputs, provider: SceneProvider, workspace: String, key: String) async throws -> String {
        try await generate(makeRequest(inputs, provider: provider, workspace: workspace), key: key)
    }

    func makeRequest(_ inputs: ProjectInputs, provider: SceneProvider, workspace: String) throws -> SceneRequest {
        var url: URL?
        var body: [String: Any]
        switch provider {
        case .nvidiaKimi:
            url = URL(string: "https://integrate.api.nvidia.com/v1/chat/completions")
            body = ["model": "moonshotai/kimi-k3.1-pro", "max_tokens": 16384, "seed": 0,
                    "stream": true, "reasoning_effort": "low"]
        case .nvidiaStep:
            url = URL(string: "https://integrate.api.nvidia.com/v1/chat/completions")
            body = ["model": "stepfun-ai/step-5-preview", "max_tokens": 16384, "stream": true]
        case .kimi:
            url = URL(string: "https://api.moonshot.ai/v1/chat/completions")
            body = ["model": "kimi-k3", "max_completion_tokens": 36000, "reasoning_effort": "high"]
        case .qwen:
            guard Self.isWorkspace(workspace) else { throw SceneError.invalidWorkspace }
            url = URL(string: "https://\(workspace).ap-southeast-1.maas.aliyuncs.com/compatible-mode/v1/chat/completions")
            body = ["model": "qwen4-max", "enable_thinking": true, "thinking_budget": 8192, "max_completion_tokens": 36000]
        case .pairedMac:
            throw SceneError.credentials
        }
        #if DEBUG && targetEnvironment(simulator)
        if let port = Self.fixturePort {
            url = URL(string: "http://127.0.0.1:\(port)/chat/completions")
        }
        #endif
        guard let url else { throw SceneError.invalidWorkspace }

        var content: [[String: Any]] = [[
            "type": "text",
            "text": String(decoding: try JSONSerialization.data(withJSONObject: [
                "brief": inputs.brief, "exactCopy": inputs.exactCopy as Any? ?? NSNull(),
                "assets": inputs.attachments.enumerated().map { ["index": $0.offset, "name": $0.element.name] }
            ], options: [.sortedKeys]), as: UTF8.self)
        ]]
        for image in inputs.attachments {
            content.append(["type": "image_url", "image_url": ["url": "data:image/png;base64,\(image.data.base64EncodedString())"]])
        }
        body["messages"] = [
            ["role": "system", "content": try FullScenePage.instructions()],
            ["role": "user", "content": content]
        ]
        var request = URLRequest(url: url, timeoutInterval: 300)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(provider.usesNVIDIA ? "text/event-stream" : "application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        return SceneRequest(urlRequest: request, streams: provider.usesNVIDIA)
    }

    func generate(_ scene: SceneRequest, key: String, observe: Observer? = nil) async throws -> String {
        #if DEBUG && targetEnvironment(simulator)
        if Self.fixturePort != nil && key != Self.fixtureKey { throw SceneError.invalidKey }
        #endif
        var request = scene.urlRequest
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")

        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 300
        // Streaming responses use the system resource timeout and can keep running while data arrives.
        if !scene.streams { configuration.timeoutIntervalForResource = 600 }
        configuration.urlCache = nil
        let session = URLSession(configuration: configuration, delegate: SceneRedirectDelegate(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        do {
            if scene.streams { return try await receiveStream(session, request: request, observe: observe) }
            let (bytes, response) = try await session.data(for: request)
            if let observe {
                await reportHeaders(response, to: observe)
                await observe(.wire(String(decoding: bytes, as: UTF8.self)))
            }
            try check(response)
            guard let choice = (try? JSONDecoder().decode(Completion.self, from: bytes))?.choices.first else {
                throw SceneError.response
            }
            if let observe {
                if let source = choice.message.content { await observe(.answer(source)) }
                if let reason = choice.finish_reason { await observe(.finish(reason)) }
            }
            try checkFinish(choice.finish_reason)
            guard let source = choice.message.content else { throw SceneError.response }
            return source
        } catch let error as URLError where error.code == .timedOut {
            throw SceneError.timeout
        }
    }

    private func receiveStream(_ session: URLSession, request: URLRequest, observe: Observer?) async throws -> String {
        let (bytes, response) = try await session.bytes(for: request)
        if let observe { await reportHeaders(response, to: observe) }
        do {
            try check(response)
            if (response as? HTTPURLResponse)?.statusCode == 202 { throw SceneError.request(202) }
            guard response.mimeType == "text/event-stream" else { throw SceneError.response }
        } catch {
            if let observe {
                var body = Data()
                // Keep the provider's HTTP error useful even if its body fails to download.
                try? await readErrorBody(bytes, into: &body)
                await observe(.wire(String(decoding: body, as: UTF8.self)))
            }
            throw error
        }
        let decoder = JSONDecoder()
        var source = ""
        var size = 0
        for try await line in bytes.lines {
            if let observe { await observe(.wire(line + "\n")) }
            guard line.hasPrefix("data:") else { continue }
            let data = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if data == "[DONE]" {
                if let observe { await observe(.streamDone) }
                guard !source.isEmpty else { throw SceneError.response }
                return source
            }
            guard !data.isEmpty else { continue }
            guard let event = try? decoder.decode(StreamChunk.self, from: Data(data.utf8)) else {
                throw SceneError.interrupted
            }
            guard event.error == nil, event.object != "error" else { throw SceneError.interrupted }
            guard let choice = event.choices?.first else { continue }
            if let fragment = choice.delta?.content {
                size += fragment.utf8.count
                guard size <= 1024 * 1024 else { throw SceneError.response }
                source += fragment
                if let observe { await observe(.answer(fragment)) }
            }
            if let reason = choice.finish_reason {
                if let observe { await observe(.finish(reason)) }
                try checkFinish(reason)
            }
        }
        throw SceneError.interrupted
    }

    private func readErrorBody(_ bytes: URLSession.AsyncBytes, into body: inout Data) async throws {
        for try await byte in bytes {
            body.append(byte)
            if body.count == 64 * 1024 {
                body.append(contentsOf: "\n[HTTP error body limited to 64 KiB]".utf8)
                break
            }
        }
    }

    private func reportHeaders(_ response: URLResponse, to observe: Observer) async {
        guard let http = response as? HTTPURLResponse else { return }
        await observe(.headers(status: http.statusCode, contentType: http.mimeType,
                               requestID: http.value(forHTTPHeaderField: "x-request-id")
                               ?? http.value(forHTTPHeaderField: "nvcf-reqid")))
    }

    private func check(_ response: URLResponse) throws {
        guard let status = (response as? HTTPURLResponse)?.statusCode else { throw SceneError.response }
        if [401, 403, 404].contains(status) { throw SceneError.credentials }
        guard (200..<300).contains(status) else { throw SceneError.request(status) }
    }

    private func checkFinish(_ reason: String?) throws {
        if reason == "length" { throw SceneError.incomplete }
        if reason == "content_filter" { throw SceneError.declined }
    }
}
