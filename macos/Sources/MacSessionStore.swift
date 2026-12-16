import CryptoKit
import Foundation

/// The sandbox contains an authenticated ciphertext and the hardware-wrapped
/// representation of the device key. No site password or raw private key is saved.
final class MacSessionStore: Sendable {
    static let hasDeviceKey = SecureEnclave.isAvailable
    // On older Intel Macs, only auto-open an item created by this build.
    // An update requires an explicit restore so it cannot start a prompt loop.
    static var fallbackBuild: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "" }
    static let fallbackMarker = "catviewer.keychainBuild"
    private let fallback = KeychainSessionStore(service: "org.ehviewer.macos.session.intel")
    private let lock = NSLock()
    private let vault: DeviceVault

    init(
        directory: URL = URL.applicationSupportDirectory.appending(
            path: "CatViewer/Account", directoryHint: .isDirectory)
    ) {
        vault = DeviceVault(
            file: directory.appendingPathComponent("session-v1.sealed"),
            context: Data("org.ehviewer.macos.session.v1".utf8))
    }

    func restore() throws -> Session {
        lock.lock()
        defer { lock.unlock() }
        if !Self.hasDeviceKey {
            guard UserDefaults.standard.string(forKey: Self.fallbackMarker) == Self.fallbackBuild else {
                return Session()
            }
            return try fallback.restore()
        }
        do {
            guard let data = try vault.read() else { return Session() }
            return try JSONDecoder().decode(Session.self, from: data)
        } catch {
            throw CatError("无法解密本机会话。请在原来的 Mac 上解锁后重试，或重新登录。")
        }
    }

    func save(_ session: Session) throws {
        lock.lock()
        defer { lock.unlock() }
        if !Self.hasDeviceKey {
            guard fallback.save(session) else { throw CatError("无法更新本机钥匙串，请检查访问权限。") }
            UserDefaults.standard.set(session.connected ? Self.fallbackBuild : nil, forKey: Self.fallbackMarker)
            return
        }
        do {
            try vault.write(session.connected ? JSONEncoder().encode(session) : nil)
        } catch {
            if !session.connected { throw CatError("无法删除本机会话，请检查文件访问权限。") }
            throw CatError("无法在这台 Mac 上加密保存会话，请解锁并检查可用存储空间。")
        }
    }

    // Never called by startup, refresh, or normal sign-in on a Mac with Secure Enclave.
    func previousLogin() throws -> Session {
        let store = UserDefaults.standard.string(forKey: Self.fallbackMarker) == nil ? KeychainSessionStore() : fallback
        let value = try store.restore()
        guard value.connected else { throw CatError("未找到旧版会话，请直接登录。") }
        return value
    }
}

/// Uses the same envelope as the existing session file, with independent
/// key material and authenticated context for each credential type.
private struct DeviceVault {
    let file: URL
    let context: Data
    private typealias DeviceKey = SecureEnclave.P256.KeyAgreement.PrivateKey
    private struct Envelope: Codable {
        let deviceKey: Data
        let ephemeralPublicKey: Data
        let ciphertext: Data
    }

    func read() throws -> Data? {
        do { return try open(Data(contentsOf: file)) } catch CocoaError.fileReadNoSuchFile { return nil }
    }

