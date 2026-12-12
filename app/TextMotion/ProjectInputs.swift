import Foundation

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
}
