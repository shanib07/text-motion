import Foundation

struct Cartesia {
    let key: String
    private static let model = "sonic-3.6"
    #if DEBUG && targetEnvironment(simulator)
    static let fixtureKey = "text-motion-cartesia-fixture"
    #endif

    enum Failure: LocalizedError {
        case key, response, missingTimestamps, request(Int)

        var errorDescription: String? {
            switch self {
            case .key: "Cartesia rejected the API key or denied access. Check Voiceover Settings."
            case .response: "Cartesia did not return playable audio."
            case .missingTimestamps: "Cartesia returned audio without usable word timings. Try recording the line again."
            case .request(let status): "The Cartesia request failed (HTTP \(status)). Check the selected voice, language, or account usage."
            }
        }
    }

    func catalog(language: String?) async throws -> VoiceoverProvider.Catalog {
        struct Voice: Decodable {
            struct Accent: Decodable {
                let accent: String?
                let locale: String?
            }

            let id: String
            let name: String
            let description: String?
            let tagline: String?
            let language: String?
            let gender: String?
            let accents: [Accent]?

            var entry: VoiceoverProvider.Voice {
                let labels = [
                    "language": language,
                    "gender": gender,
                    "accent": accents?.compactMap { $0.accent }.prefix(6).joined(separator: ", "),
                    "locales": accents?.compactMap { $0.locale }.prefix(8).joined(separator: ", "),
                ].compactMapValues { $0 }
                return .init(id: id, name: name, description: tagline ?? description, labels: labels)
            }
        }
        struct Page: Decodable { let data: [Voice] }

        var query = [URLQueryItem(name: "limit", value: "100")]
        if let language { query.append(URLQueryItem(name: "language", value: language)) }
        let data = try await request("/voices", query: query)
        let page = try JSONDecoder().decode(Page.self, from: data)
        var seen = Set<String>()
        let voices = page.data.filter {
            VoiceoverProvider.cartesia.validVoiceID($0.id) && !$0.name.isEmpty && seen.insert($0.id).inserted
        }
        return .init(voices: voices.map(\.entry), accountReadAllowed: true)
    }

    func speak(_ line: HyperMotionNarration.Read) async throws -> VoiceoverProvider.Speech {
        struct Request: Encodable {
            struct Format: Encodable {
                var container = "raw"
                var encoding = "pcm_s16le"
                var sample_rate = VoiceoverProvider.sampleRate
            }
            struct Delivery: Encodable {
                let speed: Double
                let emotion: String?
            }

            var model_id = Cartesia.model
            let transcript: String
            let voice: String
            let language: String
            var output_format = Format()
            var add_timestamps = true
            let generation_config: Delivery?
        }

        let speed: Double
        let emotion: String?
        switch line.delivery {
        case .natural: (speed, emotion) = (1, nil)
        case .warm: (speed, emotion) = (0.97, "content")
        case .calm: (speed, emotion) = (0.95, "calm")
        case .upbeat: (speed, emotion) = (1.03, "enthusiastic")
        case .serious: (speed, emotion) = (0.96, "determined")
        case .dramatic: (speed, emotion) = (0.95, "anticipation")
        case .whispered: (speed, emotion) = (0.92, "calm")
        }
        let delivery = Request.Delivery(speed: speed, emotion: line.language == "en" ? emotion : nil)
        let body = Request(transcript: line.text, voice: line.voiceID, language: line.language, generation_config: delivery)
        let data = try await request("/tts/sse", body: JSONEncoder().encode(body))
        return try Self.decodeSpeech(data)
    }

    private static func decodeSpeech(_ response: Data) throws -> VoiceoverProvider.Speech {
        struct Event: Decodable {
            struct Timings: Decodable {
                let start: [Double]
                let end: [Double]
            }
            let type: String
            let data: Data?
            let status_code: Int?
            let word_timestamps: Timings?
        }

        let decoder = JSONDecoder()
        var audio = Data()
        var first: Double?
        var last: Double?
        var complete = false
        for line in String(decoding: response, as: UTF8.self).split(whereSeparator: \.isNewline) where line.hasPrefix("data:") {
            try Task.checkCancellation()
            let payload = line.dropFirst(5).drop(while: \.isWhitespace)
            let event = try decoder.decode(Event.self, from: Data(payload.utf8))
            switch event.type {
            case "chunk":
                if let chunk = event.data { audio.append(chunk) }
            case "timestamps":
                if let timings = event.word_timestamps, timings.start.count == timings.end.count {
                    for (start, end) in zip(timings.start, timings.end) where start.isFinite && end.isFinite && start >= 0 && end > start {
                        first = min(first ?? start, start)
                        last = max(last ?? end, end)
                    }
                }
            case "error": throw Failure.request(event.status_code ?? 500)
            case "done": complete = true
            default: break
            }
        }
        guard complete, !audio.isEmpty, audio.count <= 4 * 1024 * 1024, audio.count.isMultiple(of: 2) else {
            throw Failure.response
        }
        let length = Double(audio.count / 2) / Double(VoiceoverProvider.sampleRate)
        guard let first, let last, first < length, last > first else { throw Failure.missingTimestamps }
        return .init(audio: audio, spokenRange: first...min(last, length))
    }

    private func request(_ path: String, query: [URLQueryItem] = [], body: Data? = nil) async throws -> Data {
        var endpoint = URLComponents()
        endpoint.scheme = "https"
        endpoint.host = "api.cartesia.ai"
        #if DEBUG && targetEnvironment(simulator)
        if let port = SceneAPI.fixturePort {
            guard key == Self.fixtureKey else { throw Failure.key }
            endpoint.scheme = "http"
            endpoint.host = "127.0.0.1"
            endpoint.port = port
        }
        #endif
        endpoint.path = path
        if !query.isEmpty { endpoint.queryItems = query }
        guard let url = endpoint.url else { throw Failure.response }

        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = body == nil ? "GET" : "POST"
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("2026-08-14", forHTTPHeaderField: "Cartesia-Version")
        request.setValue(body == nil ? "application/json" : "text/event-stream", forHTTPHeaderField: "Accept")
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForResource = 60
        let session = URLSession(configuration: configuration, delegate: SceneRedirectDelegate(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw Failure.response }
        switch http.statusCode {
        case 200..<300: return data
        case 401, 403: throw Failure.key
        default: throw Failure.request(http.statusCode)
        }
    }
}
