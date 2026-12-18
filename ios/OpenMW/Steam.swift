// Game data from Steam (SQ019): the setup assistant's "Download from Steam…" signs in with the user's own Steam account
// (Playport's native Steam client: ios-deps playport) and downloads the game data of the chosen language from its
// library: Steam's depots for that language, combined as the Steam client installs them (Playport's DepotSelection and
// InstallPlan: a later depot replaces an earlier one's file of the same path), of them only Data Files and
// Morrowind.ini. They are staged under Library/Application Support/Steam with a journal (Cancel, a failure or a kill
// keep what is done, the next Download resumes it), then renamed into Data and Config, merged like Copy from Files:
// files of the same name replaced, other files in Data (mods) kept.

#if STEAM_DOWNLOAD
import BackgroundTasks
import CoreImage.CIFilterBuiltins
import SteamClientKit
import UIKit

/// Morrowind on Steam and where its download lives.
enum SteamConfig {
    /// The Elder Scrolls III: Morrowind Game of the Year Edition (Tribunal and Bloodmoon included)
    static let appID: UInt32 = 22320
    /// The languages of its depots (DepotSelection's names: the raw value lower-cased)
    static let languages: [Language] = [.english, .german, .french]
    /// The Keychain items of the Steam session (its refresh token, the machine id), never the password
    static let keychainService = (Bundle.main.bundleIdentifier ?? "org.openmw.openmw") + ".steam"
    /// Not in the Files app, not in backups, on the volume of Documents (the files are renamed into Data)
    static let state = URL.applicationSupportDirectory.appending(path: "Steam", directoryHint: .isDirectory)
    static let stage = state.appending(path: "stage", directoryHint: .isDirectory)

    /// Playport's log and the assistant's Steam lines, scrubbed of tokens, codes and account names by Playport's
    /// Redactor, to Documents/Logs/steam.log beside openmw.log.
    // ponytail: grows by a few KB per download; trim it at launch if it ever matters
    static func logger(documents: URL) -> Logger {
        let file = documents.appending(path: "Logs/steam.log")
        let queue = DispatchQueue(label: "steam.log")
        return Logger { line in
            queue.async {
                let data = Data((line + "\n").utf8)
                if let handle = try? FileHandle(forWritingTo: file) {
                    defer { try? handle.close() }
                    _ = try? handle.seekToEnd()
                    try? handle.write(contentsOf: data)
                } else {
                    try? FileManager.default.createDirectory(
                        at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try? data.write(to: file)
                }
            }
        }
    }
}

/// The game data of one language ready to download: Data Files and Morrowind.ini of the language's depots, the
/// depots' keys and Steam's content servers.
struct SteamPlan: Sendable {
    var plan: InstallPlan
    var keys: [UInt32: AES256Decryptor]
    var content: ContentClient
    var servers: [ServerPool.Server]
    var name: String
}

/// Reads the library, plans and stages the download, and moves it into the documents.
struct SteamInstaller: Sendable {
    let session: SteamSession
    let log: Logger

    /// Morrowind on the public branch, if the account owns it, with the depots its packages list (nil: unknown, every
    /// depot is tried).
    func library() async throws -> (app: AppDepots, ownedDepots: Set<UInt32>?)? {
        let licenses = try await session.awaitLicenses(timeout: 20)
        let packages = licenses.map { (id: $0.packageID, token: $0.accessToken) }
        let library = await Library(session: session)
        guard try await library.ownedAppIDs(packages: packages)[SteamConfig.appID] != nil else { return nil }
        let owned = try await library.ownedDepotIDs(packages: packages)
        let app = try await library.depots(appID: SteamConfig.appID).onBranch(Branch.publicName)
        for d in app.depots {
            log.info(
                "openmw",
                "depot \(d.depotID) \(d.name ?? "-"): language \(d.language ?? "-"), os \(d.osList.joined(separator: ",")), "
                    + "\(d.publicManifestSize.map(String.init) ?? "?") bytes, owned \(owned.contains(d.depotID))")
        }
        return (app, owned.isEmpty ? nil : owned)
    }

    static func selection(_ app: AppDepots, _ language: Language, ownedDepots: Set<UInt32>?) throws -> DepotSelection {
        try DepotSelection.select(app, .init(language: language.rawValue.lowercased(), ownedDepots: ownedDepots))
    }

