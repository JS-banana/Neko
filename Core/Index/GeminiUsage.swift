import Darwin
import Foundation

// One serial connection for the lifetime of a refresh. No helper is started for unchanged sessions.
actor GeminiUsage {
    private struct Row: Decodable {
        let id, model: String
        let timestamp: Int64
        let aggregate: Bool
        let input, output, read, write, reasoning: Int
    }

    private var connection: (child: Process, input: FileHandle, output: FileHandle)?
    private lazy var buffer = [UInt8](repeating: 0, count: 65536)

    deinit {
        try? connection?.input.close()
        try? connection?.output.close()
    }

    private func request(_ file: SourceFile) throws -> Data {
        if connection == nil {
            let child = Process()
            child.executableURL = Bundle(for: GeminiUsage.self).bundleURL.appending(
                path: "Contents/Helpers/neko-tokens")
            child.environment = [:]
            child.currentDirectoryURL = URL(filePath: "/")
            let input = Pipe(), output = Pipe()
            child.standardInput = input
            child.standardOutput = output
            child.standardError = FileHandle.nullDevice
            guard fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) == 0 else {
                throw CocoaError(.fileWriteUnknown)
            }
            try child.run()
            connection = (child, input.fileHandleForWriting, output.fileHandleForReading)
        }
        guard let connection else { throw CocoaError(.fileReadUnknown) }
        do {
            let deadline = ContinuousClock.now + .seconds(30)
            try connection.input.write(contentsOf: JSONEncoder().encode(file.url.path) + [10])
            var data = Data()
            var fd = pollfd(fd: connection.output.fileDescriptor, events: Int16(POLLIN), revents: 0)
            while true {
                try Task.checkCancellation()
                guard ContinuousClock.now < deadline else { throw CocoaError(.fileReadUnknown) }
                let ready = poll(&fd, 1, 250)
                if ready == 0 || (ready < 0 && errno == EINTR) { continue }
                guard ready > 0 else { throw CocoaError(.fileReadUnknown) }
                let n = Darwin.read(fd.fd, &buffer, buffer.count)
                if n < 0 && errno == EINTR { continue }
                guard n > 0 else { throw CocoaError(.fileReadCorruptFile) }
                guard data.count + n <= 32 * 1024 * 1024 else { throw CocoaError(.fileReadTooLarge) }
                data.append(buffer, count: n)
                if buffer[n - 1] == 10 { return data }
            }
        } catch {
            // A truncated reply cannot be reused as the next file's response.
            self.connection = nil
            try? connection.input.close()
            try? connection.output.close()
            if connection.child.isRunning { connection.child.terminate() }
            throw error
        }
    }

    func read(_ file: SourceFile) throws -> ParsedFile {
        try Task.checkCancellation()
        let data = try request(file)
        guard SourceFile(file.url, agent: .gemini)?.stamp == file.stamp else {
            throw LogStream.Failure.changedDuringRead
        }

        var result = ParsedFile(cursor: FileCursor())
        for row in try JSONDecoder().decode([Row].self, from: data) {
            guard let date = Timestamp.epoch(Double(row.timestamp) / 1000),
                [row.input, row.output, row.read, row.write, row.reasoning].allSatisfy({ validCount($0) == $0 })
            else { throw CocoaError(.fileReadCorruptFile) }
            let tokens = Tokens(
                input: row.input, output: row.output, read: row.read, write: row.write, reasoning: row.reasoning)
            result.append(
                Generation(id: row.id, date: date, model: row.model, tokens: tokens, aggregate: row.aggregate))
        }
        return result
    }
}
