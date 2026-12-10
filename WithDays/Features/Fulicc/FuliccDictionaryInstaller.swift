import Compression
import Foundation

/// Downloads azooKey's dictionary (Apache-2.0, ~10 MB compressed, ~34 MB unpacked) into the App Group for the keyboard.
/// It's GitHub's tar.gz of the dictionary repository at the commit the converter was built with; the gzip and tar
/// are unpacked here as they stream, with no third-party code.
@MainActor @Observable
final class FuliccDictionaryInstaller {
    static let shared = FuliccDictionaryInstaller()

    nonisolated static let version = "832fbb0d3039dfaa4b2183956f3d96f6b07eec4d"
    nonisolated private static let url = URL(string: "https://codeload.github.com/ensan-hcl/azooKey_dictionary_storage/tar.gz/\(version)")!

    enum Phase: Equatable {
        case idle, downloading(Double), unpacking(Double), failed(String)
    }

    private(set) var phase: Phase = .idle
    private(set) var info = FuliccGroup.dictionaryInfo
    private var task: Task<Void, Never>?

    var isBusy: Bool {
        switch phase {
        case .downloading, .unpacking: true
        default: false
        }
    }

    var needsUpdate: Bool { info.map { $0.version != Self.version } ?? false }

    func refresh() {
        info = FuliccGroup.dictionaryInfo
    }

    func install() {
        guard !isBusy else { return }
        phase = .downloading(0)
        task = Task {
            do {
                let archive = try await download()
                phase = .unpacking(0)
                _ = try await Self.unpack(archive) { progress in
                    Task { @MainActor in self.phase = .unpacking(progress) }
                }
                try? FileManager.default.removeItem(at: archive)
                info = FuliccGroup.dictionaryInfo
                phase = .idle
            } catch is CancellationError {
                phase = .idle
            } catch {
                phase = .failed(error.localizedDescription)
            }
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        phase = .idle
    }

    func remove() {
        guard let directory = FuliccGroup.directory else { return }
        try? FileManager.default.removeItem(at: directory.appendingPathComponent("Dictionary", isDirectory: true))
        if let marker = FuliccGroup.dictionaryMarker { try? FileManager.default.removeItem(at: marker) }
        FuliccGroup.touch()
        info = nil
    }

    private func download() async throws -> URL {
        let watcher = ProgressWatcher { fraction in
            Task { @MainActor in
                if case .downloading = self.phase { self.phase = .downloading(fraction) }
            }
        }
        let (temporary, response) = try await URLSession.shared.download(from: Self.url, delegate: watcher)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw InstallError.http(http.statusCode)
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("fulicc-dictionary.tar.gz")
        try? FileManager.default.removeItem(at: file)
        try FileManager.default.moveItem(at: temporary, to: file)
        return file
    }

    /// Reports how much of the download has come in (GitHub doesn't always say the size, so it's estimated then).
    private final class ProgressWatcher: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
        let report: (Double) -> Void

        init(report: @escaping (Double) -> Void) {
            self.report = report
        }

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                        totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
            let expected = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : 10_400_000
            report(min(Double(totalBytesWritten) / Double(expected), 0.99))
        }

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
    }

    enum InstallError: LocalizedError {
        case http(Int), noGroup, badArchive

        var errorDescription: String? {
            switch self {
            case .http(let code): "ダウンロードできませんでした（\(code)）"
            case .noGroup: "App Group が使えないため、キーボードと辞書を共有できません"
            case .badArchive: "辞書のファイルを展開できませんでした"
            }
        }
    }

    /// gzip → tar → only the `Dictionary/` folder, into a fresh folder that replaces the old one at the end.
    nonisolated private static func unpack(_ archive: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> Int64 {
        guard let directory = FuliccGroup.directory else { throw InstallError.noGroup }
        return try await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            let staging = directory.appendingPathComponent("Dictionary.partial", isDirectory: true)
            try? fm.removeItem(at: staging)
            try fm.createDirectory(at: staging, withIntermediateDirectories: true)

            let input = try FileHandle(forReadingFrom: archive)
            defer { try? input.close() }
            let total = (try? fm.attributesOfItem(atPath: archive.path)[.size] as? Int64) ?? 1
            let header = try input.read(upToCount: 4096) ?? Data()
            let start = try gzipHeaderLength(header)
            try input.seek(toOffset: UInt64(start))
            let compressedLength = Int64(total) - Int64(start) - 8

            let tar = TarReader(destination: staging, keep: "Dictionary/")
            let filter = try OutputFilter(.decompress, using: .zlib) { data in
                if let data { try tar.consume(data) }
            }
            var read: Int64 = 0
            while read < compressedLength {
                try Task.checkCancellation()
                let count = Int(min(1 << 16, compressedLength - read))
                guard let chunk = try input.read(upToCount: count), !chunk.isEmpty else { break }
                try filter.write(chunk)
                read += Int64(chunk.count)
                progress(Double(read) / Double(max(compressedLength, 1)))
            }
            try filter.finalize()
            guard tar.files > 100 else { throw InstallError.badArchive }

            let target = directory.appendingPathComponent("Dictionary", isDirectory: true)
            try? fm.removeItem(at: target)
            try fm.moveItem(at: staging, to: target)
            let info = FuliccGroup.DictionaryInfo(version: version, installed: Date(), bytes: tar.bytes)
            if let marker = FuliccGroup.dictionaryMarker {
                try JSONEncoder().encode(info).write(to: marker, options: .atomic)
            }
            FuliccGroup.touch()
            return tar.bytes
        }.value
    }

    nonisolated private static func gzipHeaderLength(_ data: Data) throws -> Int {
        let b = [UInt8](data)
        guard b.count >= 10, b[0] == 0x1F, b[1] == 0x8B, b[2] == 8 else { throw InstallError.badArchive }
        let flags = b[3]
        var offset = 10
        if flags & 4 != 0 {
            guard b.count >= offset + 2 else { throw InstallError.badArchive }
            offset += 2 + Int(b[offset]) + Int(b[offset + 1]) << 8
        }
        if flags & 8 != 0 {
            while offset < b.count, b[offset] != 0 { offset += 1 }
            offset += 1
        }
        if flags & 16 != 0 {
            while offset < b.count, b[offset] != 0 { offset += 1 }
            offset += 1
        }
        if flags & 2 != 0 { offset += 2 }
        guard offset < b.count else { throw InstallError.badArchive }
        return offset
    }
}

