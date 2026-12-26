import Foundation
import NIOPosix

enum Subprocess {
    struct Result: Sendable {
        let status: Int32
        let output: String
        let errors: String
    }

    static func run(_ arguments: [String], on threads: NIOThreadPool) async throws -> Result {
        let output = Pipe()
        let errors = Pipe()

        async let errorText = threads.runIfActive { text(from: errors) }
        let finished = try await threads.runIfActive {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            process.arguments = arguments
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = output
            process.standardError = errors

            try process.run()
            try output.fileHandleForWriting.close()
            try errors.fileHandleForWriting.close()

            let text = text(from: output)
            process.waitUntilExit()

            return (status: process.terminationStatus, output: text)
        }

        return Result(status: finished.status, output: finished.output, errors: try await errorText)
    }

    private static func text(from pipe: Pipe) -> String {
        let data = (try? pipe.fileHandleForReading.readToEnd()) ?? Data()

        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
