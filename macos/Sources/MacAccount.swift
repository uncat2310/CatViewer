import SwiftUI

protocol LoginService: Sendable {
    func probe(site: Site, auth: Session) async throws
    func refreshPass(auth: Session) async throws -> Session
}

extension NetworkClient: LoginService {}

struct VerifiedLogin: Sendable {
    let session: Session
    let privateFailure: String?

    static func validatePublic(_ incoming: Session, using service: any LoginService) async throws {
        guard incoming.connected else { throw CatError("请先完成站点登录。") }
        try await service.probe(site: .public, auth: incoming)
        try Task.checkCancellation()
    }

    // Only explicit diagnostics wait for both sites. Interactive sign-in commits after validatePublic.
    static func check(_ incoming: Session, using service: any LoginService) async throws -> VerifiedLogin {
        try await validatePublic(incoming, using: service)
        do {
            let granted = try await checkPrivate(incoming, using: service)
            return VerifiedLogin(session: granted, privateFailure: nil)
        } catch {
            try Task.checkCancellation()
            var publicOnly = incoming
            publicOnly.pass = ""
            return VerifiedLogin(session: publicOnly, privateFailure: error.userMessage)
        }
    }

    static func checkPrivate(_ incoming: Session, using service: any LoginService) async throws -> Session {
        if incoming.privateReady {
            do {
                try await service.probe(site: .private, auth: incoming)
                return incoming
            } catch {
                try Task.checkCancellation()
                // Renew a stale grant once, then require a successful authenticated request.
                guard error.accessIssue == .privateDenied || error.accessIssue == .loginRequired else { throw error }
            }
        }
        let granted = try await service.refreshPass(auth: incoming)
        try Task.checkCancellation()
        guard granted.privateReady, granted.member == incoming.member, granted.hash == incoming.hash else {
            throw CatError("当前账号暂时无法访问里站。", issue: .privateDenied)
        }
        try await service.probe(site: .private, auth: granted)
        return granted
    }
}

@MainActor @Observable
final class MacAccount {
    private let service: any LoginService
    private let store: MacSessionStore
    private let defaults: UserDefaults
    @ObservationIgnored var identityChanged: ((Bool) async -> Void)?
    private(set) var session = Session()
    private(set) var loginExpired = false
    private(set) var publicVerified = false
    private(set) var privateVerified = false
    private(set) var privateFailure: String?
    private(set) var restoreFailure: String?
    private(set) var offersPreviousLogin = false
    private(set) var sessionRevision = 0
    private(set) var saving = false
    private(set) var loginWindow: UUID?
    @ObservationIgnored weak var activeLogin: SiteLogin?
    private var privateCheck: Task<Void, Error>?
    private var generation = 0
    var checkingPrivate: Bool { privateCheck != nil }

    private static let legacyLink = "catviewer.resumeChrome"
    private static let offerLegacy = "catviewer.offerPreviousLogin"

    init(service: any LoginService, store: MacSessionStore = MacSessionStore(), defaults: UserDefaults = .standard) {
        self.service = service
        self.store = store
        self.defaults = defaults
    }

    func beginLogin(_ id: UUID) -> Bool {
        guard activeLogin == nil || loginWindow == id else { return false }
        loginWindow = id
        return true
    }

    func endLogin(_ id: UUID) {
        if loginWindow == id {
            loginWindow = nil
            activeLogin = nil
        }
    }

    func restore(retry: Bool = false) async {
        guard !session.connected, !saving else { return }
        if defaults.object(forKey: Self.offerLegacy) == nil {
            let previous = defaults.data(forKey: "catviewer.preferences.v1") != nil
            defaults.set(previous && !defaults.bool(forKey: Self.legacyLink), forKey: Self.offerLegacy)
        }
        let oldBuild = defaults.string(forKey: MacSessionStore.fallbackMarker)
        offersPreviousLogin =
            defaults.bool(forKey: Self.offerLegacy) || (oldBuild != nil && oldBuild != MacSessionStore.fallbackBuild)
        let version = generation
        let result = await Task.detached { [store] in Result { try store.restore() } }.value
        guard version == generation, !saving else { return }
        do {
            session = try result.get()
            restoreFailure = nil
            if retry && session.connected { await identityChanged?(false) }
        } catch {
            restoreFailure = error.userMessage
        }
    }

    func restorePreviousLogin() async throws {
        guard offersPreviousLogin, !session.connected, !saving else { return }
        let old = try await Task.detached { [store] in try store.previousLogin() }.value
        guard !session.connected else { return }
        try await signIn(old)
    }

    // The login window only waits for proof of public access and a durable save.
    func signIn(_ incoming: Session, beforeSave: () throws -> Void = {}) async throws {
        let version = generation
        try await VerifiedLogin.validatePublic(incoming, using: service)
        guard version == generation else { throw CancellationError() }
        try beforeSave()
        var verified = incoming
        if session.member == incoming.member && session.hash == incoming.hash && !incoming.privateReady {
            verified.pass = session.pass
        }
        try await commit(verified, verifiedPublic: true)
    }

