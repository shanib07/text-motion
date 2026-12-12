import Foundation
import Security

enum SceneProvider: String, CaseIterable, Identifiable {
    case nvidiaKimi, nvidiaStep, kimi, qwen, xkiroQwen, pairedMac

    var id: String { rawValue }
    var usesNVIDIA: Bool { self == .nvidiaKimi || self == .nvidiaStep }
    var supportsHyperMotion: Bool { self == .qwen || self == .xkiroQwen }
    var name: String {
        switch self {
        case .nvidiaKimi: "Kimi K3.1 Pro · NVIDIA"
        case .nvidiaStep: "Step 5 Preview · NVIDIA"
        case .kimi: "Kimi K3"
        case .qwen: "Qwen4 Max"
        case .xkiroQwen: "Qwen3.8 Max (Free) · Xkiro"
        case .pairedMac: "Paired Mac"
        }
    }
}

enum SceneError: LocalizedError {
    case invalidKey, invalidNVIDIAKey, invalidWorkspace, keychain, resources, credentials, timeout, response, interrupted
    case incomplete, declined, storyboardResponse, request(Int)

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
        case .interrupted: "The provider’s response stopped before it finished. Try again."
        case .incomplete: "The model ran out of response space. Try a shorter or simpler scene."
        case .declined: "The provider could not generate a scene for this brief."
        case .storyboardResponse: "The response did not contain a complete storyboard with timed shots and stills. Review the answer and try again."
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
    private static func vault(_ provider: SceneProvider) -> DeviceCredential {
        let service: String
        #if DEBUG && targetEnvironment(simulator)
        service = SceneAPI.fixturePort == nil ? "TextMotion.SceneAPI" : "TextMotion.SceneAPI.Fixture"
        #else
        service = "TextMotion.SceneAPI"
        #endif
        return DeviceCredential(service: service, account: (provider.usesNVIDIA ? SceneProvider.nvidiaKimi : provider).rawValue)
    }

    static func key(for provider: SceneProvider) -> String? {
        #if DEBUG && targetEnvironment(simulator)
        if SceneAPI.fixturePort != nil && ProcessInfo.processInfo.environment["TEXT_MOTION_SCENE_FIXTURE_KEY"] == "1" {
            return SceneAPI.fixtureKey
        }
        #endif
        let key = vault(provider).load()
        #if DEBUG && targetEnvironment(simulator)
        if key == SceneAPI.fixtureKey && SceneAPI.fixturePort == nil { return nil }
        #endif
        return key
    }

