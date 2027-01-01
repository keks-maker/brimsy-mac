import CryptoKit
import Foundation
import Security

/// Was die Brücke für die iCal-Adressen nicht selbst kann: abrufen und
/// verschlüsseln. Beides ruft sie auf ihrem Kalender-Thread.
enum CalendarHooks {
    /// Trägt ein, wie abgerufen und womit verschlüsselt wird.
    static func register(keys: CalendarKeyStore) {
        CalendarSeal.keys = keys
        brimsy_set_calendar_hooks({ url, len, timeout, max, out in
            let address = String(decoding: UnsafeBufferPointer(start: url, count: len), as: UTF8.self)
            let (code, body) = CalendarFeed.fetch(address, timeout: timeout, max: Int(clamping: max))
            CalendarHooks.put(body, out)
            return code
        }, { data, len, seal, out in
            let input = data.map { Data(bytes: $0, count: len) } ?? Data()
            guard let made = seal ? CalendarSeal.seal(input) : CalendarSeal.unseal(input) else { return false }
            CalendarHooks.put(made, out)
            return true
        })
    }

    private static func put(_ data: Data, _ out: UnsafeMutableRawPointer?) {
        data.withUnsafeBytes { brimsy_bytes_put(out, $0.bindMemory(to: UInt8.self).baseAddress, $0.count) }
    }
}

/// Ein Abruf wie `get_page` der Vorlage: ohne Cookies, Zwischenspeicher und
/// gespeicherte Kennwörter, Umleitungen nur gemeldet, Größe und Zeit begrenzt.
/// Die Adresse ist ein Geheimnis: nichts hier schreibt sie auf.
enum CalendarFeed {
    static let timedOut: Int32 = -1, noNetwork: Int32 = -2, tooBig: Int32 = -3, failed: Int32 = -4
    /// Ohne Angaben zum Mac oder zum User.
    static let userAgent = "Brimsy"
    /// Die Tests hängen einen nachgestellten Server ein.
    static var protocols: [AnyClass] = []

    static var configuration: URLSessionConfiguration {
        let c = URLSessionConfiguration.ephemeral
        c.httpCookieStorage = nil
        c.httpShouldSetCookies = false
        c.urlCache = nil
        c.urlCredentialStorage = nil
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.httpAdditionalHeaders = ["User-Agent": userAgent, "Accept-Language": "*"]
        if !protocols.isEmpty { c.protocolClasses = protocols }
        return c
    }

    /// Blockiert, bis alles da ist. Bei einer Umleitung ist der Rumpf ihr Ziel.
    static func fetch(_ address: String, timeout: Double, max: Int) -> (Int32, Data) {
        guard let url = URL(string: address), url.scheme?.lowercased() == "https", timeout > 0 else { return (failed, Data()) }
        let c = configuration
        c.timeoutIntervalForRequest = timeout
        c.timeoutIntervalForResource = timeout
        let receiver = Receiver(max: max)
        let session = URLSession(configuration: c, delegate: receiver, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        session.dataTask(with: url).resume()
        guard receiver.done.wait(timeout: .now() + timeout + 2) == .success else { return (timedOut, Data()) }
        return receiver.result
    }

    private final class Receiver: NSObject, URLSessionDataDelegate {
        let done = DispatchSemaphore(value: 0)
        private(set) var result: (Int32, Data) = (CalendarFeed.failed, Data())
        private let max: Int
        private var body = Data()
        private var status: Int?
        private var moved: URL?
        private var oversize = false

        init(max: Int) { self.max = max }

        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            moved = request.url
            status = response.statusCode
            completionHandler(nil)
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
            let trust = challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust
            completionHandler(trust ? .performDefaultHandling : .rejectProtectionSpace, nil)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
            status = (response as? HTTPURLResponse)?.statusCode
            oversize = response.expectedContentLength > Int64(max)
            completionHandler(oversize ? .cancel : .allow)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            guard !oversize else { return }
            body.append(data)
            if body.count > max {
                oversize = true
                body = Data()
                dataTask.cancel()
            }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            defer { done.signal() }
            if oversize { return result = (CalendarFeed.tooBig, Data()) }
            if let moved, let status { return result = (Int32(status), Data(moved.absoluteString.utf8)) }
            if let error = error as? URLError {
                switch error.code {
                case .timedOut: result = (CalendarFeed.timedOut, Data())
                case .notConnectedToInternet, .cannotFindHost, .cannotConnectToHost, .networkConnectionLost,
                     .dnsLookupFailed, .secureConnectionFailed:
                    result = (CalendarFeed.noNetwork, Data())
                default: result = (CalendarFeed.failed, Data())
                }
                return
            }
            if error == nil, let status { result = (Int32(status), status < 300 ? body : Data()) }
        }
    }
}

/// Woher der Schlüssel kommt, mit dem Liste und Kopien verschlüsselt sind.
protocol CalendarKeyStore {
    /// 32 Byte; `nil`: gerade nicht zu haben, dann wird nichts überschrieben.
    func key() -> Data?
}

/// Der Schlüssel im Anmelde-Schlüsselbund, beim ersten Kalender erzeugt. macOS
/// bindet ihn an die Signatur der App: eine neuere Fassung mit derselben liest
/// ihn ohne Rückfrage.
final class KeychainKeyStore: CalendarKeyStore {
    private let lock = NSLock()
    private var found: Data??

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "de.keks.brimsy.calendars",
         kSecAttrAccount as String: "seal-key"]
    }

    func key() -> Data? {
        lock.lock()
        defer { lock.unlock() }
        // Auch eine Absage gilt für diesen Lauf: nicht immer wieder fragen.
        if let found { return found }
        let made = load()
        found = .some(made)
        return made
    }

    private func load() -> Data? {
        var ask = query
        ask[kSecReturnData as String] = true
        var item: CFTypeRef?
        switch SecItemCopyMatching(ask as CFDictionary, &item) {
        case errSecSuccess: return item as? Data
        case errSecItemNotFound:
            let key = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
            var add = query
            add[kSecValueData as String] = key
            add[kSecAttrLabel as String] = "Brimsy: calendar addresses"
            return SecItemAdd(add as CFDictionary, nil) == errSecSuccess ? key : nil
        default: return nil
        }
    }
}

/// Für Prüfläufe: nie der echte Schlüsselbund.
final class MemoryKeyStore: CalendarKeyStore {
    private let value: Data?
    init(_ value: Data? = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }) { self.value = value }
    func key() -> Data? { value }
}

/// AES-GCM mit dem Schlüssel aus `keys`.
enum CalendarSeal {
    static var keys: CalendarKeyStore = MemoryKeyStore()

    static func seal(_ plain: Data) -> Data? {
        guard let key = keys.key() else { return nil }
        return try? AES.GCM.seal(plain, using: SymmetricKey(data: key)).combined
    }

    static func unseal(_ shut: Data) -> Data? {
        guard let key = keys.key(), let box = try? AES.GCM.SealedBox(combined: shut) else { return nil }
        return try? AES.GCM.open(box, using: SymmetricKey(data: key))
    }
}
