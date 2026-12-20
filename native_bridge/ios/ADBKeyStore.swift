import Foundation
import Security

struct ADBKeyPair {
    let privateKey: SecKey
    let publicKey: SecKey
}

/// Keeps one RSA identity in the iOS Keychain so Android does not see a new host key on every launch.
final class ADBKeyStore {
    private let tag = "com.dts.androidbox.adb-private-key".data(using: .utf8)!

    func loadOrCreate() throws -> ADBKeyPair {
        if let privateKey = loadPrivateKey(), let publicKey = SecKeyCopyPublicKey(privateKey) {
            return ADBKeyPair(privateKey: privateKey, publicKey: publicKey)
        }

        let attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeySizeInBits as String: 2048,
            kSecPrivateKeyAttrs as String: [
                kSecAttrIsPermanent as String: true,
                kSecAttrApplicationTag as String: tag,
                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            ]
        ]
        var error: Unmanaged<CFError>?
        guard let privateKey = SecKeyCreateRandomKey(attributes as CFDictionary, &error) else {
            throw error?.takeRetainedValue() ?? NSError(
                domain: "ADBKeyStore",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "Không tạo được khóa RSA ADB trong Keychain."]
            )
        }
        guard let publicKey = SecKeyCopyPublicKey(privateKey) else {
            throw NSError(
                domain: "ADBKeyStore",
                code: -2,
                userInfo: [NSLocalizedDescriptionKey: "Không tạo được public key ADB."]
            )
        }
        return ADBKeyPair(privateKey: privateKey, publicKey: publicKey)
    }

    private func loadPrivateKey() -> SecKey? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassKey,
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrApplicationTag as String: tag,
            kSecReturnRef as String: true
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let item = result else { return nil }
        guard CFGetTypeID(item) == SecKeyGetTypeID() else { return nil }
        return unsafeDowncast(item, to: SecKey.self)
    }
}
