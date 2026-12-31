import Foundation
import zlib

public enum GzipError: LocalizedError {
    case initFailed(Int32)
    case inflateFailed(Int32)
    case fileOpenFailed(String)

    public var errorDescription: String? {
        switch self {
        case .initFailed(let code): return "Gzip 初始化失败 (code \(code))"
        case .inflateFailed(let code): return "Gzip 解压失败 (code \(code))"
        case .fileOpenFailed(let path): return "无法打开文件: \(path)"
        }
    }
}

public enum GzipDecompressor {
    private static let chunkSize = 64 * 1024

    /// Streaming gzip decompression from a .gz file to a destination file with low memory usage.
    public static func decompressFile(at sourceURL: URL, to destinationURL: URL) throws {
        let inputHandle = try FileHandle(forReadingFrom: sourceURL)
        defer { try? inputHandle.close() }

        let tempURL = destinationURL.deletingLastPathComponent()
            .appendingPathComponent(".tmp-\(UUID().uuidString)-\(destinationURL.lastPathComponent)")
        FileManager.default.createFile(atPath: tempURL.path, contents: nil)
        let outputHandle = try FileHandle(forWritingTo: tempURL)

        var stream = z_stream()
        let initStatus = inflateInit2_(
            &stream,
            MAX_WBITS + 16,
            ZLIB_VERSION,
            Int32(MemoryLayout<z_stream>.size)
        )
        guard initStatus == Z_OK else {
            try? outputHandle.close()
            try? FileManager.default.removeItem(at: tempURL)
            throw GzipError.initFailed(initStatus)
        }
        defer { inflateEnd(&stream) }

        var outBuffer = [UInt8](repeating: 0, count: chunkSize)
        var status: Int32 = Z_OK

        do {
            while status != Z_STREAM_END {
                let inData = inputHandle.readData(ofLength: chunkSize)
                if inData.isEmpty { break }

                try inData.withUnsafeBytes { rawIn in
                    guard let inPtr = rawIn.bindMemory(to: Bytef.self).baseAddress else { return }
                    stream.next_in = UnsafeMutablePointer<Bytef>(mutating: inPtr)
                    stream.avail_in = uInt(inData.count)

                    repeat {
                        let written: Int = try outBuffer.withUnsafeMutableBytes { rawOut in
                            guard let outPtr = rawOut.bindMemory(to: Bytef.self).baseAddress else { return 0 }
                            stream.next_out = outPtr
                            stream.avail_out = uInt(chunkSize)
                            status = inflate(&stream, Z_NO_FLUSH)
                            if status != Z_OK && status != Z_STREAM_END && status != Z_BUF_ERROR {
                                throw GzipError.inflateFailed(status)
                            }
                            return chunkSize - Int(stream.avail_out)
                        }
                        if written > 0 {
                            outputHandle.write(Data(bytes: outBuffer, count: written))
                        }
                    } while stream.avail_out == 0 && status != Z_STREAM_END
                }
            }
            try outputHandle.close()
            if FileManager.default.fileExists(atPath: destinationURL.path) {
                try FileManager.default.removeItem(at: destinationURL)
            }
            try FileManager.default.moveItem(at: tempURL, to: destinationURL)
        } catch {
            try? outputHandle.close()
            try? FileManager.default.removeItem(at: tempURL)
            throw error
        }
    }

    /// In-memory gzip decompression helper (useful for small payloads and unit tests).
    public static func decompress(data: Data) throws -> Data {
        guard !data.isEmpty else { return Data() }
        var stream = z_stream()
        let initStatus = inflateInit2_(
            &stream,
            MAX_WBITS + 16,
            ZLIB_VERSION,
            Int32(MemoryLayout<z_stream>.size)
        )
        guard initStatus == Z_OK else { throw GzipError.initFailed(initStatus) }
        defer { inflateEnd(&stream) }

        var output = Data()
        var outBuffer = [UInt8](repeating: 0, count: chunkSize)
        var status: Int32 = Z_OK

        try data.withUnsafeBytes { rawIn in
            guard let inPtr = rawIn.bindMemory(to: Bytef.self).baseAddress else { return }
            stream.next_in = UnsafeMutablePointer<Bytef>(mutating: inPtr)
            stream.avail_in = uInt(data.count)

            while status != Z_STREAM_END {
                let written: Int = try outBuffer.withUnsafeMutableBytes { rawOut in
                    guard let outPtr = rawOut.bindMemory(to: Bytef.self).baseAddress else { return 0 }
                    stream.next_out = outPtr
                    stream.avail_out = uInt(chunkSize)
                    status = inflate(&stream, Z_NO_FLUSH)
                    if status != Z_OK && status != Z_STREAM_END && status != Z_BUF_ERROR {
                        throw GzipError.inflateFailed(status)
                    }
                    return chunkSize - Int(stream.avail_out)
                }
                if written > 0 {
                    output.append(contentsOf: outBuffer[0..<written])
                } else if status == Z_BUF_ERROR {
                    break
                }
            }
        }
        return output
    }
}
