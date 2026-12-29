import AppKit
import Security
import Sparkle

/// Sparkle ohne eigene Oberfläche: es sucht, wenn die Brücke es verlangt, und
/// lädt erst nach einem Klick. Was zu sehen ist, zeigen die Einstellungen und
/// die Notch (`engine::update`); Sparkles Automatik und Fenster bleiben aus.
///
/// Zusätzlich zur EdDSA-Signatur muss die neue Fassung dieselbe Apple-Signatur
/// tragen wie die laufende. Sparkle allein ließe einen Wechsel zu, wenn die
/// EdDSA-Signatur stimmt (Schlüsselwechsel), darum wird die entpackte App vor
/// dem Ersetzen selbst geprüft.
///
/// Das geht nur, solange Sparkle ohne Admin-Rechte arbeitet: Als root packt sein
/// Installer in einen Ordner aus, den wir nicht lesen können. Ohne Schreibrecht
/// wird darum gar nicht erst geladen, sondern die Download-Seite geöffnet
/// (`replaceable`).
final class Updater: NSObject {
    static let changed = Notification.Name("BrimsyUpdaterChanged")

    static let repo = "https://github.com/keks-maker/brimsy-mac"

    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }

    /// Sich ersetzen kann nur eine mit Entwickler-Zertifikat signierte Kopie
    /// mit Feed und öffentlichem Schlüssel; ad hoc gebaute (CI) nicht.
    static var possible: Bool {
        let info = Bundle.main.infoDictionary ?? [:]
        return info["SUFeedURL"] is String && info["SUPublicEDKey"] is String && teamIdentifier != nil
    }

    private static var teamIdentifier: String? {
        var code: SecCode?
        var stat: SecStaticCode?
        var info: CFDictionary?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &stat) == errSecSuccess, let stat,
              SecCodeCopySigningInformation(stat, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess
        else { return nil }
        return (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String
    }

    /// Kann die laufende Kopie ohne Admin-Passwort ersetzt werden? Dieselbe
    /// Frage stellt Sparkle (`SPUSystemNeedsAuthorizationAccessForBundlePath`):
    /// App und Ordner beschreibbar, und eine neue Datei lässt sich demselben
    /// Besitzer und derselben Gruppe geben.
    static func replaceable(_ app: URL = Bundle.main.bundleURL) -> Bool {
        let files = FileManager.default
        var owner = stat()
        guard files.isWritableFile(atPath: app.path),
              files.isWritableFile(atPath: app.deletingLastPathComponent().path),
              lstat(app.path, &owner) == 0 else { return false }
        let probe = files.temporaryDirectory.appendingPathComponent("brimsy-owner-\(UUID().uuidString)")
        guard files.createFile(atPath: probe.path, contents: nil) else { return false }
        defer { try? files.removeItem(at: probe) }
        return chown(probe.path, owner.st_uid, owner.st_gid) == 0
    }

    /// Befehle an die Brücke (`update_status`, `update_step`).
    private let report: ([String: Any]) -> Void
    private var sparkle: SPUUpdater?
    /// Die Suche läuft auf Verlangen des Nutzers: die Notch bleibt still.
    private var manual = false
    /// Das Ergebnis dieser Suche ist schon gemeldet.
    private var answered = true
    private var installing = false
    /// Die zuletzt gefundene neue Version, für die Download-Seite.
    private var newest: String?
    /// Vor dem Neustart durch das Update (offenes Terminal freigeben).
    var beforeRelaunch: () -> Void = {}
    private var expected: UInt64 = 0
    private var received: UInt64 = 0
    private var percent = -1

    init(report: @escaping ([String: Any]) -> Void) {
        self.report = report
        super.init()
    }

    func start() {
        report(["cmd": "update_setup", "version": Updater.version, "possible": Updater.possible])
        guard Updater.possible else { return }
        let updater = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: self, delegate: self)
        updater.automaticallyChecksForUpdates = false
        updater.automaticallyDownloadsUpdates = false
        updater.sendsSystemProfile = false
        updater.userAgentString = "Brimsy/\(Updater.version) (Mac)"
        #if BRIMSY_UPDATE_TEST
        UpdateTest.seed()
        #endif
        forgetSkipped()
        do {
            try updater.start()
            sparkle = updater
        } catch {
            NSLog("brimsy: update: %@", error.localizedDescription)
        }
        #if BRIMSY_UPDATE_TEST
        UpdateTest.start(self)
        #endif
    }

    /// Nur fragen, ob es etwas Neueres gibt; geladen wird nichts.
    func check(manual: Bool) {
        guard let sparkle, !sparkle.sessionInProgress else { return }
        self.manual = manual
        answered = false
        send(["cmd": "update_status", "status": "checking"])
        forgetSkipped()
        sparkle.checkForUpdateInformation()
    }

    /// Laden, prüfen, ersetzen, neu starten.
    func install() {
        guard let sparkle, !installing else { return }
        guard !sparkle.sessionInProgress else { return }
        guard Updater.replaceable() else {
            // Sparkle fragte nach dem Admin-Passwort und ersetzte dann doch nie.
            show(Updater.page(newest))
            return step("idle")
        }
        forgetSkipped()
        installing = true
        (expected, received, percent) = (0, 0, -1)
        step("getting", 0)
        sparkle.checkForUpdates()
    }

    /// Die Seite der neuesten gefundenen Version, sonst aller.
    static func page(_ version: String?) -> URL {
        let digits = { (s: Substring) in !s.isEmpty && s.allSatisfy(\.isNumber) }
        let safe = version.flatMap { v in
            v.split(separator: ".", omittingEmptySubsequences: false).allSatisfy(digits) ? v : nil
        }
        return URL(string: repo + "/releases" + (safe.map { "/tag/v\($0)" } ?? ""))!
    }

    private func show(_ page: URL) {
        #if BRIMSY_UPDATE_TEST
        UpdateTest.log("page \(page.absoluteString)")
        #else
        NSWorkspace.shared.open(page)
        #endif
    }

    /// Nichts wird je übersprungen. `.skip` brauchen wir nur, um einen schon
    /// vorbereiteten Einbau abzubrechen (`.dismiss` baute ihn beim Beenden ein);
    /// die Marke, die Sparkle dabei merkt, wird gelöscht, sonst hieße die
    /// Version danach nicht mehr neu.
    private func forgetSkipped() {
        for key in ["SUSkippedVersion", "SUSkippedMajorVersion", "SUSkippedMajorSubreleaseVersion"] {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    private func send(_ command: [String: Any]) {
        report(command)
        NotificationCenter.default.post(name: Updater.changed, object: nil)
    }

    private func answer(_ status: String, _ version: String? = nil) {
        guard !answered else { return }
        answered = true
        var command: [String: Any] = ["cmd": "update_status", "status": status, "manual": manual]
        if let version { command["version"] = version }
        send(command)
        #if BRIMSY_UPDATE_TEST
        UpdateTest.log("status \(status) \(version ?? "")")
        UpdateTest.found(self, status)
        #endif
    }

    private func step(_ name: String, _ percent: Int = 0) {
        send(["cmd": "update_step", "step": name, "percent": percent])
        #if BRIMSY_UPDATE_TEST
        UpdateTest.log("step \(name) \(percent)")
        if name == "failed" { UpdateTest.failed(self) }
        #endif
    }

    private func fail(_ why: String) {
        NSLog("brimsy: update: %@", why)
        #if BRIMSY_UPDATE_TEST
        UpdateTest.log("error \(why)")
        #endif
        guard installing else { return answer("failed") }
        installing = false
        step("failed")
    }

    // MARK: Apple-Signatur

    /// Wo Sparkle entpackt.
    private static var stagingFolder: URL? {
        guard let id = Bundle.main.bundleIdentifier,
              let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        return caches.appendingPathComponent(id + "/org.sparkle-project.Sparkle/Installation")
    }

    /// Jede entpackte Fassung dieser App erfüllt die Anforderung, die für die
    /// laufende gilt. Findet sich keine, wird nicht ersetzt.
    static func stagedUpdateIsOurs() -> Bool {
        guard let folder = stagingFolder,
              let walk = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil) else { return false }
        var found: [URL] = []
        for case let url as URL in walk where url.pathExtension == "app" {
            walk.skipDescendants()
            if Bundle(url: url)?.bundleIdentifier == Bundle.main.bundleIdentifier { found.append(url) }
        }
        return !found.isEmpty && found.allSatisfy(hasOurSignature)
    }

    static func hasOurSignature(_ app: URL) -> Bool {
        var code: SecCode?
        var own: SecStaticCode?
        var requirement: SecRequirement?
        var candidate: SecStaticCode?
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &own) == errSecSuccess, let own,
              SecCodeCopyDesignatedRequirement(own, [], &requirement) == errSecSuccess, let requirement,
              SecStaticCodeCreateWithPath(app as CFURL, [], &candidate) == errSecSuccess, let candidate else { return false }
        return SecStaticCodeCheckValidity(candidate, flags, requirement) == errSecSuccess
    }
}

