import Foundation

enum FullScenePage {
    enum ExtractionError: LocalizedError {
        case missingDoctype, missingClosingTag, tooLarge

        var errorDescription: String? {
            switch self {
            case .missingDoctype: "The answer has no <!doctype html> declaration."
            case .missingClosingTag: "The answer ends before the closing </html> tag."
            case .tooLarge: "The HTML exceeds the app’s 1 MiB document limit."
            }
        }
    }

    private static func resource(_ name: String, _ ext: String?) throws -> Data {
        guard let url = Bundle.main.url(forResource: name, withExtension: ext) else { throw SceneError.resources }
        return try Data(contentsOf: url)
    }

    static func extractHTML(_ response: String) throws -> String {
        guard let start = response.range(of: #"<!doctype\s+html\s*>"#, options: [.regularExpression, .caseInsensitive]) else {
            throw ExtractionError.missingDoctype
        }
        guard let end = response.range(of: "</html>", options: [.backwards, .caseInsensitive]),
              start.upperBound <= end.lowerBound else { throw ExtractionError.missingClosingTag }
        let raw = String(response[start.lowerBound..<end.upperBound])
        guard raw.utf8.count <= 1024 * 1024 else { throw ExtractionError.tooLarge }
        return raw
    }

    static func bundledModuleURLs() throws -> [String: String] {
        let modules = [
            "three": "three.module.min",
            "three/addons/geometries/RoundedBoxGeometry.js": "RoundedBoxGeometry",
            "three/addons/environments/RoomEnvironment.js": "RoomEnvironment",
        ]
        return try modules.mapValues { file in
            let source = try resource(file, "js")
            return "data:text/javascript;base64," + source.base64EncodedString()
        }
    }
}
