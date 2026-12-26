import Vapor

struct Video: Content, Equatable {
    let id: String
    var title: String
    let duration: Double
    let size: Int64
    var thumbnail: String?

    static let longestTitle = 120

    var filename: String { "\(id).mp4" }
    var thumbnailFilename: String { "\(id).jpg" }

    static func makeID(title: String) -> String {
        let words = title
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .lowercased()
            .split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }
            .joined(separator: "-")
        let suffix = UUID().uuidString.prefix(8).lowercased()

        return words.isEmpty ? String(suffix) : "\(words.prefix(40))-\(suffix)"
    }

    static func validTitle(_ text: String?) throws -> String {
        let title = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...longestTitle).contains(title.count) else {
            throw Abort(.unprocessableEntity, reason: "Give the video a title of up to \(longestTitle) characters.")
        }

        return title
    }
}

struct PhoneVideo: Content {
    let id: String
    let title: String
    let duration: Double
    let size: Int64
    let url: String

    init(_ video: Video) {
        id = video.id
        title = video.title
        duration = video.duration
        size = video.size
        url = "/media/\(video.filename)"
    }
}
