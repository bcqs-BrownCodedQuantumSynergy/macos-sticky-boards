import Foundation
import Security
import StickyCore

/// Stores per-provider API keys in macOS Keychain; keys never touch plaintext JSON files.
enum LLMKeychain {
    private static var service: String {
        "\(AppProfile.current.bundleIdentifier).llm-api-key"
    }

    static func readKey(for provider: LLMProviderPreset) -> String {
        if let envKey = ProcessInfo.processInfo.environment["STICKY_LLM_API_KEY"], !envKey.isEmpty {
            return envKey
        }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: provider.rawValue,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data,
              let value = String(data: data, encoding: .utf8) else {
            return ""
        }
        return value
    }

    static func saveKey(_ rawKey: String, for provider: LLMProviderPreset) throws {
        let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if key.isEmpty {
            deleteKey(for: provider)
            return
        }
        guard let data = key.data(using: .utf8) else {
            throw WorkbenchFailure.message("API Key 编码失败")
        }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: provider.rawValue
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data
        ]
        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw WorkbenchFailure.message("写入系统钥匙串失败（状态码 \(addStatus)）")
            }
        } else if updateStatus != errSecSuccess {
            throw WorkbenchFailure.message("更新系统钥匙串失败（状态码 \(updateStatus)）")
        }
    }

    static func deleteKey(for provider: LLMProviderPreset) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: provider.rawValue
        ]
        SecItemDelete(query as CFDictionary)
    }
}
