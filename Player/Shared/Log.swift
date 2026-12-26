import Foundation
import os

nonisolated enum Log {
    static let access = logger("access")
    static let library = logger("library")
    static let playback = logger("playback")
    static let remote = logger("remote")

    private static func logger(_ category: String) -> Logger {
        Logger(subsystem: "guru.junaid.player", category: category)
    }
}

nonisolated extension Error {
    var logCode: String {
        let error = self as NSError

        return "\(error.domain) \(error.code)"
    }
}