    /// The stage of a language: its tree, its journal and the marker of a finished download.
    static func stage(_ language: Language) -> (tree: URL, journal: URL, done: URL) {
        let name = "\(SteamConfig.appID)_\(language.rawValue.lowercased())"
        return (
            SteamConfig.stage.appending(path: name, directoryHint: .isDirectory),
            SteamConfig.stage.appending(path: name + ".journal"), SteamConfig.stage.appending(path: name + ".done")
        )
    }

    /// Reads the manifests of the language's depots and keeps Data Files and Morrowind.ini. Fails naming what the depots
    /// hold when Data Files/Morrowind.esm is not among them.
    func prepare(_ language: Language, app: AppDepots, ownedDepots: Set<UInt32>?) async throws -> SteamPlan {
        let selection = try Self.selection(app, language, ownedDepots: ownedDepots)
        for s in selection.skipped {
            log.info("openmw", "depot \(s.depotID) skipped: \(s.reason)")
        }
        let content = await ContentClient(session: session)
        let servers = try await content.servers(appID: SteamConfig.appID)
        var keys: [UInt32: AES256Decryptor] = [:]
        var manifests: [DepotManifest] = []
        for d in selection.depots {
            guard let gid = d.publicManifestGID else { continue }  // DepotSelection keeps only depots with one
            let keyApp = app.keyAppID(depot: d.depotID)
            let key = try await content.depotKey(appID: keyApp, depotID: d.depotID)
            keys[d.depotID] = try AES256Decryptor(key: key.value)
            let (manifest, _) = try await content.manifest(
                appID: keyApp, depotID: d.depotID, gid: gid, depotKey: key, servers: servers)
            let top = Set(manifest.files.map { String($0.path.split(separator: "/").first ?? "") })
            log.info(
                "openmw",
                "depot \(d.depotID) manifest \(gid): \(manifest.files.count) entries; top level: "
                    + top.sorted().joined(separator: ", "))
            manifests.append(manifest)
        }
        let all = try InstallPlan.make(appID: SteamConfig.appID, buildID: app.publicBuildID, manifests: manifests)
        let picked = all.files.map(\.path).filter {
            let path = $0.lowercased()
            return path.hasPrefix("data files/") || path == "morrowind.ini"
        }
        guard picked.contains(where: { $0.lowercased() == "data files/morrowind.esm" }) else {
            let top = Set(all.files.map { String($0.path.split(separator: "/").first ?? "") })
            throw SteamError.unsupported(
                "Steam's Morrowind has no Data Files/Morrowind.esm; it has: " + top.sorted().prefix(12).joined(separator: ", "))
        }
        let plan = all.restricted(to: Set(picked))
        let byDepot = Dictionary(grouping: plan.files, by: \.depotID).map { "\($0.key): \($0.value.count)" }.sorted()
        log.info(
            "openmw",
            "\(language.rawValue) build \(app.publicBuildID.map(String.init) ?? "?"): \(plan.files.count) of "
                + "\(all.files.count) files, \(plan.totalBytes) bytes; files by depot: " + byDepot.joined(separator: ", "))
        return SteamPlan(
            plan: plan, keys: keys, content: content, servers: servers, name: language.rawValue.lowercased())
    }

    /// Stages the plan (resuming its language's stage; other stages removed), then marks it done.
    func download(
        _ p: SteamPlan, _ language: Language, progress: @escaping @Sendable (InstallEngine.Progress) -> Void
    ) async throws {
        let fileManager = FileManager.default
        let stage = Self.stage(language)
        try InstallFS.makeDirectory(SteamConfig.stage)
        var state = SteamConfig.state
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? state.setResourceValues(values)
        for name in (try? fileManager.contentsOfDirectory(atPath: SteamConfig.stage.path)) ?? []
        where !name.hasPrefix(stage.tree.lastPathComponent) {
            try? fileManager.removeItem(at: SteamConfig.stage.appending(path: name))
        }
        let pool = ServerPool(p.servers, use: 8, log: log)
        let engine = InstallEngine(
            tree: stage.tree, journal: stage.journal,
            source: CDNChunkSource(content: p.content, keys: p.keys, pool: pool, log: log), log: log)
        let r = try await engine.run(p.plan, progress: progress)
        log.info(
            "openmw",
            "staged \(r.files) files, \(r.bytes) bytes: \(r.chunksDownloaded) chunks fetched (\(r.downloadedBytes) bytes), "
                + "\(r.chunksResumed) resumed, " + String(format: "%.0f s", r.seconds))
        try Data().write(to: stage.done)
    }

