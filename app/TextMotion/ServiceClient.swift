import CryptoKit
import Foundation
import Security

struct ServiceProblem: Decodable, LocalizedError {
    let message: String
    let retryable: Bool

    var errorDescription: String? { message }
}

enum ClientError: LocalizedError {
    case invalidResponse, changedProject, changedArtifact, invalidVideo, missingMac

    var errorDescription: String? {
        switch self {
        case .missingMac: "Run npm run iphone in the Mac service folder, then rebuild this iPhone app to pair it."
        case .invalidResponse: "The local service returned an unexpected response."
        case .changedProject: "The project changed on the Mac. Reload the current storyboard."
        case .changedArtifact: "The downloaded file does not match this project revision."
        case .invalidVideo: "The service did not return an MP4 file."
        }
    }
}

struct ProjectAttachment: Identifiable, Codable, Sendable {
    let id = UUID()
    let name: String
    let data: Data
    let hasTransparency: Bool

    private enum CodingKeys: String, CodingKey { case name, data, hasTransparency }
}

struct ProjectInputs: Codable {
    let brief: String
    let exactCopy: String?
    let attachments: [ProjectAttachment]
    private(set) var style = "auto"
}

struct ArtifactLinks: Decodable {
    let storyboard: String?
    let animation: String?
    let mp4: String?
}

struct MotionDirection: Decodable {
    let name: String
    let reason: String
    let durationSeconds: Int
    let fps: Int
}

struct MotionReview: Decodable {
    let status: String
    let notes: String?
}

struct ProjectSnapshot: Decodable {
    let projectId: String
    let mode: String
    let currentRevisionId: String?
    let currentBuildId: String?
    let storyboardSha256: String?
    let animationSha256: String?
    let motionSource: String?
    let motionDirection: MotionDirection?
    let motionReview: MotionReview?
    let links: ArtifactLinks
}

struct JobReceipt: Codable {
    let projectId: String
    let jobId: String
    let revisionId: String
    let buildId: String?

    func matches(_ other: JobReceipt) -> Bool {
        projectId == other.projectId && jobId == other.jobId && revisionId == other.revisionId && buildId == other.buildId
    }
}

struct JobProgress: Decodable {
    enum Status: String, Decodable { case queued, running, succeeded, failed }

    let receipt: JobReceipt
    let status: Status
    let phase: String?
    let error: ServiceProblem?

    private enum CodingKeys: String, CodingKey { case status, phase, error }

    init(from decoder: any Decoder) throws {
        receipt = try JobReceipt(from: decoder)
        let values = try decoder.container(keyedBy: CodingKeys.self)
        status = try values.decode(Status.self, forKey: .status)
        phase = try values.decodeIfPresent(String.self, forKey: .phase)
        error = try values.decodeIfPresent(ServiceProblem.self, forKey: .error)
    }
}

struct HTMLArtifact: Identifiable, Sendable {
    enum Kind: Sendable { case storyboard, animation, scene, document }

    let kind: Kind
    let path: String
    let sha256: String
    let source: String
    let duration: Double?

    var id: String { "\(path)#\(sha256)" }
}

private final class PairedMac: NSObject, URLSessionTaskDelegate {
    let host: String
    let fingerprint: String