    func write(_ data: Data?) throws {
        let fm = FileManager.default
        guard let data else {
            do { try fm.removeItem(at: file) } catch CocoaError.fileNoSuchFile {}
            return
        }
        let encoded = try seal(data)
        guard try open(encoded) == data else { throw CryptoKitError.authenticationFailure }
        var directory = file.deletingLastPathComponent()
        try fm.createDirectory(
            at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        try encoded.write(to: file, options: .atomic)
    }

    private func messageKey(_ secret: SharedSecret, salt: Data) -> SymmetricKey {
        secret.hkdfDerivedSymmetricKey(using: SHA256.self, salt: salt, sharedInfo: context, outputByteCount: 32)
    }

    private func seal(_ plain: Data) throws -> Data {
        let device = try DeviceKey()
        let ephemeral = P256.KeyAgreement.PrivateKey()
        let external = ephemeral.publicKey.x963Representation
        let secret = try ephemeral.sharedSecretFromKeyAgreement(with: device.publicKey)
        let key = messageKey(secret, salt: external)
        let box = try AES.GCM.seal(plain, using: key, authenticating: context)
        guard let ciphertext = box.combined else { throw CryptoKitError.authenticationFailure }
        let envelope = Envelope(
            deviceKey: device.dataRepresentation, ephemeralPublicKey: external, ciphertext: ciphertext)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        return try encoder.encode(envelope)
    }

    private func open(_ bytes: Data) throws -> Data {
        let envelope = try PropertyListDecoder().decode(Envelope.self, from: bytes)
        let device = try DeviceKey(dataRepresentation: envelope.deviceKey)
        let sender = try P256.KeyAgreement.PublicKey(x963Representation: envelope.ephemeralPublicKey)
        let secret = try device.sharedSecretFromKeyAgreement(with: sender)
        let key = messageKey(secret, salt: envelope.ephemeralPublicKey)
        let box = try AES.GCM.SealedBox(combined: envelope.ciphertext)
        return try AES.GCM.open(box, using: key, authenticating: context)
    }
}

/// Serializes the settings form and background migration. Never fall back
/// to an obsolete password after a disconnect or a failed decryption.
final class MacWebDAVStore: @unchecked Sendable {
    private let vault: DeviceVault?
    private let defaults: UserDefaults
    private let lock = NSLock()
    private let legacyRead: @Sendable () throws -> HistoryProfile?
    private let legacySave: @Sendable (HistoryProfile?) throws -> Void
    private let migrated = "history-sync.sealed-v1"
    private let paused = "history-sync.keychain-paused"
    private var fallbackCache: HistoryProfile?
    var automaticReadPaused: Bool { defaults.bool(forKey: paused) }

    init(
        directory: URL = URL.applicationSupportDirectory.appending(path: "CatViewer/Sync", directoryHint: .isDirectory),
        defaults: UserDefaults = .standard, hardware: Bool = SecureEnclave.isAvailable,
        legacyRead: @escaping @Sendable () throws -> HistoryProfile? = { try HistoryProfile.read() },
        legacySave: @escaping @Sendable (HistoryProfile?) throws -> Void = { try HistoryProfile.save($0) }
    ) {
        self.defaults = defaults
        self.legacyRead = legacyRead
        self.legacySave = legacySave
        vault =
            hardware
            ? DeviceVault(
                file: directory.appendingPathComponent("webdav-v1.sealed"),
                context: Data("org.ehviewer.macos.webdav.v1".utf8))
            : nil
    }

    func load(automatic: Bool) throws -> HistoryProfile? {
        try lock.withLock {
            if let vault {
                do {
                    if let data = try vault.read() { return try HistoryProfile.restore(data) }
                } catch {
                    throw CatError("无法读取本机同步配置。请解锁 Mac 后重试，或重新填写 WebDAV 信息。")
                }
                if defaults.bool(forKey: migrated) { return nil }
            } else if let fallbackCache {
                return fallbackCache
            }
            // New installations have no previously connected directory.
            guard defaults.string(forKey: "history-sync.device") != nil else { return nil }
            if automatic && automaticReadPaused {
                throw CatError("请打开同步设置恢复 WebDAV 连接")
            }
            // Persist before the OS prompt. Cancelling or quitting must not
            // trigger more prompts as soon as the app becomes active again.
            defaults.set(true, forKey: paused)
            guard let old = try legacyRead(), !old.address.isEmpty else { return nil }
            if let vault {
                try vault.write(JSONEncoder().encode(old))
                defaults.set(true, forKey: migrated)
            } else {
                fallbackCache = old
            }
            defaults.removeObject(forKey: paused)
            return old
        }
    }

    func save(_ profile: HistoryProfile?) throws {
        try lock.withLock {
            if let vault {
                let data = try profile.map { try JSONEncoder().encode($0) }
                do {
                    try vault.write(data)
                } catch {
                    throw CatError("无法更新本机同步配置，请解锁 Mac 并检查可用空间。")
                }
                defaults.set(true, forKey: migrated)
            } else {
                try legacySave(profile)
                fallbackCache = profile
            }
            defaults.removeObject(forKey: paused)
        }
    }
}