    /// Moves a finished stage into the documents: Data Files/<path> -> Data/<path>, Morrowind.ini -> Config. Renames
    /// on one volume, no second copy; after a kill in between the rest stays staged (with its done marker: the next
    /// Download moves it without downloading). Then the stage goes. Returns the number of files moved.
    static func merge(_ language: Language, into documents: URL) throws -> Int {
        let fileManager = FileManager.default
        let stage = Self.stage(language)
        // Data's names by lowercased path: a depot's other spelling (German hit_du014.mp3, English Hit_DU014.mp3)
        // replaces the file instead of landing beside it on iOS's case-sensitive volume (the simulator refuses that
        // rename: EEXIST)
        var names = Dictionary(
            (fileManager.subpaths(atPath: documents.appending(path: "Data").path) ?? []).map { ($0.lowercased(), $0) },
            uniquingKeysWith: { first, _ in first })
        func spelling(_ path: Substring) -> String {
            if let name = names[path.lowercased()] { return name }
            let name = path.lastIndex(of: "/").map { spelling(path[..<$0]) + path[$0...] } ?? String(path)
            names[path.lowercased()] = name
            return name
        }
        var moved = 0
        for path in fileManager.subpaths(atPath: stage.tree.path) ?? [] {
            var folder: ObjCBool = false
            let source = stage.tree.appending(path: path)
            guard fileManager.fileExists(atPath: source.path, isDirectory: &folder), !folder.boolValue else { continue }
            let lower = path.lowercased()
            guard lower == "morrowind.ini" || lower.hasPrefix("data files/") else { continue }
            let destination =
                lower == "morrowind.ini"
                ? documents.appending(path: "Config/Morrowind.ini")
                : documents.appending(path: "Data/" + spelling(path.dropFirst("data files/".count)))
            try fileManager.createDirectory(
                at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            // replaces a file of the same name
            guard rename(source.path, destination.path) == 0 else {
                let why = String(cString: strerror(errno))
                throw SetupError(errorDescription: "Can't move \(path) into Data (\(why)).")
            }
            moved += 1
        }
        for url in [stage.tree, stage.journal, stage.done] {
            try? fileManager.removeItem(at: url)
        }
        return moved
    }
}

/// The Steam page's state: the session, the sign-in, the library check and the download.
@MainActor @Observable
final class SteamDownload {
    enum Stage: Equatable {
        case connecting, signIn, checking, notOwned, ready, downloading
        case failed(String)
    }

    private(set) var stage = Stage.connecting
    private(set) var persona: String?
    private(set) var signingIn = false
    private(set) var guardPrompt: String?
    private(set) var signInError: String?
    private(set) var qr: UIImage?
    private(set) var qrScanned = false
    var language: Language
    private(set) var progress: InstallEngine.Progress?
    /// what the download does or waits for, under its progress
    private(set) var detail: String?
    /// why the last download stopped
    private(set) var message: String?
    /// set once the game data is in Data and Config
    private(set) var finished = false
    private var app: AppDepots?
    private var ownedDepots: Set<UInt32>?

    @ObservationIgnored let documents: URL
    @ObservationIgnored let log: Logger
    @ObservationIgnored let session: SteamSession
    @ObservationIgnored private let service: SteamService
    private var installer: SteamInstaller { SteamInstaller(session: session, log: log) }
    @ObservationIgnored private var codes: GuardCodeInbox?
    @ObservationIgnored private var signInTask: Task<Void, Never>?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var backgroundTask = UIBackgroundTaskIdentifier.invalid
    @ObservationIgnored private var continued: AnyObject?  // BGContinuedProcessingTask
    @ObservationIgnored private var submitted = false
    @ObservationIgnored private var loggedMB: UInt64 = 0

    init(documents: URL, language: Language) {
        self.documents = documents
        self.language = SteamConfig.languages.contains(language) ? language : .english
        log = SteamConfig.logger(documents: documents)
        session = SteamSession(store: KeychainSecretStore(service: SteamConfig.keychainService), log: log)
        service = SteamService(backend: session, log: log, stateDirectory: SteamConfig.state)
    }