/// A streaming tar reader that writes the entries under one folder (matched anywhere in the path) to disk.
private final class TarReader {
    let destination: URL
    let keep: String
    private(set) var files = 0
    private(set) var bytes: Int64 = 0

    private var buffer = Data()
    private var remaining: Int64 = 0
    private var padding: Int64 = 0
    private var output: FileHandle?
    private var paxPath: String?
    private var collectingPax = false
    private var pax = Data()
    private var finished = false

    init(destination: URL, keep: String) {
        self.destination = destination
        self.keep = keep
    }

    func consume(_ data: Data) throws {
        buffer.append(data)
        while !finished {
            if remaining > 0 {
                guard !buffer.isEmpty else { return }
                let take = Int(min(Int64(buffer.count), remaining))
                let part = buffer.prefix(take)
                if collectingPax {
                    pax.append(part)
                } else if let output {
                    try output.write(contentsOf: part)
                    bytes += Int64(take)
                }
                buffer.removeFirst(take)
                remaining -= Int64(take)
                if remaining == 0 { try endEntry() }
                continue
            }
            if padding > 0 {
                guard !buffer.isEmpty else { return }
                let take = Int(min(Int64(buffer.count), padding))
                buffer.removeFirst(take)
                padding -= Int64(take)
                continue
            }
            guard buffer.count >= 512 else { return }
            let header = buffer.prefix(512)
            buffer.removeFirst(512)
            try startEntry(Data(header))
        }
    }

    private func field(_ header: Data, _ start: Int, _ length: Int) -> String {
        let slice = header[header.startIndex + start ..< header.startIndex + start + length]
        let bytes = slice.prefix { $0 != 0 }
        return String(decoding: bytes, as: UTF8.self)
    }

    private func startEntry(_ header: Data) throws {
        if header.allSatisfy({ $0 == 0 }) {
            finished = true
            return
        }
        let sizeText = field(header, 124, 12).trimmingCharacters(in: CharacterSet(charactersIn: " \0"))
        let size = Int64(sizeText, radix: 8) ?? 0
        let type = header[header.startIndex + 156]
        var name = field(header, 0, 100)
        if field(header, 257, 5) == "ustar" {
            let prefix = field(header, 345, 155)
            if !prefix.isEmpty { name = prefix + "/" + name }
        }
        if let paxPath {
            name = paxPath
            self.paxPath = nil
        }
        remaining = size
        padding = (512 - size % 512) % 512
        collectingPax = false
        output = nil

        switch type {
        case UInt8(ascii: "x"):
            collectingPax = true
            pax = Data()
        case UInt8(ascii: "g"):
            break
        case UInt8(ascii: "0"), 0:
            if let relative = relativePath(name) {
                let url = destination.appendingPathComponent(relative)
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                FileManager.default.createFile(atPath: url.path, contents: nil)
                output = try FileHandle(forWritingTo: url)
                files += 1
            }
        case UInt8(ascii: "5"):
            if let relative = relativePath(name), !relative.isEmpty {
                try FileManager.default.createDirectory(at: destination.appendingPathComponent(relative), withIntermediateDirectories: true)
            }
        default:
            break
        }
        if remaining == 0 { try endEntry() }
    }

    private func endEntry() throws {
        if collectingPax {
            collectingPax = false
            let text = String(decoding: pax, as: UTF8.self)
            for line in text.split(separator: "\n") {
                if let range = line.range(of: " path=") {
                    paxPath = String(line[range.upperBound...])
                }
            }
        }
        try output?.close()
        output = nil
    }

    /// The path inside the kept folder, or nil for anything outside it.
    private func relativePath(_ name: String) -> String? {
        guard let range = name.range(of: keep) else { return nil }
        let relative = String(name[range.upperBound...])
        guard !relative.contains("..") else { return nil }
        return relative.hasSuffix("/") ? String(relative.dropLast()) : relative
    }
}