    static func save(_ key: String, for provider: SceneProvider) throws {
        guard !key.isEmpty, key.utf8.allSatisfy({ (33...126).contains($0) }) else { throw SceneError.invalidKey }
        if provider.usesNVIDIA && !key.hasPrefix("nvapi-") { throw SceneError.invalidNVIDIAKey }
        try vault(provider).save(key)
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

final class SceneRedirectDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct SceneRequest {
    fileprivate let urlRequest: URLRequest
    fileprivate let streams: Bool
    fileprivate let resourceTimeout: TimeInterval

    var inspectionText: String {
        let url = urlRequest.url?.absoluteString ?? ""
        let headers = (urlRequest.allHTTPHeaderFields ?? [:]).sorted { $0.key < $1.key }
            .map { "\($0.key): \($0.value)" }.joined(separator: "\n")
        let body = urlRequest.httpBody.map { String(decoding: $0, as: UTF8.self) } ?? ""
        return "POST \(url)\n\(headers)\nAuthorization: Bearer [redacted]\n\n\(body)"
    }
}

struct SceneTokenUsage: Decodable, Sendable {
    let input: Int?
    let output: Int?
    let reasoning: Int?
    let cachedInput: Int?
    private let reportedTotal: Int?

    var total: Int? {
        if let reportedTotal { return reportedTotal }
        guard let input, let output else { return nil }
        let sum = input.addingReportingOverflow(output)
        return sum.overflow ? nil : sum.partialValue
    }

    var hasCounts: Bool { input != nil || output != nil || total != nil || reasoning != nil || cachedInput != nil }

    private enum CodingKeys: String, CodingKey {
        case prompt_tokens, completion_tokens, total_tokens
        case prompt_tokens_details, completion_tokens_details, cached_tokens, reasoning_tokens
    }

    init(from decoder: any Decoder) {
        let fields = try? decoder.container(keyedBy: CodingKeys.self)
        let prompt = try? fields?.nestedContainer(keyedBy: CodingKeys.self, forKey: .prompt_tokens_details)
        let completion = try? fields?.nestedContainer(keyedBy: CodingKeys.self, forKey: .completion_tokens_details)
        input = Self.count(in: fields, for: .prompt_tokens)
        output = Self.count(in: fields, for: .completion_tokens)
        reportedTotal = Self.count(in: fields, for: .total_tokens)
        reasoning = Self.count(in: completion, for: .reasoning_tokens)
        cachedInput = Self.count(in: prompt, for: .cached_tokens)
    }

    private static func count(in container: KeyedDecodingContainer<CodingKeys>?, for key: CodingKeys) -> Int? {
        guard let value = try? container?.decode(Int.self, forKey: key), value >= 0 else { return nil }
        return value
    }
}

enum SceneResponseEvent: Sendable {
    case headers(status: Int, contentType: String?, requestID: String?)
    case wire(String)
    case answer(String)
    case reasoning(String)
    case usage(SceneTokenUsage)
    case finish(String)
    case streamDone
}

enum SceneGeneration {
    case storyboard
    case revision(SceneStoryboard, notes: String)
    case animation(approved: SceneStoryboard, repair: SceneRepair? = nil)
    case hyperMotion(format: HyperMotionFormat, revision: HyperMotionRevision? = nil, repair: SceneRepair? = nil)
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

    private struct Message: Decodable {
        let content: String?
        let reasoning: String?

        private enum CodingKeys: String, CodingKey { case content, reasoning, reasoning_content }

        init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            content = try values.decodeIfPresent(String.self, forKey: .content)
            reasoning = (try? values.decodeIfPresent(String.self, forKey: .reasoning_content))
                ?? (try? values.decodeIfPresent(String.self, forKey: .reasoning))
        }
    }

    private struct Completion: Decodable {
        struct Choice: Decodable {
            let message: Message
            let finish_reason: String?
        }
        let choices: [Choice]
        let usage: SceneTokenUsage?
    }

    private struct StreamChunk: Decodable {
        struct Choice: Decodable {
            let delta: Message?
            let finish_reason: String?
        }
        struct Failure: Decodable {}
        let choices: [Choice]?
        let error: Failure?
        let object: String?
        let usage: SceneTokenUsage?
    }

    static func isWorkspace(_ value: String) -> Bool {
        value.utf8.count <= 63 && value.range(of: #"^[a-z0-9]+(?:-[a-z0-9]+)*$"#, options: .regularExpression) != nil
    }

    func makeRequest(_ inputs: ProjectInputs, provider: SceneProvider, workspace: String, generation: SceneGeneration,
                     storyboardRepair: SceneRepair? = nil, systemPrompt: String? = nil) throws -> SceneRequest {
        var data: [String: Any] = [
            "brief": inputs.brief, "exactCopy": inputs.exactCopy as Any? ?? NSNull(),
            "assets": inputs.attachments.enumerated().map { index, asset -> [String: Any] in
                ["index": index, "name": asset.name, "hasTransparency": asset.hasTransparency]
            }
        ]
        switch generation {
        case .storyboard:
            break
        case .revision(let board, let notes):
            data["previousStoryboard"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(board))
            data["revisionNotes"] = notes
        case .animation(let board, let repair):
            data["approvedStoryboard"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(board))
            if let repair {
                data["previousHtml"] = repair.previousSource
                data["diagnostics"] = repair.diagnostic
            }
        case .hyperMotion(_, let revision, let repair):
            data["assets"] = inputs.attachments.enumerated().map { index, asset in
                ["index": index, "name": asset.name, "hasTransparency": asset.hasTransparency,
                 "path": HyperMotionPage.assetPath(index)] as [String: Any]
            }
            if let revision {
                data["currentHtml"] = revision.currentHTML
                data["revisionNotes"] = revision.notes
            }
            if let repair {
                data["previousHtml"] = repair.previousSource
                data["diagnostics"] = repair.diagnostic
            }
        }
        if let storyboardRepair {
            data["diagnostics"] = storyboardRepair.diagnostic
            data["previousAnswer"] = storyboardRepair.previousSource
        }
        let input = try JSONSerialization.data(withJSONObject: data, options: [.sortedKeys])
        var content: [[String: Any]] = [["type": "text", "text": String(decoding: input, as: UTF8.self)]]
        for image in inputs.attachments {
            content.append(["type": "image_url", "image_url": ["url": "data:image/png;base64,\(image.data.base64EncodedString())"]])
        }
        let instructions = try systemPrompt ?? FullScenePage.instructions(for: generation,
                                                           hasTransparentAssets: inputs.attachments.contains(where: \.hasTransparency))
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
        case .nvidiaKimi:
            url = URL(string: "https://integrate.api.nvidia.com/v1/chat/completions")
            body = ["model": "moonshotai/kimi-k3.1-pro", "max_tokens": 16384, "seed": 0,
                    "stream": true, "stream_options": ["include_usage": true], "reasoning_effort": "low"]
        case .nvidiaStep:
            url = URL(string: "https://integrate.api.nvidia.com/v1/chat/completions")
            body = ["model": "stepfun-ai/step-5-preview", "max_tokens": 16384, "stream": true]
        case .kimi:
            url = URL(string: "https://api.moonshot.ai/v1/chat/completions")
            body = ["model": "kimi-k3", "max_completion_tokens": 36000, "reasoning_effort": "high"]
        case .qwen:
            guard Self.isWorkspace(workspace) else { throw SceneError.invalidWorkspace }
            url = URL(string: "https://\(workspace).ap-southeast-1.maas.aliyuncs.com/compatible-mode/v1/chat/completions")
            body = ["model": audio ? "qwen3.8-max" : "qwen4-max", "enable_thinking": !audio,
                    "stream": true, "stream_options": ["include_usage": true]]
        case .xkiroQwen:
            url = URL(string: "https://api.xkiro.com/v1/chat/completions")
            body = ["model": "qwen/qwen3.8-max:free", "max_tokens": 36000,
                    "stream": true, "stream_options": ["include_usage": true], "reasoning_effort": "on"]
        case .pairedMac:
            throw SceneError.credentials
        }
        #if DEBUG && targetEnvironment(simulator)
        if let port = Self.fixturePort {
            url = URL(string: "http://127.0.0.1:\(port)/chat/completions")
        }
        #endif
        guard let url else { throw SceneError.invalidWorkspace }

        if audio && provider == .xkiroQwen { body.removeValue(forKey: "reasoning_effort") }
        body["messages"] = [
            ["role": "system", "content": instructions],
            ["role": "user", "content": content]
        ]
        var request = URLRequest(url: url, timeoutInterval: audio ? 30 : 20 * 60)
        request.httpMethod = "POST"
        let streams = body["stream"] as? Bool == true
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(streams ? "text/event-stream" : "application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        return SceneRequest(urlRequest: request, streams: streams, resourceTimeout: audio ? 10 * 60 : 25 * 60)
    }

    func generate(_ scene: SceneRequest, key: String, observe: Observer? = nil) async throws -> String {
        #if DEBUG && targetEnvironment(simulator)
        if Self.fixturePort != nil && key != Self.fixtureKey { throw SceneError.invalidKey }
        #endif
        var request = scene.urlRequest
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")

        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = request.timeoutInterval
        configuration.timeoutIntervalForResource = scene.resourceTimeout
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
            let completion = try? JSONDecoder().decode(Completion.self, from: bytes)
            if let observe, let usage = completion?.usage { await observe(.usage(usage)) }
            guard let choice = completion?.choices.first else {
                throw SceneError.response
            }
            if let observe {
                if let reasoning = choice.message.reasoning { await observe(.reasoning(reasoning)) }
                if let source = choice.message.content { await observe(.answer(source)) }
                if let reason = choice.finish_reason { await observe(.finish(reason)) }
            }
            if let error = finishError(choice.finish_reason) { throw error }
            guard let source = choice.message.content else { throw SceneError.response }
            return source
        } catch let error as URLError {
            switch error.code {
            case .timedOut: throw SceneError.timeout
            case .networkConnectionLost: throw SceneError.interrupted
            default: throw error
            }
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
        var terminalError: SceneError?
        for try await line in bytes.lines {
            if let observe { await observe(.wire(line + "\n")) }
            guard line.hasPrefix("data:") else { continue }
            let data = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if data == "[DONE]" {
                if let observe { await observe(.streamDone) }
                if let terminalError { throw terminalError }
                guard !source.isEmpty else { throw SceneError.response }
                return source
            }
            guard !data.isEmpty else { continue }
            guard let event = try? decoder.decode(StreamChunk.self, from: Data(data.utf8)) else {
                throw SceneError.interrupted
            }
            if let observe, let usage = event.usage { await observe(.usage(usage)) }
            guard event.error == nil, event.object != "error" else { throw terminalError ?? SceneError.interrupted }
            guard let choice = event.choices?.first else { continue }
            if let observe, let reasoning = choice.delta?.reasoning { await observe(.reasoning(reasoning)) }
            if let fragment = choice.delta?.content {
                size += fragment.utf8.count
                guard size <= 1024 * 1024 else { throw SceneError.response }
                source += fragment
                if let observe { await observe(.answer(fragment)) }
            }
            if let reason = choice.finish_reason {
                if let observe { await observe(.finish(reason)) }
                // The provider can send usage after a terminal finish reason.
                terminalError = terminalError ?? finishError(reason)
            }
        }
        throw terminalError ?? SceneError.interrupted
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

    private func finishError(_ reason: String?) -> SceneError? {
        switch reason {
        case "length": .incomplete
        case "content_filter": .declined
        default: nil
        }
    }
}
