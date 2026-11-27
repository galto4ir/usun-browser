import CommonCrypto
import Foundation

/// How Chromium browsers on macOS encrypt cookie values: AES-128-CBC with a key derived
/// from the browser's "Safe Storage" password in the Keychain. The key and the decrypted
/// values stay in memory: never log them or write them to disk.
public enum ChromiumCookieCrypto {
    /// What every encrypted value starts with.
    private static let prefix = Data("v10".utf8)

    /// PBKDF2-HMAC-SHA1(password, "saltysalt", 1003 iterations) → 16 bytes. Empty if the
    /// key can't be derived (no cookie is decrypted with it then).
    public static func key(fromSafeStoragePassword password: String) -> Data {
        let passwordBytes = Array(password.utf8).map { Int8(bitPattern: $0) }
        let salt = Array("saltysalt".utf8)
        var key = [UInt8](repeating: 0, count: kCCKeySizeAES128)
        let status = CCKeyDerivationPBKDF(
            CCPBKDFAlgorithm(kCCPBKDF2), passwordBytes, passwordBytes.count, salt, salt.count,
            CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA1), 1003, &key, key.count
        )
        return status == kCCSuccess ? Data(key) : Data()
    }

    /// The cookie's value from `encrypted_value` ("v10" + AES-128-CBC, IV of 16 spaces).
    /// With `databaseVersion >= 24` the plaintext starts with SHA-256(hostKey), which is
    /// checked and removed. Nil if it can't be decrypted or isn't UTF-8.
    public static func decrypt(_ encrypted: Data, key: Data, hostKey: String, databaseVersion: Int) -> String? {
        guard encrypted.starts(with: prefix) else { return nil }
        let ciphertext = Data(encrypted.dropFirst(prefix.count))
        guard !ciphertext.isEmpty, ciphertext.count % kCCBlockSizeAES128 == 0,
              var plaintext = crypt(kCCDecrypt, ciphertext, key: key)
        else { return nil }
        if databaseVersion >= 24 {
            let hash = sha256(Data(hostKey.utf8))
            guard plaintext.starts(with: hash) else { return nil }
            plaintext = Data(plaintext.dropFirst(hash.count))
        }
        return String(data: plaintext, encoding: .utf8)
    }

    /// The reverse, for tests and the smoke fixture only.
    static func encrypt(_ value: String, key: Data, hostKey: String, databaseVersion: Int) -> Data {
        encrypt(bytes: Data(value.utf8), key: key, hostKey: hostKey, databaseVersion: databaseVersion)
    }

    /// `encrypt` for a value given as bytes (tests: a value that isn't UTF-8).
    static func encrypt(bytes: Data, key: Data, hostKey: String, databaseVersion: Int) -> Data {
        let plaintext = (databaseVersion >= 24 ? sha256(Data(hostKey.utf8)) : Data()) + bytes
        guard let ciphertext = crypt(kCCEncrypt, plaintext, key: key) else {
            preconditionFailure("the key must be 16 bytes")
        }
        return prefix + ciphertext
    }

    /// AES-128-CBC with PKCS7 padding and an IV of 16 spaces. Nil if the key isn't 16
    /// bytes or the data can't be decrypted.
    private static func crypt(_ operation: Int, _ input: Data, key: Data) -> Data? {
        guard key.count == kCCKeySizeAES128 else { return nil }
        let iv = [UInt8](repeating: 0x20, count: kCCBlockSizeAES128)
        let inputBytes = [UInt8](input)
        let keyBytes = [UInt8](key)
        var output = [UInt8](repeating: 0, count: inputBytes.count + kCCBlockSizeAES128)
        var length = 0
        let status = CCCrypt(
            CCOperation(operation), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding),
            keyBytes, keyBytes.count, iv, inputBytes, inputBytes.count, &output, output.count, &length
        )
        guard status == kCCSuccess else { return nil }
        return Data(output.prefix(length))
    }

    private static func sha256(_ data: Data) -> Data {
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        let bytes = [UInt8](data)
        CC_SHA256(bytes, CC_LONG(bytes.count), &digest)
        return Data(digest)
    }
}
