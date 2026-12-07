import Foundation
import Security

/// The two BYO credentials this app needs. No key is ever bundled with
/// the app — spec: api-key-management "No bundled or shared credentials".
enum APIProvider: String, CaseIterable {
    case groq = "groq"
    case openAI = "openai"

    var displayName: String {
        switch self {
        case .groq: return "Groq"
        case .openAI: return "OpenAI"
        }
    }
}

enum KeychainError: Error {
    case unexpectedStatus(OSStatus)
}

/// Stores API keys exclusively in the macOS Keychain (`kSecClassGenericPassword`).
/// Keys are never written to UserDefaults, log files, or any plain-text
/// location — spec: api-key-management "Secure local storage".
struct KeychainStore {
    private let service: String

    // Defaults to the real, production Keychain item. Tests must pass a
    // distinct `service` — otherwise every test run reads/overwrites/
    // deletes the user's actual, live Groq/OpenAI keys (this was a real
    // bug: KeychainStoreTests used the default production service, so
    // `swift test` was silently wiping the real keys on every run via
    // its `tearDown`, on top of the code-signing cdhash instability).
    init(service: String = "ru.vbritvich.quietnotes.apikeys") {
        self.service = service
    }

    private func query(for provider: APIProvider) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: provider.rawValue
        ]
    }

    func set(_ key: String, for provider: APIProvider) throws {
        var attributes = query(for: provider)
        let data = Data(key.utf8)

        // Try update first; fall back to add if no item exists yet.
        let updateAttributes: [String: Any] = [kSecValueData as String: data]
        var status = SecItemUpdate(attributes as CFDictionary, updateAttributes as CFDictionary)

        if status == errSecItemNotFound {
            attributes[kSecValueData as String] = data
            status = SecItemAdd(attributes as CFDictionary, nil)
        }

        guard status == errSecSuccess else {
            throw KeychainError.unexpectedStatus(status)
        }
    }

    func get(_ provider: APIProvider) throws -> String? {
        var attributes = query(for: provider)
        attributes[kSecReturnData as String] = true
        attributes[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: AnyObject?
        let status = SecItemCopyMatching(attributes as CFDictionary, &result)

        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess, let data = result as? Data else {
            throw KeychainError.unexpectedStatus(status)
        }
        return String(data: data, encoding: .utf8)
    }

    func delete(_ provider: APIProvider) throws {
        let status = SecItemDelete(query(for: provider) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError.unexpectedStatus(status)
        }
    }

    /// True once the user has entered *something* for this provider — used
    /// to gate transcription/summarization before any network call is made
    /// (spec: transcription/meeting-summarization "Missing API key handling").
    func hasKey(for provider: APIProvider) -> Bool {
        (try? get(provider))?.isEmpty == false
    }
}
