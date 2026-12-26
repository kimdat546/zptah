import AuthenticationServices
import CryptoKit
import UIKit
import ZptahUI

/// The passkey steps this app cannot do itself, confirmed on a page of the server (web/docs/app-handoff.md). The app
/// makes a PKCE verifier and a state that stay in memory, opens the page in the system's web sheet, and gets back a code
/// that is worth nothing without that verifier.
@MainActor
final class WebHandoff: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let scheme = "zptah"
    static let host = "app-handoff"

    /// What the exchange needs. Lives for one attempt.
    struct Proof {
        let request: String
        let code: String
        let verifier: String
    }

    /// Shows the page and gives back the address it ended on. The tests answer here.
    var show: ((URL) async throws -> URL)?
    private var session: ASWebAuthenticationSession?

    /// `start` gets the PKCE challenge and gives the request of the server. `name` and `detail` are only shown on the page.
    func confirm(on server: String, name: String? = nil, detail: String? = nil, start: (_ challenge: String) async throws -> String) async throws -> Proof {
        let verifier = Self.random(), state = Self.random()
        let request = try await start(Self.challenge(of: verifier))
        guard let page = Self.page(server: server, request: request, state: state, name: name, detail: detail) else {
            throw PasskeySignIn.Failure(errorDescription: "Bad server address")
        }
        let answer = try await (show ?? open)(page)
        return Proof(request: request, code: try Self.code(from: answer, state: state), verifier: verifier)
    }

    nonisolated static func random() -> String {
        Base64URL.encode(SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) })
    }

    /// PKCE S256.
    nonisolated static func challenge(of verifier: String) -> String {
        Base64URL.encode(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    /// Everything is in the fragment, which no server and no referrer gets.
    nonisolated static func page(server: String, request: String, state: String, name: String?, detail: String? = nil) -> URL? {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-_")
        var fragment = "r=\(request)&s=\(state)"
        for (key, value) in [("n", name), ("d", detail)] {
            if let value = value?.addingPercentEncoding(withAllowedCharacters: allowed), !value.isEmpty { fragment += "&\(key)=\(value)" }
        }
        return URL(string: "\(server)/authorize#\(fragment)")
    }

    /// The code of an answer that is exactly this attempt's.
    nonisolated static func code(from url: URL, state: String) throws -> String {
        let wrong = PasskeySignIn.Failure(errorDescription: "The page sent an answer that does not belong to this request.")
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false), parts.scheme == scheme, parts.host == host,
              parts.path.isEmpty, parts.user == nil, parts.port == nil, parts.fragment == nil else { throw wrong }
        let items = parts.queryItems ?? []
        let values = Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { first, _ in first })
        guard items.count == 2, values["state"] == state else { throw wrong }
        if values["error"] == "cancelled" { throw PasskeySignIn.Failure(errorDescription: "Cancelled", cancelled: true) }
        guard let code = values["code"], code.wholeMatch(of: /[A-Za-z0-9_-]{43}/) != nil else { throw wrong }
        return code
    }

    private func open(_ page: URL) async throws -> URL {
        await Self.sheetsGone()
        return try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(url: page, callbackURLScheme: Self.scheme) { url, error in
                Task { @MainActor in self.session = nil }
                if let url { return continuation.resume(returning: url) }
                let cancelled = (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin
                continuation.resume(throwing: PasskeySignIn.Failure(errorDescription: cancelled ? "Cancelled" : error?.localizedDescription ?? "The page could not be opened", cancelled: cancelled))
            }
            session.presentationContextProvider = self
            // Nothing of the browser is used or kept: the page asks for the passkey itself every time.
            session.prefersEphemeralWebBrowserSession = true
            self.session = session
            // It reports a failed start to the handler above.
            session.start()
        }
    }

    /// A sheet of the app that is going away would take the page with it.
    private static func sheetsGone() async {
        for _ in 0..<40 {
            var top = window?.rootViewController
            while let next = top?.presentedViewController {
                if next.isBeingDismissed { break }
                top = next
            }
            guard top?.presentedViewController != nil || top?.isBeingPresented == true else { return }
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    private static var window: UIWindow? {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
    }

    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated { Self.window ?? ASPresentationAnchor() }
    }
}

/// An action the page can confirm for this phone (`AppHandoffAction` in web/protocol).
enum HandoffAction: String {
    case widenSelection = "selection-widen"
    case monoFullAccess = "mono-full-access"
    case monoReset = "mono-reset"
    case monoResetFiles = "mono-reset-files"
    case monoDelete = "mono-delete"
    case browserOn = "mono-browser-on", browserProfile = "mono-browser-profile"
    case browserAct = "mono-browser-act", browserFullAuto = "mono-browser-full-auto"
    case browserUnblock = "mono-browser-unblock", browserAllow = "mono-browser-allow", browserAnySite = "mono-browser-any-site"
    case deviceConfirm = "device-confirm"
    case vaultValue = "vault-value", vaultSite = "vault-site", vaultValueSite = "vault-value-site"
    case vaultRemove = "vault-remove", vaultReveal = "vault-reveal"
}

/// A group of actions that the server's owner turns on (`APP_HANDOFF_ACTIONS`).
enum HandoffFeature: String {
    case monoReset = "mono-reset"
    case monoDelete = "mono-delete"
    case monoBrowser = "mono-browser"
    case deviceConfirm = "device-confirm"
    case vault
    case vaultReveal = "vault-reveal"
}

extension AppModel {
    /// Asks the server whether it has the page. An answer stands until the server changes.
    func checkHandoff() async {
        guard handoff == nil else { return }
        let server = api
        guard let offered = try? await server.handoffOffered(), server.baseURL == prefs.baseURL else { return }
        handoffFeatures = offered.features
        handoff = offered.on
    }

    func offers(_ feature: HandoffFeature) -> Bool { handoff == true && handoffFeatures.contains(feature.rawValue) }

    /// What the computer says it takes from this phone.
    func computerTakes(_ capability: String) -> Bool { (desktopState["capabilities"] as? [String])?.contains(capability) == true }

    /// A single-use ticket for exactly this action, computer, phone and target: a Mono, a waiting
    /// device or an entry of the vault.
    /// Only while the computer it was asked for (`on`) is open.
    func ticket(_ action: HandoffAction, on computer: String?, mono: (id: String, name: String)? = nil, detail: String? = nil, device: String? = nil, entry: (id: String, name: String)? = nil) async throws -> String {
        guard currentDesktop?.id == computer else { throw CancellationError() }
        guard let desktop = currentDesktop, let deviceId = prefs.deviceId else { throw LinkError.NotReady }
        let server = api, turn = accountTurn
        let ticket: String
        do {
            let proof = try await webHandoff.confirm(on: server.baseURL, name: mono?.name ?? entry?.name, detail: detail) {
                try await server.startAction(action.rawValue, desktopId: desktop.id, deviceId: deviceId, monoId: mono?.id, targetDeviceId: device, entryId: entry?.id, challenge: $0)
            }
            ticket = try await server.exchangeAction(proof, for: action.rawValue)
        } catch let failure as PasskeySignIn.Failure where failure.cancelled {
            throw SendRefused(code: "cancelled", message: "The passkey was cancelled. Nothing was changed.")
        } catch is URLError {
            // Not an answer the computer owes: it was not asked yet.
            throw SendRefused(code: "no_ticket", message: "The server could not be reached. Nothing was changed.")
        }
        // The page can stay open for minutes: the ticket is of no use for another account or computer.
        guard turn == accountTurn, currentDesktop?.id == desktop.id else { throw CancellationError() }
        return ticket
    }
}
