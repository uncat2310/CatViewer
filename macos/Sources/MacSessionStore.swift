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
    private typealias DeviceKey = SecureEnclave.P256.KeyAgreement.PrivateKey
    private struct Envelope: Codable {
        let deviceKey: Data
        let ephemeralPublicKey: Data
        let ciphertext: Data
    }

    private let file: URL
    private let lock = NSLock()
    private let context = Data("org.ehviewer.macos.session.v1".utf8)

    init(
        directory: URL = URL.applicationSupportDirectory.appending(
            path: "CatViewer/Account", directoryHint: .isDirectory)
    ) {
        file = directory.appendingPathComponent("session-v1.sealed")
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
            return try open(Data(contentsOf: file))
        } catch CocoaError.fileReadNoSuchFile {
            return Session()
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
        let fm = FileManager.default
        if !session.connected {
            do { try fm.removeItem(at: file) } catch CocoaError.fileNoSuchFile { return } catch {
                throw CatError("无法删除本机会话，请检查文件访问权限。")
            }
            return
        }
        do {
            let encoded = try seal(session)
            // Verify key reconstruction before replacing a known good account.
            guard try open(encoded) == session else { throw CryptoKitError.authenticationFailure }
            var directory = file.deletingLastPathComponent()
            try fm.createDirectory(
                at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try directory.setResourceValues(values)
            try encoded.write(to: file, options: .atomic)
        } catch {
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

    private func messageKey(_ secret: SharedSecret, salt: Data) -> SymmetricKey {
        secret.hkdfDerivedSymmetricKey(using: SHA256.self, salt: salt, sharedInfo: context, outputByteCount: 32)
    }

    private func seal(_ session: Session) throws -> Data {
        let device = try DeviceKey()
        let ephemeral = P256.KeyAgreement.PrivateKey()
        let external = ephemeral.publicKey.x963Representation
        let secret = try ephemeral.sharedSecretFromKeyAgreement(with: device.publicKey)
        let key = messageKey(secret, salt: external)
        let plain = try JSONEncoder().encode(session)
        let box = try AES.GCM.seal(plain, using: key, authenticating: context)
        guard let ciphertext = box.combined else { throw CryptoKitError.authenticationFailure }
        let envelope = Envelope(
            deviceKey: device.dataRepresentation, ephemeralPublicKey: external, ciphertext: ciphertext)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        return try encoder.encode(envelope)
    }

    private func open(_ bytes: Data) throws -> Session {
        let envelope = try PropertyListDecoder().decode(Envelope.self, from: bytes)
        let device = try DeviceKey(dataRepresentation: envelope.deviceKey)
        let sender = try P256.KeyAgreement.PublicKey(x963Representation: envelope.ephemeralPublicKey)
        let secret = try device.sharedSecretFromKeyAgreement(with: sender)
        let key = messageKey(secret, salt: envelope.ephemeralPublicKey)
        let box = try AES.GCM.SealedBox(combined: envelope.ciphertext)
        let plain = try AES.GCM.open(box, using: key, authenticating: context)
        return try JSONDecoder().decode(Session.self, from: plain)
    }
}