    /// Persist a syntactically valid session when the background probe hits Cloudflare or a transient network error.
    func saveWithoutProbe(_ incoming: Session, beforeSave: () throws -> Void = {}) async throws {
        guard incoming.connected else { throw CatError("请先完成站点登录。") }
        try beforeSave()
        var merged = incoming
        if session.member == incoming.member && session.hash == incoming.hash && !incoming.privateReady {
            merged.pass = session.pass
        }
        try await commit(merged, verifiedPublic: false)
    }

    func signOut() async throws { try await commit(Session(), verifiedPublic: false) }

    private func commit(_ incoming: Session, verifiedPublic: Bool) async throws {
        try Task.checkCancellation()
        guard !saving else { throw CatError("正在保存账号，请稍后重试。") }
        let previous = session
        let changed = previous.member != incoming.member
        if incoming != previous || !incoming.connected {
            saving = true
            defer { saving = false }
            try await Task.detached { [store] in try store.save(incoming) }.value
        }
        invalidateAccess()
        session = incoming
        publicVerified = incoming.connected && verifiedPublic
        loginExpired = false
        offersPreviousLogin = false
        defaults.set(false, forKey: Self.offerLegacy)
        defaults.removeObject(forKey: Self.legacyLink)
        restoreFailure = nil
        if incoming.connected && verifiedPublic { _ = checkTask(force: false) }
        if changed { await identityChanged?(previous.connected) } else if incoming.connected { sessionRevision += 1 }
    }

    func invalidateAccess() {
        generation += 1
        privateCheck?.cancel()
        privateCheck = nil
        privateVerified = false
        privateFailure = nil
        publicVerified = false
    }

    func ensurePrivateAccess(force: Bool = false) async throws {
        guard session.connected, !loginExpired else { throw CatError.loginRequired }
        if !force && privateVerified { return }
        try await checkTask(force: force).value
        try Task.checkCancellation()
    }

    // All windows join the same request. A late result must never modify a new account.
    private func checkTask(force: Bool) -> Task<Void, Error> {
        if let privateCheck { return privateCheck }
        let version = generation
        let initial = session
        let operation = Task { [self] in
            defer { if generation == version { privateCheck = nil } }
            do {
                var candidate = initial
                if force { candidate.pass = "" }
                let grant = try await VerifiedLogin.checkPrivate(candidate, using: service)
                try Task.checkCancellation()
                guard generation == version, !loginExpired else { throw CancellationError() }
                if grant != initial {
                    guard !saving else { throw CancellationError() }
                    saving = true
                    defer { saving = false }
                    try await Task.detached { [store] in try store.save(grant) }.value
                    guard version == generation else { throw CancellationError() }
                    session = grant
                }
                privateVerified = true
                privateFailure = nil
            } catch {
                guard generation == version, !Task.isCancelled, !error.isCancellationError else {
                    throw CancellationError()
                }
                privateFailure = error.userMessage
                privateVerified = false
                if (force || !publicVerified)
                    && (error.accessIssue == .privateDenied || error.accessIssue == .loginRequired)
                {
                    // A private denial alone cannot establish that the saved public login expired.
                    // Probe once inside the shared task, including after a cold launch.
                    do {
                        try await service.probe(site: .public, auth: initial)
                        guard generation == version, !Task.isCancelled else { throw CancellationError() }
                        publicVerified = true
                    } catch {
                        guard generation == version, !Task.isCancelled else { throw CancellationError() }
                        if error.accessIssue == .loginRequired {
                            expire()
                            throw CatError.loginRequired
                        }
                    }
                }
                throw error
            }
        }
        privateCheck = operation
        return operation
    }

    // Retry only a failed read, never replay a change to favorites or an account action.
    func recover(_ error: Error, site: Site, attempted: Session) async -> Bool {
        guard attempted.connected, session.member == attempted.member, session.hash == attempted.hash,
            !Task.isCancelled, !loginExpired
        else { return false }
        if site == .public {
            if error.accessIssue == .loginRequired { expire() }
            return false
        }
        guard error.accessIssue == .privateDenied || error.accessIssue == .loginRequired else { return false }
        if attempted.pass != session.pass && privateVerified { return true }
        guard privateVerified || checkingPrivate else { return false }
        let version = generation
        do {
            try await ensurePrivateAccess(force: true)
            return version == generation && privateVerified
        } catch {
            return false
        }
    }

    private func expire() {
        invalidateAccess()
        loginExpired = true
    }

    func verifyManually() async throws {
        let version = generation
        let initial = session
        do {
            let result = try await VerifiedLogin.check(initial, using: service)
            guard generation == version, initial == session, !saving else { throw CancellationError() }
            if result.privateFailure == nil && result.session != session {
                saving = true
                defer { saving = false }
                try await Task.detached { [store] in try store.save(result.session) }.value
                guard generation == version else { throw CancellationError() }
                session = result.session
            }
            publicVerified = true
            loginExpired = false
            privateFailure = result.privateFailure
            privateVerified = result.privateFailure == nil
        } catch {
            if generation == version && error.accessIssue == .loginRequired { expire() }
            throw error
        }
    }
}