extension Updater: SPUUpdaterDelegate {
    func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        newest = item.displayVersionString
        answer("newer", item.displayVersionString)
    }

    func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: Error) {
        answer("newest")
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: Error?) {
        // Ohne Feed oder Netz kam weder gefunden noch nicht gefunden.
        if let error, updateCheck == .updateInformation { fail(error.localizedDescription) }
        answer("failed")
        forgetSkipped()
    }

    func updater(_ updater: SPUUpdater, shouldDownloadReleaseNotesForUpdate item: SUAppcastItem) -> Bool { false }
    func updaterShouldPromptForPermissionToCheck(forUpdates updater: SPUUpdater) -> Bool { false }
}

extension Updater: SPUUserDriver {
    func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        reply(SUUpdatePermissionResponse(automaticUpdateChecks: false, sendSystemProfile: false))
    }

    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {}

    func showUpdateFound(with appcastItem: SUAppcastItem, state: SPUUserUpdateState,
                         reply: @escaping (SPUUserUpdateChoice) -> Void) {
        if !installing { return reply(.dismiss) }
        if appcastItem.isInformationOnlyUpdate {
            show(Updater.page(appcastItem.displayVersionString))
            installing = false
            step("idle")
            return reply(.dismiss)
        }
        // Schon entpackt (ein abgebrochener Versuch): erst prüfen.
        if state.stage == .installing, !Updater.stagedUpdateIsOurs() {
            fail("the staged update is not signed like this app")
            return reply(.skip)
        }
        reply(.install)
    }

    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {}
    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: Error) {}

    func showUpdateNotFoundWithError(_ error: Error, acknowledgement: @escaping () -> Void) {
        fail(error.localizedDescription)
        acknowledgement()
    }

    func showUpdaterError(_ error: Error, acknowledgement: @escaping () -> Void) {
        fail(error.localizedDescription)
        acknowledgement()
    }

    func showDownloadInitiated(cancellation: @escaping () -> Void) {
        step("getting", 0)
    }

    func showDownloadDidReceiveExpectedContentLength(_ expectedContentLength: UInt64) {
        expected = expectedContentLength
    }

    func showDownloadDidReceiveData(ofLength length: UInt64) {
        received += length
        guard expected > 0 else { return }
        let now = Int(min(received * 100 / expected, 100))
        if now != percent {
            percent = now
            step("getting", now)
        }
    }

    func showDownloadDidStartExtractingUpdate() {}
    func showExtractionReceivedProgress(_ progress: Double) {}

    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        guard Updater.stagedUpdateIsOurs() else {
            fail("the update is not signed like this app")
            return reply(.skip)
        }
        step("installing")
        beforeRelaunch()
        reply(.install)
    }

    func showInstallingUpdate(withApplicationTerminated applicationTerminated: Bool,
                              retryTerminatingApplication: @escaping () -> Void) {}

    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) {
        acknowledgement()
    }

    func dismissUpdateInstallation() {
        // Abgebrochen ohne Fehler (der Nutzer hat nichts verlangt, was bleibt).
        guard installing else { return }
        installing = false
        step("idle")
    }
}
