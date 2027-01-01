import Foundation
import Network
import ZptahUI

/// Videos and recordings: the computer seals the file and puts it on the server (`file.prepare`), the phone downloads
/// it with its session and opens it chunk by chunk, as the web app does. It goes through disk the whole way.
extension LinkBackend: MediaBackend {
    var onMobileData: Bool { NetworkCost.shared.expensive }

    func media(_ ref: FileRef, progress: @escaping @MainActor @Sendable (MediaProgress) -> Void) async throws -> MediaFile {
        do {
            return try await fetchMedia(ref, progress: progress)
        } catch MediaDownload.Gone.gone {
            // Removed from the server between the computer's look and ours: it uploads it again.
            do { return try await fetchMedia(ref, progress: progress) } catch MediaDownload.Gone.gone { throw MediaFailure.network }
        }
    }

    private func fetchMedia(_ ref: FileRef, progress: @escaping @MainActor @Sendable (MediaProgress) -> Void) async throws -> MediaFile {
        // The ids are of this computer.
        guard model.currentDesktop?.id == desktopId, let desktopId, model.confirmed else { throw MediaFailure.offline }
        if let offered = model.desktopState["capabilities"] as? [String], !offered.contains("fileTransfer") { throw MediaFailure.notOffered }
        progress(.preparing)
        var params: [String: Any] = ["path": ref.path]
        // For a path relative to the chat's folder. The Chief has no folder, and the computer refuses its id here.
        if !ref.chat.isChief {
            params["conversationId"] = ChatTarget(kind: ref.chat.kind == .mono ? "mono" : "session", id: ref.chat.id, title: ref.chat.title).conversationId
        }
        let reply: [String: Any]
        do {
            reply = try await model.request("file.prepare", params)
        } catch LinkError.Desktop(let message, let code, _) {
            throw MediaFailure.from(code: code ?? "", message: message)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw MediaFailure.offline
        }
        try Task.checkCancellation()
        guard let size = (reply["size"] as? NSNumber)?.intValue, size >= 0, let hash = reply["hash"] as? String,
              let object = reply["object"] as? String, object.wholeMatch(of: /[0-9a-f]{64}\.[0-9a-f]{16}/) != nil,
              let key = reply["key"] as? String, let nonce = reply["nonce"] as? String, let chunk = (reply["chunkBytes"] as? NSNumber)?.intValue
        else { throw MediaFailure.damaged }
        if size > MediaFailure.maxBytes { throw MediaFailure.tooLarge }
        let cipher = try TransferCipher(key: key, nonce: nonce, chunkBytes: chunk)

        guard let device = model.prefs.deviceId, let cookie = model.api.cookie,
              let url = URL(string: "\(model.prefs.baseURL)/api/transfers/\(desktopId)/\(object)?device=\(device)") else { throw MediaFailure.signedOut }
        var request = URLRequest(url: url)
        request.setValue("\(WorkerAPI.cookieName)=\(cookie)", forHTTPHeaderField: "Cookie")

        let file: URL
        do { file = try MediaFolder.file(named: ref.name) } catch { throw MediaFailure.noSpace }
        let sealed = file.deletingLastPathComponent().appendingPathComponent(".sealed")
        do {
            let length = cipher.sealedLength(size)
            progress(.downloading(received: 0, total: size))
            try await MediaDownload.run(request, to: sealed, length: length) { received in
                Task { @MainActor in progress(.downloading(received: min(size, Int(Double(received) / Double(length) * Double(size))), total: size)) }
            }
            progress(.opening)
            let open = Task.detached { try cipher.open(sealed, into: file, size: size, sha256: hash) }
            try await withTaskCancellationHandler { try await open.value } onCancel: { open.cancel() }
            try? FileManager.default.removeItem(at: sealed)
            return MediaFile(url: file, size: size, mime: reply["mime"] as? String ?? "")
        } catch {
            MediaFolder.remove(file)
            throw error
        }
    }
}

/// Whether the network in use counts bytes: mobile data, or another phone's hotspot.
private final class NetworkCost: @unchecked Sendable {
    static let shared = NetworkCost()
    private let monitor = NWPathMonitor()
    var expensive: Bool { monitor.currentPath.isExpensive }
    private init() { monitor.start(queue: DispatchQueue(label: "app.zptah.network-cost")) }
}

/// One download to a file, with its progress. The ciphertext is `length` bytes, or it is not what was announced.
private final class MediaDownload: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    enum Gone: Error { case gone }

    private let destination: URL
    private let length: Int
    private let received: @Sendable (Int) -> Void
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Error>?
    /// A task cancelled before anyone waits can end first.
    private var ended: Result<Void, Error>?
    private var outcome: Result<Void, Error>?
    private var percent = -1

    private init(destination: URL, length: Int, received: @escaping @Sendable (Int) -> Void) {
        self.destination = destination
        self.length = length
        self.received = received
    }

    static func run(_ request: URLRequest, to destination: URL, length: Int, received: @escaping @Sendable (Int) -> Void) async throws {
        let delegate = MediaDownload(destination: destination, length: length, received: received)
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.timeoutIntervalForRequest = 60
        #if DEBUG
        config.protocolClasses = WorkerAPI.testProtocols + (config.protocolClasses ?? [])
        #endif
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let task = session.downloadTask(with: request)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                delegate.wait(continuation)
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }

    private func wait(_ continuation: CheckedContinuation<Void, Error>) {
        let ended = lock.withLock {
            if self.ended == nil { self.continuation = continuation }
            return self.ended
        }
        if let ended { continuation.resume(with: ended) }
    }

    private func end(_ result: Result<Void, Error>) {
        let waiting = lock.withLock {
            let waiting = continuation
            continuation = nil
            if waiting == nil { ended = result }
            return waiting
        }
        waiting?.resume(with: result)
    }

    /// The session cookie goes to the server it came from and nowhere else.
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        if totalBytesWritten > length {
            outcome = .failure(MediaFailure.damaged)
            return downloadTask.cancel()
        }
        let now = Int(totalBytesWritten) * 100 / max(1, length)
        guard now != percent else { return }
        percent = now
        received(Int(totalBytesWritten))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        switch (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200:
            do {
                try FileManager.default.moveItem(at: location, to: destination)
                outcome = .success(())
            } catch { outcome = .failure(MediaFailure.noSpace) }
        case 404: outcome = .failure(Gone.gone)
        case 401, 403: outcome = .failure(MediaFailure.signedOut)
        default: outcome = .failure(MediaFailure.network)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let result: Result<Void, Error>
        if let outcome {
            result = outcome
        } else if let error {
            let cause = error as NSError
            if (error as? URLError)?.code == .cancelled {
                result = .failure(CancellationError())
            } else if cause.domain == NSPOSIXErrorDomain && cause.code == Int(ENOSPC) || (error as? URLError)?.code == .cannotWriteToFile {
                result = .failure(MediaFailure.noSpace)
            } else {
                result = .failure(MediaFailure.network)
            }
        } else {
            result = .failure(MediaFailure.network)
        }
        end(result)
    }
}
