import Foundation
import Testing
@testable import TaggerCore

@Suite struct KeychainTests {
    @Test func keychainRoundTrip() {
        let account = "test-\(UUID().uuidString)"
        defer { Keychain.set(nil, account: account) }
        #expect(Keychain.get(account: account) == nil)
        Keychain.set("geheim-123", account: account)
        #expect(Keychain.get(account: account) == "geheim-123")
        Keychain.set("neu-456", account: account)   // update an existing item
        #expect(Keychain.get(account: account) == "neu-456")
        Keychain.set(nil, account: account)
        #expect(Keychain.get(account: account) == nil)
    }

    @Test func emptyStringDeletes() {
        let account = "test-\(UUID().uuidString)"
        defer { Keychain.set(nil, account: account) }
        Keychain.set("x", account: account)
        Keychain.set("", account: account)
        #expect(Keychain.get(account: account) == nil)
    }
}