    // MARK: session and library

    /// Connects when the page shows first, and again after a download (it disconnects).
    func start() {
        if stage == .connecting && work == nil {
            connect()
        }
    }

    /// The stored session, then the library check; without one the sign-in.
    func connect() {
        work?.cancel()
        work = Task {
            stage = .connecting
            switch await service.restoreIfPossible() {
            case .signedIn: await signedIn()
            case .offline(_, let reason): stage = .failed("Can't reach Steam (\(reason)). Check the connection and try again.")
            default: stage = .signIn
            }
        }
    }

    private func signedIn() async {
        stage = .checking
        do {
            do {
                let name = try await session.personaName(timeout: 10)
                persona = name == "[unassigned]" ? nil : name
            } catch {
                log.info("openmw", "persona name: \(error)")
            }
            guard let library = try await installer.library() else {
                log.info("openmw", "app \(SteamConfig.appID) is not in this account's library")
                stage = .notOwned
                return
            }
            (app, ownedDepots) = library
            stage = .ready
        } catch {
            stage = .failed(Self.describe(error))
        }
    }

    /// Steam's size of the language's depots (the whole game folder; Data Files are most of it)
    func size(of language: Language) -> UInt64? {
        guard let app, let selection = try? SteamInstaller.selection(app, language, ownedDepots: ownedDepots) else {
            return nil
        }
        return selection.depots.reduce(0) { $0 + ($1.publicManifestSize ?? 0) }
    }

    var freeSpace: Int64? {
        try? documents.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage
    }

    /// A download of the language was stopped: Download resumes it.
    var canResume: Bool {
        let stage = SteamInstaller.stage(language)
        return [stage.journal, stage.done].contains { FileManager.default.fileExists(atPath: $0.path) }
    }

    // MARK: sign-in

    func signIn(account: String, password: String) {
        let inbox = GuardCodeInbox()
        codes = inbox
        run(.credentials(CredentialLogin(accountName: account, password: Secret(password), codes: inbox)))
    }

    func signInWithQR() { run(.qr()) }

    func submit(code: String) {
        codes?.submit(code)
        signInError = nil
    }

    func cancelSignIn() {
        signInTask?.cancel()
        signInTask = nil
        resetSignIn()
    }

    private func resetSignIn() {
        signingIn = false
        guardPrompt = nil
        qr = nil
        qrScanned = false
        codes = nil
    }

    private func run(_ method: SignInMethod) {
        signInTask?.cancel()
        resetSignIn()
        signingIn = true
        signInError = nil
        let stream = service.signIn(method: method)
        signInTask = Task {
            do {
                for try await event in stream {
                    switch event {
                    case .code(let code): qr = Self.qrImage(code.payload.value)
                    case .scanned: qrScanned = true
                    case .confirm(let kinds): guardPrompt = Self.prompt(kinds)
                    case .codeRejected: signInError = "Steam didn't accept that code. Try again."
                    case .codeAccepted, .approved: break
                    case .signedIn:
                        resetSignIn()
                        await signedIn()
                    @unknown default: break
                    }
                }
            } catch {
                let cancelled = (error as? SignInFailure) == .cancelled || error is CancellationError
                resetSignIn()
                if !cancelled {
                    signInError = Self.describe(error)
                }
            }
        }
    }

    func signOut() {
        work?.cancel()
        work = Task {
            stage = .connecting
            _ = try? await service.signOut()
            persona = nil
            app = nil
            message = nil
            stage = .signIn
        }
    }

    // MARK: download

    func download() {
        guard stage == .ready, let app else { return }
        work = Task { await download(app) }
    }

    func cancel() { work?.cancel() }

