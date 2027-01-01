import CryptoKit
import XCTest
@testable import ZptahSampleData
@testable import ZptahUI

/// Video and audio of a chat: which code is a link, the encrypted copy, and what the screen shows.
@MainActor
final class MediaTests: XCTestCase {
    // MARK: Links

    func testAbsolutePathsWithSpacesAreLinks() throws {
        for (code, path) in [
            ("/Volumes/My Drive/films/demo.mp4", "/Volumes/My Drive/films/demo.mp4"),
            ("/Volumes/SAMPLE 12/code/a-b/.local/run-2/out/demo-2.mp4", "/Volumes/SAMPLE 12/code/a-b/.local/run-2/out/demo-2.mp4"),
            ("~/My Films/first cut.mov", "~/My Films/first cut.mov"),
            ("/Users/me/Screenshot 2026-01-01 at 10.00.00\u{202F}PM.png", "/Users/me/Screenshot 2026-01-01 at 10.00.00\u{202F}PM.png"),
            ("/Volumes/My Drive/films - final/demo (2).mp4", "/Volumes/My Drive/films - final/demo (2).mp4"),
            ("C:\\My Films\\demo.mp4", "C:\\My Films\\demo.mp4"),
            ("D:/My Films/demo.m4v", "D:/My Films/demo.m4v"),
            ("/Volumes/My Drive/notes.md:12", "/Volumes/My Drive/notes.md"),
        ] {
            XCTAssertEqual(FileLink.path(inCode: code), path, code)
            XCTAssertEqual(FileLink.path(of: try XCTUnwrap(FileLink.url(path), path)), path, code)
        }
    }

    func testCommandsWithPathsStayCode() {
        for code in [
            "cat /a/b.txt", "/usr/bin/foo /etc/x.txt", "/bin/cat notes.txt", "/usr/bin/python3 tools/run.py", "/opt/tool/run.sh notes.txt",
            "/opt/tool/run in.mp4 out.mp4", "/opt/tool/run -i in.mp4", "/opt/tool/run ./out.mp4", "/etc/hosts and /etc/x.txt", "~/run.sh /tmp/a.log",
            "open /Volumes/My Drive/demo.mp4", "films/My Drive/demo.mp4", "My demo.mp4", "/Volumes/My Drive/films", "/Volumes/My Drive/demo.xyz",
            "/Volumes/My Drive/a.mp4 | head", "/Volumes/My Drive/a\tb.mp4", "/a b/../c.mp4", "C:\\tools\\run.exe /c demo.mp4",
        ] {
            XCTAssertNil(FileLink.path(inCode: code), code)
        }
    }

    func testVideoAndAudioNamesAreLinks() {
        for end in ["mp4", "mov", "m4v", "webm", "mp3", "m4a", "aac", "wav", "aiff", "caf", "flac", "ogg", "opus", "MP4"] {
            XCTAssertEqual(FileLink.path(inCode: "out/demo.\(end)"), "out/demo.\(end)", end)
            XCTAssertNotNil(MediaType.of("out/demo.\(end)"), end)
        }
        XCTAssertNil(MediaType.of("a.ts"))
        XCTAssertNil(MediaType.of("mp4"))
    }

    func testTheNameDecidesWhenTheTypeSaysNothing() {
        XCTAssertEqual(MediaType.of("a.mov", mime: "application/octet-stream"), MediaType(kind: .video, playable: true))
        XCTAssertEqual(MediaType.of("a.m4a", mime: ""), MediaType(kind: .audio, playable: true))
        XCTAssertEqual(MediaType.of("a.webm", mime: "application/octet-stream"), MediaType(kind: .video, playable: false))
        XCTAssertEqual(MediaType.of("a.webm", mime: "video/webm"), MediaType(kind: .video, playable: false))
        XCTAssertEqual(MediaType.of("a.mp4", mime: "video/mp4"), MediaType(kind: .video, playable: true))
    }

    func testWhatTheComputerRefusedIsToldApart() {
        XCTAssertEqual(MediaFailure.from(code: "too_large", message: ""), .tooLarge)
        XCTAssertEqual(MediaFailure.from(code: "not_found", message: ""), .missing)
        XCTAssertEqual(MediaFailure.from(code: "forbidden", message: ""), .outside)
        XCTAssertEqual(MediaFailure.from(code: "path_denied", message: ""), .hidden)
        XCTAssertEqual(MediaFailure.from(code: "busy", message: ""), .busy)
        XCTAssertEqual(MediaFailure.from(code: "unsupported", message: ""), .notOffered)
        XCTAssertEqual(MediaFailure.from(code: "", message: "Could not read the file"), .refused("Could not read the file"))
        XCTAssertFalse(MediaFailure.tooLarge.canRetry)
        XCTAssertTrue(MediaFailure.offline.canRetry)
    }

    // MARK: The encrypted copy

    private let key = Data(repeating: 7, count: 32).base64EncodedString()
    private let nonce = Data(repeating: 9, count: 8).base64EncodedString()

    private func sealed(_ plain: Data, _ cipher: TransferCipher) throws -> Data {
        let count = cipher.chunks(plain.count)
        var sealed = Data()
        for index in 0..<count {
            let piece = plain.dropFirst(index * cipher.chunkBytes).prefix(cipher.chunkBytes)
            sealed += try cipher.seal(Data(piece), index: index, last: index == count - 1)
        }
        return sealed
    }

