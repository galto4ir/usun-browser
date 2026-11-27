import XCTest
@testable import UsunCore

final class ChromiumCookieCryptoTests: XCTestCase {
    private let key = ChromiumCookieCrypto.key(fromSafeStoragePassword: "peanuts")

    func testKeyDerivationMatchesAKnownVector() {
        // python3 -c "import hashlib;print(hashlib.pbkdf2_hmac('sha1',b'peanuts',b'saltysalt',1003,16).hex())"
        XCTAssertEqual(key.map { String(format: "%02x", $0) }.joined(), "d9a09d499b4e1b7461f28e67972c6dbd")
    }

    func testRoundTripWithoutTheHostHash() {
        let encrypted = ChromiumCookieCrypto.encrypt("abc123", key: key, hostKey: ".example.com", databaseVersion: 23)
        XCTAssertEqual(encrypted.prefix(3), Data("v10".utf8))
        XCTAssertEqual(encrypted.count, 3 + 16, "one AES block after the prefix")
        XCTAssertEqual(
            ChromiumCookieCrypto.decrypt(encrypted, key: key, hostKey: ".example.com", databaseVersion: 23), "abc123"
        )
        // Before version 24 the host isn't part of the value.
        XCTAssertEqual(
            ChromiumCookieCrypto.decrypt(encrypted, key: key, hostKey: "other.example", databaseVersion: 23), "abc123"
        )
    }

    func testRoundTripWithTheHostHash() {
        for value in ["", "abc123", "ünïcödé 🍪", String(repeating: "x", count: 4000)] {
            let encrypted = ChromiumCookieCrypto.encrypt(value, key: key, hostKey: ".example.com", databaseVersion: 24)
            XCTAssertEqual(
                ChromiumCookieCrypto.decrypt(encrypted, key: key, hostKey: ".example.com", databaseVersion: 24), value
            )
        }
        let encrypted = ChromiumCookieCrypto.encrypt("abc", key: key, hostKey: "a.example", databaseVersion: 24)
        XCTAssertEqual(encrypted.count, 3 + 48, "the 32-byte hash, the value and the padding")
    }

    func testAWrongKeyGivesNil() {
        let other = ChromiumCookieCrypto.key(fromSafeStoragePassword: "walnuts")
        XCTAssertNotEqual(other, key)
        for version in [23, 24] {
            let encrypted = ChromiumCookieCrypto.encrypt("abc123", key: key, hostKey: "a.example", databaseVersion: version)
            XCTAssertNil(ChromiumCookieCrypto.decrypt(encrypted, key: other, hostKey: "a.example", databaseVersion: version))
        }
        let encrypted = ChromiumCookieCrypto.encrypt("abc123", key: key, hostKey: "a.example", databaseVersion: 24)
        XCTAssertNil(ChromiumCookieCrypto.decrypt(encrypted, key: Data(), hostKey: "a.example", databaseVersion: 24))
        XCTAssertNil(ChromiumCookieCrypto.decrypt(encrypted, key: key + key, hostKey: "a.example", databaseVersion: 24))
    }

    func testAWrongKeyWithBadPaddingGivesNilWithoutTheHostHash() {
        // Keys found by trying "wrong-0"…"wrong-3999": with CommonCrypto checking the
        // padding, each of these gave a (garbage) value for "abc123" at version 23.
        let encrypted = ChromiumCookieCrypto.encrypt("abc123", key: key, hostKey: "a.example", databaseVersion: 23)
        for password in ["wrong-223", "wrong-360", "wrong-431", "wrong-607", "wrong-1147", "wrong-1392", "wrong-1676"] {
            let other = ChromiumCookieCrypto.key(fromSafeStoragePassword: password)
            XCTAssertNil(ChromiumCookieCrypto.decrypt(encrypted, key: other, hostKey: "a.example", databaseVersion: 23), password)
        }
    }

    func testPaddingIsCheckedInFull() {
        XCTAssertEqual(ChromiumCookieCrypto.unpadded(Data([0x61, 0x62, 0x02, 0x02])), Data([0x61, 0x62]))
        XCTAssertEqual(ChromiumCookieCrypto.unpadded(Data(repeating: 16, count: 16)), Data())
        XCTAssertNil(ChromiumCookieCrypto.unpadded(Data([0x61, 0x01, 0x02])), "not all padding bytes are n")
        XCTAssertNil(ChromiumCookieCrypto.unpadded(Data([0x61, 0x00])), "0 is not a padding")
        XCTAssertNil(ChromiumCookieCrypto.unpadded(Data(repeating: 17, count: 17)), "more than a block")
        XCTAssertNil(ChromiumCookieCrypto.unpadded(Data([0x03, 0x03])), "longer than the data")
        XCTAssertNil(ChromiumCookieCrypto.unpadded(Data()))
    }

    func testAWrongHostGivesNilWhenTheHashIsThere() {
        let encrypted = ChromiumCookieCrypto.encrypt("abc123", key: key, hostKey: "a.example", databaseVersion: 24)
        XCTAssertNil(ChromiumCookieCrypto.decrypt(encrypted, key: key, hostKey: "b.example", databaseVersion: 24))
        // A value written without the hash is too short for one, or doesn't match it.
        let old = ChromiumCookieCrypto.encrypt("abc123", key: key, hostKey: "a.example", databaseVersion: 23)
        XCTAssertNil(ChromiumCookieCrypto.decrypt(old, key: key, hostKey: "a.example", databaseVersion: 24))
    }

    func testOnlyTheV10FormatIsRead() {
        let encrypted = ChromiumCookieCrypto.encrypt("abc123", key: key, hostKey: "a.example", databaseVersion: 24)
        XCTAssertNil(ChromiumCookieCrypto.decrypt(encrypted.dropFirst(3), key: key, hostKey: "a.example", databaseVersion: 24))
        XCTAssertNil(ChromiumCookieCrypto.decrypt(
            Data("v11".utf8) + encrypted.dropFirst(3), key: key, hostKey: "a.example", databaseVersion: 24
        ))
        XCTAssertNil(ChromiumCookieCrypto.decrypt(Data(), key: key, hostKey: "a.example", databaseVersion: 24))
        XCTAssertNil(ChromiumCookieCrypto.decrypt(Data("v10".utf8), key: key, hostKey: "a.example", databaseVersion: 24))
        XCTAssertNil(ChromiumCookieCrypto.decrypt(
            Data("v10".utf8) + Data([1, 2, 3]), key: key, hostKey: "a.example", databaseVersion: 24
        ), "not a whole block")
    }

    func testAValueThatIsNotUTF8GivesNil() {
        for version in [23, 24] {
            let encrypted = ChromiumCookieCrypto.encrypt(
                bytes: Data([0xff, 0xfe, 0x80]), key: key, hostKey: "a.example", databaseVersion: version
            )
            XCTAssertNil(ChromiumCookieCrypto.decrypt(encrypted, key: key, hostKey: "a.example", databaseVersion: version))
        }
    }
}