    /// Plans and stages the language's game data (resuming its stage), retries what the network breaks, then moves it
    /// into Data and Config. Three failures in a row without progress stop it.
    private func download(_ app: AppDepots) async {
        let language = language
        stage = .downloading
        progress = nil
        detail = "Reading the game's files on Steam…"
        message = nil
        finished = false
        submitted = false
        loggedMB = 0
        Self.active = self
        let application = UIApplication.shared
        let idleTimerDisabled = application.isIdleTimerDisabled
        // D6: the screen stays on; in the background iOS 26 continues it (BGContinuedProcessingTask), older ones give
        // it about 30 s; stopped, the journal keeps what is done
        application.isIdleTimerDisabled = true
        backgroundTask = application.beginBackgroundTask(withName: "Download game data") { self.endBackgroundTask() }
        defer {
            application.isIdleTimerDisabled = idleTimerDisabled
            endBackgroundTask()
            // finished: the session is disconnected, the page connects again when it shows next
            stage = finished ? .connecting : .ready
            work = finished ? nil : work
            progress = nil
            detail = nil
        }
        log.info("openmw", "download \(language.rawValue)" + (canResume ? " (resuming)" : ""))
        var plan: SteamPlan?
        var failures = 0
        while true {
            let before = progress?.bytesDone ?? 0
            do {
                if !FileManager.default.fileExists(atPath: SteamInstaller.stage(language).done.path) {
                    if plan == nil {
                        plan = try await installer.prepare(language, app: app, ownedDepots: ownedDepots)
                    }
                    guard let plan else { return }
                    detail = nil
                    try await installer.download(plan, language) { value in
                        Task { @MainActor in self.progressed(value) }
                    }
                }
                let moved: Int
                do {
                    moved = try SteamInstaller.merge(language, into: documents)
                } catch {
                    // a file system error, no network one: trying again doesn't help
                    log.info("openmw", "merge: \(error.localizedDescription)")
                    endContinued(success: false)
                    message = error.localizedDescription
                    return
                }
                log.info("openmw", "game data in place: \(moved) files moved into Data and Config")
                endContinued(success: true)
                let session = session
                Task { await session.disconnect() }
                finished = true
                return
            } catch SteamError.insufficientSpace(let needed, let available) {
                endContinued(success: false)
                message =
                    "Not enough free space: \(Int64(needed).formatted(.byteCount(style: .file))) needed (the rest of the "
                    + "download and a 5% reserve), \(Int64(available).formatted(.byteCount(style: .file))) free."
                return
            } catch SteamError.unsupported(let why) {
                endContinued(success: false)
                message = why
                return
            } catch {
                if Task.isCancelled || error is CancellationError || Self.isCancel(error) {
                    log.info("openmw", "download cancelled at \(Self.progressText(progress))")
                    endContinued(success: false)
                    message = "Cancelled. Resume Download continues where it stopped."
                    return
                }
                failures = (progress?.bytesDone ?? 0) > before ? 1 : failures + 1
                guard failures <= 3 else {
                    endContinued(success: false)
                    message = Self.describe(error)
                    return
                }
                log.info("openmw", "download: \(error); again in 10 s")
                detail = "Steam didn't answer. Trying again in 10 s…"
                try? await Task.sleep(for: .seconds(10))
                if Task.isCancelled {
                    endContinued(success: false)
                    message = "Cancelled. Resume Download continues where it stopped."
                    return
                }
                detail = nil
            }
        }
    }

    private func progressed(_ value: InstallEngine.Progress) {
        guard stage == .downloading else { return }
        progress = value
        if value.bytesDone / 250_000_000 > loggedMB {
            loggedMB = value.bytesDone / 250_000_000
            log.info("openmw", "download: \(Self.progressText(value))")
        }
        guard #available(iOS 26.0, *), value.bytesTotal > 0 else { return }
        guard let task = continued as? BGContinuedProcessingTask else {
            beginContinued()
            return
        }
        let units = Int64(Double(value.bytesDone) / Double(value.bytesTotal) * Double(task.progress.totalUnitCount))
        if units != task.progress.completedUnitCount {
            task.progress.completedUnitCount = units
        }
        let subtitle = Self.progressText(value)
        if subtitle != task.subtitle {
            task.updateTitle(task.title, subtitle: subtitle)
        }
    }

    private func endBackgroundTask() {
        if backgroundTask != .invalid {
            UIApplication.shared.endBackgroundTask(backgroundTask)
            backgroundTask = .invalid
        }
    }

    // MARK: background (iOS 26+)

    /// the model of the download a continued processing task belongs to
    private static weak var active: SteamDownload?
    private static var registered = false

    /// The permitted "<bundle id>.steam.*" identifier of Info.plist, made concrete.
    private var taskIdentifier: String? {
        let permitted = Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String] ?? []
        guard let wildcard = permitted.first(where: { $0.hasSuffix(".steam.*") }) else { return nil }
        return String(wildcard.dropLast()) + "download"
    }

