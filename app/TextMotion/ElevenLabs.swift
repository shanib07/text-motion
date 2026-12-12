import Foundation

enum ElevenLabsSettings {
    static let voiceKey = "TextMotionPreferredVoiceID"

    private static let credential = DeviceCredential(service: "TextMotion.Voiceover", account: "elevenlabs")
    #if DEBUG && targetEnvironment(simulator)
    static let fixtureKey = "text-motion-elevenlabs-fixture"
    #endif

    static var key: String? {
        #if DEBUG && targetEnvironment(simulator)
        if SceneAPI.fixturePort != nil {
            return ProcessInfo.processInfo.environment["TEXT_MOTION_VOICE_FIXTURE"] == "1" ? fixtureKey : nil
        }
        #endif
        return credential.load()
    }

    static func save(_ key: String) throws {
        #if DEBUG && targetEnvironment(simulator)
        guard SceneAPI.fixturePort == nil else { throw SceneError.invalidKey }
        #endif
        try credential.save(key)
    }

    static func remove() throws {
        #if DEBUG && targetEnvironment(simulator)
        guard SceneAPI.fixturePort == nil else { return }
        #endif
        try credential.remove()
    }
}

struct ElevenLabs {
    typealias Voice = VoiceoverProvider.Voice

    struct Speech: Decodable {
        let audio: Data
        let alignment: Alignment?
        let normalizedAlignment: Alignment?

        struct Alignment: Decodable {
            let characters: [String]
            let starts: [Double]
            let ends: [Double]

            enum CodingKeys: String, CodingKey {
                case characters
                case starts = "character_start_times_seconds"
                case ends = "character_end_times_seconds"
            }

            var spokenRange: ClosedRange<Double>? {
                guard characters.count == starts.count, characters.count == ends.count else { return nil }
                var insideTag = false
                var first: Double?
                var last: Double?
                for (index, character) in characters.enumerated() {
                    if character == "[" { insideTag = true }
                    if insideTag {
                        if character == "]" { insideTag = false }
                        continue
                    }
                    if character.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { continue }
                    let start = starts[index]
                    let end = ends[index]
                    guard start.isFinite, end.isFinite, start >= 0, end >= start else { return nil }
                    first = min(first ?? start, start)
                    last = max(last ?? end, end)
                }
                guard let first, let last, last > first else { return nil }
                return first...last
            }
        }

        enum CodingKeys: String, CodingKey {
            case audio = "audio_base64", alignment, normalizedAlignment = "normalized_alignment"
        }

        var spokenRange: ClosedRange<Double>? {
            normalizedAlignment?.spokenRange ?? alignment?.spokenRange
        }
    }

    enum Failure: LocalizedError {
        case key, voicePermission, speechPermission, quota, invalidVoice, invalidLanguage, response, http(Int)

        var errorDescription: String? {
            switch self {
            case .key: "ElevenLabs rejected the API key. Check Voiceover Settings."
            case .voicePermission: "The ElevenLabs key needs Voices Read access to load account voices."
            case .speechPermission: "Enable Text to Speech access on the ElevenLabs key to generate a voiceover."
            case .quota: "ElevenLabs could not generate speech due to a quota or rate limit."
            case .invalidVoice: "This ElevenLabs voice is unavailable for your account. Choose another voice or enter a voice ID."
            case .invalidLanguage: "ElevenLabs could not generate speech in the selected language."
            case .response: "ElevenLabs returned unreadable audio."
            case .http(let code): "The ElevenLabs request failed (HTTP \(code))."
            }
        }
    }

    // Infinity replacements published in the ElevenLabs default-voice help article.
    static let presets = [
        Voice(id: "6WwXjDDEMyNmFG95zycZ", name: "Eldrin", description: "Crisp British baritone", labels: ["accent": "British", "language": "en"]),
        Voice(id: "OZ0L6eISlOejga3XjDFt", name: "Talia", description: "Warm, gentle guide", labels: ["language": "en"]),
        Voice(id: "WQP7cQUF5aAS6Axh5yaa", name: "Elara", description: "Crisp professional narrator", labels: ["language": "en"]),
        Voice(id: "dvbL7qkNGZY1IqPGZAjM", name: "Elowen", description: "Upbeat modern narrator", labels: ["language": "en"]),
    ]

    private let key: String

    init(key: String) { self.key = key }