    private func sha(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

    private func open(_ sealed: Data, _ cipher: TransferCipher, size: Int, hash: String) throws -> Data {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = folder.appendingPathComponent("sealed"), output = folder.appendingPathComponent("plain")
        try sealed.write(to: input)
        do {
            try cipher.open(input, into: output, size: size, sha256: hash)
        } catch {
            XCTAssertFalse(FileManager.default.fileExists(atPath: output.path), "a part of a file was left")
            throw error
        }
        return try Data(contentsOf: output)
    }

    func testTheChunksOpenBackIntoTheFile() throws {
        let cipher = try TransferCipher(key: key, nonce: nonce, chunkBytes: 16)
        for size in [0, 1, 16, 17, 48, 50] {
            let plain = Data((0..<size).map { UInt8($0) })
            let data = try sealed(plain, cipher)
            XCTAssertEqual(data.count, cipher.sealedLength(size), "\(size)")
            XCTAssertEqual(try open(data, cipher, size: size, hash: sha(plain)), plain, "\(size)")
        }
    }

    /// The desktop's layout (crates/monocode-core file_transfer/crypto.rs): the nonce is the prefix and the index,
    /// the associated data "mt1", the index and the last-chunk byte.
    func testTheLayoutIsTheDesktops() throws {
        let cipher = try TransferCipher(key: key, nonce: nonce, chunkBytes: 16)
        let box = try AES.GCM.seal(Data("hello".utf8), using: SymmetricKey(data: Data(repeating: 7, count: 32)),
                                   nonce: AES.GCM.Nonce(data: Data(repeating: 9, count: 8) + Data([0, 0, 0, 0])),
                                   authenticating: Data([0x6d, 0x74, 0x31, 0, 0, 0, 0, 1]))
        XCTAssertEqual(try open(box.ciphertext + box.tag, cipher, size: 5, hash: sha(Data("hello".utf8))), Data("hello".utf8))
    }

    func testAnAlteredCopyIsRefused() throws {
        let cipher = try TransferCipher(key: key, nonce: nonce, chunkBytes: 16)
        let plain = Data((0..<40).map { UInt8($0) })
        let good = try sealed(plain, cipher)
        var flipped = good
        flipped[3] ^= 1
        let swapped = Data(good[32..<64]) + Data(good[0..<32]) + Data(good[64...])
        for bad in [flipped, swapped, Data(good.dropLast()), good + Data([0])] {
            XCTAssertThrowsError(try open(bad, cipher, size: 40, hash: sha(plain))) { XCTAssertEqual($0 as? MediaFailure, .damaged) }
        }
        XCTAssertThrowsError(try open(good, cipher, size: 40, hash: sha(Data()))) { XCTAssertEqual($0 as? MediaFailure, .damaged) }
        XCTAssertThrowsError(try TransferCipher(key: "short", nonce: nonce, chunkBytes: 16))
    }

    // MARK: The screen

    private func ref(_ name: String) -> FileRef { FileRef(chat: Samples.pixel, path: "/Volumes/My Drive/films/\(name)") }

    private func settle(_ model: MediaModel) async {
        for _ in 0..<500 where model.isLoading { try? await Task.sleep(for: .milliseconds(20)) }
    }

    func testAVideoIsKeptUntilTheScreenCloses() async throws {
        let backend = SampleBackend()
        let model = MediaModel()
        model.start(ref("demo.mp4"), backend: backend, online: true)
        XCTAssertEqual(model.phase, .preparing)
        await settle(model)
        guard case .ready(let file) = model.phase else { return XCTFail("\(model.phase)") }
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.url.path))
        XCTAssertEqual(file.url.lastPathComponent, "demo.mp4")
        model.close()
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.url.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.url.deletingLastPathComponent().path))
    }

    func testRecordingsPlayAndWebMOnlyShares() async {
        let backend = SampleBackend()
        let model = MediaModel()
        model.start(ref("voice note.wav"), backend: backend, online: true)
        await settle(model)
        guard case .ready = model.phase else { return XCTFail("\(model.phase)") }
        model.couldNotPlay()
        guard case .unplayable = model.phase else { return XCTFail("\(model.phase)") }
        model.start(ref("clip.webm"), backend: backend, online: true)
        await settle(model)
        guard case .unplayable(let file) = model.phase else { return XCTFail("\(model.phase)") }
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.url.path))
        model.close()
    }

    func testFailures() async {
        let backend = SampleBackend()
        let model = MediaModel()
        for (name, failure) in [("huge.mov", MediaFailure.tooLarge), ("gone.mp4", .missing), ("private.mp4", .outside)] {
            model.start(ref(name), backend: backend, online: true)
            await settle(model)
            XCTAssertEqual(model.phase, .failed(failure), name)
        }
        model.start(ref("demo.mp4"), backend: backend, online: false)
        XCTAssertEqual(model.phase, .failed(.offline))
        model.start(ref("demo.mp4"), backend: nil, online: true)
        XCTAssertEqual(model.phase, .failed(.offline))
    }

    func testCancelStopsTheDownload() async {
        let model = MediaModel()
        model.start(ref("long take.mp4"), backend: SampleBackend(), online: true)
        for _ in 0..<500 where model.size == nil { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(model.phase, .downloading(received: 25 * 1024 * 1024 / 4, total: 25 * 1024 * 1024))
        model.cancel()
        XCTAssertEqual(model.phase, .cancelled)
        try? await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(model.phase, .cancelled)
    }
}