    /// The download goes on when the app leaves the screen, with its progress in the system's Live Activity, until it
    /// ends or iOS (or the user there) stops it. Asked for at the first progress, not at the start: iOS treats a task
    /// without progress for 30 s as stalled and suspends it in the background (Zomboid FIXES #32). Once per download.
    private func beginContinued() {
        guard #available(iOS 26.0, *), continued == nil, !submitted, stage == .downloading,
            UIApplication.shared.applicationState == .active, let identifier = taskIdentifier
        else { return }
        submitted = true
        if !Self.registered {
            Self.registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { task in
                MainActor.assumeIsolated {
                    guard let task = task as? BGContinuedProcessingTask, let model = SteamDownload.active else {
                        task.setTaskCompleted(success: false)
                        return
                    }
                    model.attach(task)
                }
            }
            guard Self.registered else {
                log.info("openmw", "background: task registration refused")
                return
            }
        }
        let request = BGContinuedProcessingTaskRequest(
            identifier: identifier, title: "Downloading Morrowind", subtitle: "Game data from Steam")
        request.strategy = .fail
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            log.info("openmw", "background: continued processing refused: \(error)")
        }
    }

    @available(iOS 26.0, *)
    private func attach(_ task: BGContinuedProcessingTask) {
        guard stage == .downloading else {
            task.setTaskCompleted(success: false)
            return
        }
        continued = task
        task.progress.totalUnitCount = 10_000
        task.expirationHandler = {
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    SteamDownload.active?.log.info("openmw", "background: continued processing ended by iOS")
                    SteamDownload.active?.endContinued(success: false)
                }
            }
        }
        log.info("openmw", "background: continued processing running")
        if let progress {
            progressed(progress)
        }
    }

    private func endContinued(success: Bool) {
        if #available(iOS 26.0, *), let task = continued as? BGContinuedProcessingTask {
            if success {
                task.progress.completedUnitCount = task.progress.totalUnitCount
            }
            task.setTaskCompleted(success: success)
        }
        continued = nil
    }

    // MARK: texts

    nonisolated static func progressText(_ p: InstallEngine.Progress?) -> String {
        guard let p else { return "the start" }
        return "\(Int64(p.bytesDone).formatted(.byteCount(style: .file))) of "
            + Int64(p.bytesTotal).formatted(.byteCount(style: .file))
    }

    nonisolated static func isCancel(_ error: any Error) -> Bool {
        if case SteamError.cancelled = error {
            return true
        }
        return false
    }

    nonisolated static func describe(_ error: any Error) -> String {
        if let failure = error as? SignInFailure {
            switch failure {
            case .wrongPassword: return "Wrong account name or password."
            case .throttled: return "Too many attempts. Wait a while, then try again."
            case .expired: return "The sign-in timed out. Try again."
            case .denied: return "The sign-in was denied in the Steam app."
            case .busy: return "Another sign-in is running."
            case .network(let why): return "Can't reach Steam: \(why)"
            case .cancelled: return "Cancelled."
            case .failed(let why): return why
            @unknown default: return "\(failure)"
            }
        }
        if case SteamError.unsupported(let message) = error {
            return message
        }
        return (error as? LocalizedError)?.errorDescription ?? "\(error)"
    }

    /// What Steam asks for after the password.
    nonisolated static func prompt(_ kinds: [AuthConfirmation]) -> String {
        let types = Set(kinds.map(\.type))
        if types.contains(.deviceConfirmation) && types.contains(.deviceCode) {
            return "Approve the sign-in in the Steam app, or enter the Steam Guard code from it."
        }
        if types.contains(.deviceCode) {
            return "Enter the Steam Guard code from the Steam app."
        }
        if types.contains(.emailCode) {
            let domain = kinds.first { $0.type == .emailCode }?.message.map { " (\($0))" } ?? ""
            return "Enter the code Steam sent by email\(domain)."
        }
        return "Approve the sign-in in the Steam app."
    }

    /// The QR code of Steam's challenge, sharp at any size.
    nonisolated static func qrImage(_ payload: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(payload.utf8)
        filter.correctionLevel = "M"
        guard let image = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 10, y: 10)),
            let cg = CIContext().createCGImage(image, from: image.extent)
        else { return nil }
        return UIImage(cgImage: cg)
    }
}
#endif