    init(host: String, fingerprint: String) {
        self.host = host
        self.fingerprint = fingerprint
    }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let space = challenge.protectionSpace
        guard space.authenticationMethod == NSURLAuthenticationMethodServerTrust, space.host.caseInsensitiveCompare(host) == .orderedSame,
              let trust = space.serverTrust, let certificates = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
              let leaf = certificates.first else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        let digest = SHA256.hash(data: SecCertificateCopyData(leaf) as Data).map { String(format: "%02x", $0) }.joined()
        guard digest == fingerprint,
              SecTrustSetAnchorCertificates(trust, [leaf] as CFArray) == errSecSuccess,
              SecTrustSetAnchorCertificatesOnly(trust, true) == errSecSuccess,
              SecTrustEvaluateWithError(trust, nil) else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct ServiceClient {
    private let base: URL?
    private let session: URLSession
    let recoveryScope: String?

    init() {
        let configuration = URLSessionConfiguration.ephemeral
        var delegate: PairedMac?
        #if targetEnvironment(simulator)
        var port = 8787
        #if DEBUG
        if let value = ProcessInfo.processInfo.environment["TEXT_MOTION_TEST_PORT"],
           let testPort = Int(value), (1024...65535).contains(testPort) {
            port = testPort
        }
        #endif
        base = URL(string: "http://127.0.0.1:\(port)")!
        #else
        let info = Bundle.main.infoDictionary
        if let host = info?["TextMotionHost"] as? String, host.hasSuffix(".local"),
           let port = info?["TextMotionPort"] as? String, Int(port) != nil,
           let pin = info?["TextMotionPin"] as? String, pin.count == 64,
           let token = info?["TextMotionToken"] as? String, token.count == 64 {
            base = URL(string: "https://\(host):\(port)")
            delegate = PairedMac(host: host, fingerprint: pin)
            configuration.httpAdditionalHeaders = ["Authorization": "Bearer " + token]
        } else {
            base = nil
        }
        #endif
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = 90
        configuration.urlCache = nil
        recoveryScope = base.map { $0.absoluteString + (delegate?.fingerprint ?? "") }
        session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
    }

    func create(_ inputs: ProjectInputs, key: UUID) async throws -> JobReceipt {
        try await post("/projects", body: inputs, key: key)
    }

    func revise(project: String, revision: String, notes: String, key: UUID) async throws -> JobReceipt {
        try await post("/projects/\(project)/revisions", body: ["baseRevisionId": revision, "notes": notes], key: key)
    }

    func build(project: String, revision: String, hash: String, key: UUID) async throws -> JobReceipt {
        let path = "/projects/\(project)/revisions/\(revision)/builds"
        struct Approval: Encodable { let storyboardSha256: String; let exportAfterBuild: Bool }
        return try await post(path, body: Approval(storyboardSha256: hash, exportAfterBuild: true), key: key)
    }

    func export(project: String, revision: String, build: String, key: UUID) async throws -> JobReceipt {
        let path = "/projects/\(project)/revisions/\(revision)/builds/\(build)/export"
        return try await post(path, body: [String: String](), key: key)
    }

    func progress(_ receipt: JobReceipt) async throws -> JobProgress {
        let path = "/projects/\(receipt.projectId)/jobs/\(receipt.jobId)"
        return try JSONDecoder().decode(JobProgress.self, from: await get(path))
    }

    func project(_ id: String) async throws -> ProjectSnapshot {
        try JSONDecoder().decode(ProjectSnapshot.self, from: await get("/projects/\(id)"))
    }

    func generatesVideoDirectly() async throws -> Bool {
        struct Capabilities: Decodable { let directVideo: Bool }
        return try JSONDecoder().decode(Capabilities.self, from: await get("/projects")).directVideo
    }

    func artifact(_ kind: HTMLArtifact.Kind, path: String?, hash: String?, duration: Double? = nil) async throws -> HTMLArtifact {
        guard let path, let hash else { throw ClientError.invalidResponse }
        let bytes = try await get(path)
        let actual = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        guard actual == hash, let source = String(data: bytes, encoding: .utf8) else {
            throw ClientError.changedArtifact
        }
        return HTMLArtifact(kind: kind, path: path, sha256: actual, source: source, duration: duration)
    }

    func downloadVideo(path: String?, build: String) async throws -> URL {
        guard let path, let buildID = UUID(uuidString: build) else { throw ClientError.invalidResponse }
        let (temporaryFile, response) = try await session.download(from: url(path))
        let status = try http(response)
        guard (200..<300).contains(status.statusCode) else {
            throw try responseError(response, bytes: Data(contentsOf: temporaryFile))
        }
        guard status.mimeType == "video/mp4" else { throw ClientError.invalidVideo }
        let files = FileManager.default
        let cache = try files.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let directory = cache.appending(path: "Exports/\(buildID.uuidString)", directoryHint: .isDirectory)
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        let destination = directory.appending(path: "Text Motion.mp4", directoryHint: .notDirectory)
        if files.fileExists(atPath: destination.path) {
            _ = try files.replaceItemAt(destination, withItemAt: temporaryFile)
        } else {
            try files.moveItem(at: temporaryFile, to: destination)
        }
        return destination
    }

    private func post(_ path: String, body: some Encodable, key: UUID) async throws -> JobReceipt {
        var request = try URLRequest(url: url(path))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(key.uuidString, forHTTPHeaderField: "Idempotency-Key")
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        request.httpBody = try encoder.encode(body)
        let (bytes, response) = try await session.data(for: request)
        try check(response, bytes: bytes)
        return try JSONDecoder().decode(JobReceipt.self, from: bytes)
    }

    private func get(_ path: String) async throws -> Data {
        let (bytes, response) = try await session.data(from: url(path))
        try check(response, bytes: bytes)
        return bytes
    }

    private func url(_ path: String) throws -> URL {
        guard let base else { throw ClientError.missingMac }
        guard path.hasPrefix("/projects/") || path == "/projects",
              let url = URL(string: path, relativeTo: base)?.absoluteURL,
              url.scheme == base.scheme, url.host == base.host, url.port == base.port else {
            throw ClientError.invalidResponse
        }
        return url
    }

    private func http(_ response: URLResponse) throws -> HTTPURLResponse {
        guard let response = response as? HTTPURLResponse else { throw ClientError.invalidResponse }
        return response
    }

    private func check(_ response: URLResponse, bytes: Data) throws {
        let status = try http(response).statusCode
        if !(200..<300).contains(status) { throw responseError(response, bytes: bytes) }
    }

    private func responseError(_ response: URLResponse, bytes: Data) -> any Error {
        struct Envelope: Decodable { let error: ServiceProblem }
        if let envelope = try? JSONDecoder().decode(Envelope.self, from: bytes) { return envelope.error }
        return ClientError.invalidResponse
    }
}
