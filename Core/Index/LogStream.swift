import Darwin
import Foundation
import libzstd

nonisolated enum LogStream {
    enum Failure: Error {
        case invalidArchive, changedDuringRead
    }

    // Keep at most one unfinished record across buffers. A normal log may end
    // mid-write. In that case the next scan resumes before the incomplete line.
    static func read(
        _ url: URL, offset: Int, length: Int,
        consume: (UnsafeRawBufferPointer, Int, Bool) -> Void
    ) throws -> (offset: Int, oversized: Int) {
        guard offset >= 0, offset <= length else { throw Failure.changedDuringRead }
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        try input.seek(toOffset: UInt64(offset))
        var compressed = url.pathExtension == "zst"
        if url.pathExtension == "zstd" {
            // DSH installations with compression disabled can still have
            // the versioned .zstd suffix.
            let prefix = try input.read(upToCount: 4)
            compressed = prefix == Data([0x28, 0xb5, 0x2f, 0xfd])
            try input.seek(toOffset: 0)
        }
        let stream = compressed ? ZSTD_createDStream() : nil
        defer { if let stream { ZSTD_freeDStream(stream) } }
        if compressed && stream == nil { throw Failure.invalidArchive }
        let chunk = 256 * 1024
        var remain = length - offset
        var buffer = [UInt8](repeating: 0, count: min(remain, chunk))
        var output = [UInt8](repeating: 0, count: compressed ? chunk : 0)
        var pending = Data()
        var complete = offset
        var position = offset
        var oversized = 0
        let maxLine = 32 * 1024 * 1024

        func split(_ data: UnsafeRawBufferPointer) {
            guard let base = data.baseAddress else { return }
            var start = 0
            while start < data.count {
                let head = base.advanced(by: start)
                let newline = memchr(head, 10, data.count - start)
                let count = newline.map { head.distance(to: $0) } ?? data.count - start
                let bytes = UnsafeRawBufferPointer(start: head, count: count)
                position += count
                if position - complete <= maxLine {
                    if pending.isEmpty && newline != nil {
                        if count > 0 { consume(bytes, complete, true) }
                    } else {
                        pending.append(contentsOf: bytes)
                        if newline != nil { pending.withUnsafeBytes { consume($0, complete, true) } }
                    }
                } else if newline != nil {
                    oversized += 1
                }
                guard newline != nil else { break }
                pending.removeAll(keepingCapacity: true)
                start += count + 1
                position += 1
                complete = position
            }
        }

        var unfinished = false
        while remain > 0 {
            try Task.checkCancellation()
            // Reuse the read buffer. NSFileHandle's autoreleased chunks can
            // otherwise retain almost the whole file on a long-running task.
            let bytesRead = buffer.withUnsafeMutableBytes {
                Darwin.read(input.fileDescriptor, $0.baseAddress, min(remain, chunk))
            }
            if bytesRead < 0 && errno == EINTR { continue }
            guard bytesRead > 0 else { throw Failure.changedDuringRead }
            remain -= bytesRead
            try autoreleasepool {
                try buffer.withUnsafeBytes { bytes in
                    let raw = UnsafeRawBufferPointer(rebasing: bytes.prefix(bytesRead))
                    guard let stream else { split(raw); return }
                    var source = ZSTD_inBuffer(src: raw.baseAddress, size: raw.count, pos: 0)
                    try output.withUnsafeMutableBytes { storage in
                        while true {
                            var dest = ZSTD_outBuffer(dst: storage.baseAddress, size: storage.count, pos: 0)
                            let next = ZSTD_decompressStream(stream, &dest, &source)
                            guard ZSTD_isError(next) == 0 else { throw Failure.invalidArchive }
                            unfinished = next != 0
                            split(UnsafeRawBufferPointer(start: storage.baseAddress, count: dest.pos))
                            if source.pos == source.size && (dest.pos < storage.count || !unfinished) { break }
                        }
                    }
                }
            }
        }
        guard !unfinished else { throw Failure.invalidArchive }
        if !pending.isEmpty && position - complete <= maxLine {
            pending.withUnsafeBytes { consume($0, complete, compressed) }
        }
        return (compressed ? length : complete, oversized)
    }
}

extension UnsafeRawBufferPointer {
    nonisolated func containsASCII(_ text: StaticString, within prefix: Int = .max) -> Bool {
        guard let baseAddress else { return false }
        return memmem(baseAddress, Swift.min(count, prefix), text.utf8Start, text.utf8CodeUnitCount) != nil
    }
}
