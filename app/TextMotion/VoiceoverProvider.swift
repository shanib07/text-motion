import Foundation

enum VoiceoverProvider: String, CaseIterable, Codable, Identifiable {
    case elevenLabs = "ElevenLabs"
    case cartesia = "Cartesia"

    var id: Self { self }

    private static let selectionKey = "TextMotionVoiceoverProvider"
    private static let cartesiaVoiceKey = "TextMotionCartesiaVoiceID"
    private static let cartesiaCredential = DeviceCredential(service: "TextMotion.Voiceover", account: "cartesia")

    static var selected: Self {
        #if DEBUG && targetEnvironment(simulator)
        if SceneAPI.fixturePort != nil {
            return ProcessInfo.processInfo.environment["TEXT_MOTION_VOICE_FIXTURE"] == "cartesia" ? .cartesia : .elevenLabs
        }
        #endif
        if let raw = UserDefaults.standard.string(forKey: selectionKey), let provider = Self(rawValue: raw) {
            return provider
        }
        return ElevenLabsSettings.key == nil ? .cartesia : .elevenLabs
    }

    func select() {
        #if DEBUG && targetEnvironment(simulator)
        if SceneAPI.fixturePort != nil { return }
        #endif
        UserDefaults.standard.set(rawValue, forKey: Self.selectionKey)
    }

    var key: String? {
        switch self {
        case .elevenLabs: ElevenLabsSettings.key
        case .cartesia: Self.cartesiaKey
        }
    }

    private static var cartesiaKey: String? {
        #if DEBUG && targetEnvironment(simulator)
        if SceneAPI.fixturePort != nil {
            return ProcessInfo.processInfo.environment["TEXT_MOTION_VOICE_FIXTURE"] == "cartesia" ? Cartesia.fixtureKey : nil
        }
        #endif
        return cartesiaCredential.load()
    }

    func saveKey(_ key: String) throws {
        switch self {
        case .elevenLabs: try ElevenLabsSettings.save(key)
        case .cartesia:
            #if DEBUG && targetEnvironment(simulator)
            guard SceneAPI.fixturePort == nil else { throw SceneError.invalidKey }
            #endif
            try Self.cartesiaCredential.save(key)
        }
    }

    func removeKey() throws {
        switch self {
        case .elevenLabs: try ElevenLabsSettings.remove()
        case .cartesia:
            #if DEBUG && targetEnvironment(simulator)
            guard SceneAPI.fixturePort == nil else { return }
            #endif
            try Self.cartesiaCredential.remove()
        }
    }

    private var voiceKey: String {
        self == .cartesia ? Self.cartesiaVoiceKey : ElevenLabsSettings.voiceKey
    }

    var preferredVoice: String? {
        let value = UserDefaults.standard.string(forKey: voiceKey) ?? ""
        return validVoiceID(value) ? value : nil
    }

    func savePreferredVoice(_ value: String?) {
        UserDefaults.standard.set(value, forKey: voiceKey)
    }

    func validVoiceID(_ value: String) -> Bool {
        switch self {
        case .elevenLabs: ElevenLabs.validVoiceID(value)
        case .cartesia: UUID(uuidString: value) != nil
        }
    }

    static func languageCode(_ value: String) -> String? {
        let code = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard code.range(of: #"^[a-z]{2,3}$"#, options: .regularExpression) != nil else { return nil }
        return code
    }

    struct Voice: Codable, Identifiable {
        let id: String
        let name: String
        let description: String?
        let labels: [String: String]?

        enum CodingKeys: String, CodingKey {
            case id = "voice_id", name, description, labels
        }
    }

    struct Catalog {
        let voices: [Voice]
        let accountReadAllowed: Bool

        func available(preferred: String?) -> [Voice] {
            guard let preferred, !voices.contains(where: { $0.id == preferred }) else { return voices }
            return [Voice(id: preferred, name: "Preferred voice", description: nil, labels: nil)] + voices
        }
    }

    struct Speech {
        let audio: Data
        let spokenRange: ClosedRange<Double>?
    }

    static let sampleRate: UInt32 = 24_000

    var initialCatalog: Catalog {
        Catalog(voices: self == .elevenLabs ? ElevenLabs.presets : [], accountReadAllowed: true)
    }

    func catalog(key: String, language: String? = nil) async throws -> Catalog {
        switch self {
        case .elevenLabs: try await ElevenLabs(key: key).catalog()
        case .cartesia: try await Cartesia(key: key).catalog(language: language)
        }
    }

    func speak(_ line: HyperMotionNarration.Read, key: String, previous: String?, next: String?) async throws -> Speech {
        switch self {
        case .elevenLabs:
            let speech = try await ElevenLabs(key: key).speak(line, previous: previous, next: next)
            return Speech(audio: speech.audio, spokenRange: speech.spokenRange)
        case .cartesia:
            return try await Cartesia(key: key).speak(line)
        }
    }
}
