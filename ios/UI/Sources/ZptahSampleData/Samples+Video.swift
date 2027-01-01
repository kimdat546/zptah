import AVFoundation
import UIKit
import ZptahUI

/// Videos and recordings of a chat. By the file's name: "huge" is too large, "gone" is not there, "private" is
/// refused, "long take" never finishes; the others are made here and play.
extension SampleBackend: MediaBackend {
    public var onMobileData: Bool { sampleMobileData }

    public func media(_ ref: FileRef, progress: @escaping @MainActor @Sendable (MediaProgress) -> Void) async throws -> MediaFile {
        progress(.preparing)
        try await reading("media")
        if ref.name.hasPrefix("huge") { throw MediaFailure.tooLarge }
        if ref.name.hasPrefix("gone") { throw MediaFailure.missing }
        if ref.name.hasPrefix("private") { throw MediaFailure.outside }
        let total = 25 * 1024 * 1024
        progress(.downloading(received: total / 4, total: total))
        if ref.name.hasPrefix("long take") { try await Task.sleep(for: .seconds(3600)) }
        try await Task.sleep(for: .milliseconds(300))
        progress(.opening)
        let file = try MediaFolder.file(named: ref.name)
        switch MediaType.of(ref.path)?.kind {
        case .audio: try Samples.tone().write(to: file)
        default:
            if MediaType.of(ref.path)?.playable == true { try await Samples.film(to: file) } else { try Data("sample".utf8).write(to: file) }
        }
        let size = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int) ?? 0
        return MediaFile(url: file, size: size, mime: "application/octet-stream")
    }

    func showMedia(_ screen: String) -> Bool {
        guard screen == "media" else { return false }
        openChat(Samples.pixel) { chat in
            chat.subtitle = "Online · storefront"
            chat.items = [
                ChatItem(id: "who", .speaker(name: "Pixel", look: Samples.ghost, time: "9:40")),
                ChatItem(id: "text", .text("""
                The cut is in `/Volumes/My Drive/films/demo.mp4`.

                - `/Volumes/My Drive/films/voice note.wav`
                - `/Volumes/My Drive/films/long take.mp4`
                - `/Volumes/My Drive/films/huge.mov`
                - `/Volumes/My Drive/films/clip.webm`
                - `/Volumes/My Drive/films/gone.mp4`
                - `/Volumes/My Drive/films/private.mp4`

                `cat /tmp/notes.txt` is only a command.
                """)),
            ]
        }
        return true
    }
}

extension Samples {
    /// Two seconds of a 440 Hz tone, as a WAV file.
    static func tone() -> Data {
        let rate = 8000, count = rate * 2
        func bytes<T: FixedWidthInteger>(_ value: T) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
        var data = Data("RIFF".utf8) + bytes(UInt32(36 + count * 2)) + Data("WAVEfmt ".utf8)
        data += bytes(UInt32(16)) + bytes(UInt16(1)) + bytes(UInt16(1)) + bytes(UInt32(rate)) + bytes(UInt32(rate * 2))
        data += bytes(UInt16(2)) + bytes(UInt16(16)) + Data("data".utf8) + bytes(UInt32(count * 2))
        for index in 0..<count { data += bytes(Int16(6000 * sin(Double(index) * 2 * .pi * 440 / Double(rate)))) }
        return data
    }

    /// Three seconds of colour that turns.
    static func film(to url: URL) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let width = 320, height = 180
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
        ])
        writer.add(input)
        guard writer.startWriting() else { throw BackendError("No sample film") }
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<30 {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            var buffer: CVPixelBuffer?
            guard let pool = adaptor.pixelBufferPool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess, let buffer else { throw BackendError("No sample film") }
            CVPixelBufferLockBaseAddress(buffer, [])
            if let base = CVPixelBufferGetBaseAddress(buffer) {
                let count = CVPixelBufferGetBytesPerRow(buffer) * height
                let pixels = base.bindMemory(to: UInt8.self, capacity: count)
                for at in stride(from: 0, to: count, by: 4) {
                    pixels[at] = UInt8(80 + frame * 5)
                    pixels[at + 1] = 60
                    pixels[at + 2] = UInt8(220 - frame * 5)
                    pixels[at + 3] = 255
                }
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 10))
        }
        input.markAsFinished()
        await writer.finishWriting()
    }
}