    static func validVoiceID(_ value: String) -> Bool {
        value.range(of: #"^[A-Za-z0-9_-]{5,64}$"#, options: .regularExpression) != nil
    }

    func catalog() async throws -> VoiceoverProvider.Catalog {
        struct Page: Decodable {
            let voices: [Voice]
            let hasMore: Bool
            let nextPage: String?

            enum CodingKeys: String, CodingKey {
                case voices, hasMore = "has_more", nextPage = "next_page_token"
            }
        }

        var voices: [Voice] = []
        var cursor: String?
        var seenCursors = Set<String>()
        do {
            repeat {
                var query = [URLQueryItem(name: "page_size", value: "100"),
                             URLQueryItem(name: "include_total_count", value: "false"),
                             URLQueryItem(name: "include_custom_rates", value: "false")]
                if let cursor { query.append(URLQueryItem(name: "next_page_token", value: cursor)) }
                let data = try await request("/v2/voices", query: query)
                let page = try JSONDecoder().decode(Page.self, from: data)
                voices.append(contentsOf: page.voices.filter { Self.validVoiceID($0.id) && !$0.name.isEmpty })
                cursor = page.hasMore ? page.nextPage : nil
            } while cursor.map({ seenCursors.insert($0).inserted }) == true
        } catch Failure.voicePermission {
            return .init(voices: Self.presets, accountReadAllowed: false)
        }

        var seen = Set<String>()
        let unique = voices.filter { seen.insert($0.id).inserted }
        return .init(voices: (unique.isEmpty ? Self.presets : unique), accountReadAllowed: true)
    }

    func speak(_ line: HyperMotionNarration.Read, previous: String?, next: String?) async throws -> Speech {
        guard Self.validVoiceID(line.voiceID) else { throw Failure.invalidVoice }
        guard let language = VoiceoverProvider.languageCode(line.language) else { throw Failure.invalidLanguage }
        let text = line.delivery.audioTag.map { "\($0) \(line.text)" } ?? line.text
        var payload = ["text": text, "model_id": "eleven_v4", "language_code": language]
        payload["previous_text"] = previous
        payload["next_text"] = next
        let body = try JSONEncoder().encode(payload)
        let data = try await request("/v1/text-to-speech/\(line.voiceID)/with-timestamps",
                                     query: [URLQueryItem(name: "output_format", value: "pcm_\(VoiceoverProvider.sampleRate)")], body: body)
        guard let speech = try? JSONDecoder().decode(Speech.self, from: data),
              !speech.audio.isEmpty, speech.audio.count <= 4 * 1024 * 1024,
              speech.audio.count.isMultiple(of: MemoryLayout<Int16>.size) else { throw Failure.response }
        return speech
    }

    private func request(_ path: String, query: [URLQueryItem], body: Data? = nil) async throws -> Data {
        var endpoint = URLComponents()
        endpoint.scheme = "https"
        endpoint.host = "api.elevenlabs.io"
        #if DEBUG && targetEnvironment(simulator)
        if let port = SceneAPI.fixturePort {
            guard key == ElevenLabsSettings.fixtureKey else { throw Failure.key }
            endpoint.scheme = "http"
            endpoint.host = "127.0.0.1"
            endpoint.port = port
        }
        #endif
        endpoint.path = path
        endpoint.queryItems = query
        guard let url = endpoint.url else { throw Failure.response }

        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = body == nil ? "GET" : "POST"
        request.setValue(key, forHTTPHeaderField: "xi-api-key")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 60
        let session = URLSession(configuration: config, delegate: SceneRedirectDelegate(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw Failure.response }
        guard (200..<300).contains(http.statusCode) else {
            struct Rejected: Decodable {
                struct Detail: Decodable { let status: String? }
                let detail: Detail?
            }
            let detail = (try? JSONDecoder().decode(Rejected.self, from: data))?.detail?.status
            switch (http.statusCode, detail) {
            case (_, "missing_permissions"), (403, _): throw body == nil ? Failure.voicePermission : Failure.speechPermission
            case (401, _): throw Failure.key
            case (402, _), (429, _), (_, "quota_exceeded"): throw Failure.quota
            case (404, _), (_, "voice_not_found"), (_, "subscription_required"): throw Failure.invalidVoice
            case (_, "invalid_language"), (_, "unsupported_language"): throw Failure.invalidLanguage
            default: throw Failure.http(http.statusCode)
            }
        }
        return data
    }
}
