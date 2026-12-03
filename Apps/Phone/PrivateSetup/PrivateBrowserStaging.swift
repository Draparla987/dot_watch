import Foundation
import Security
import DotCore

public enum BrowserStagingLocation {
    fileprivate static var query: [String: Any]? {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "DotPrivateStagingAccessGroup") as? String else {
            return nil
        }
        return [kSecClass as String: kSecClassGenericPassword,
                kSecAttrAccessGroup as String: group,
                kSecAttrService as String: "vinculacion-dot-safari",
                kSecAttrAccount as String: "pendiente"]
    }

    public static func clear() throws {
        guard let query else { return }
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw DotError.invalidCredentials }
    }
}

#if PERSONAL_DIAGNOSTICS
public enum PrivateBrowserStaging {
    public static func read() throws -> Data? {
        guard var query = BrowserStagingLocation.query else { return nil }
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw DotError.invalidCredentials }
        return data
    }

    public static func stage(_ transfer: PrivateCredentialTransfer) throws {
        guard let query = BrowserStagingLocation.query else { throw DotError.invalidCredentials }
        let data = try transfer.canonicalData()
        var attributes = query
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(attributes as CFDictionary, nil)
        if status == errSecSuccess { return }
        guard status == errSecDuplicateItem else { throw DotError.invalidCredentials }
        guard let pending = try read() else { throw DotError.invalidCredentials }
        let existing = try PrivateCredentialTransfer(data: pending, existingAccountID: nil)
        guard existing.credentials.accountID == transfer.credentials.accountID else { throw DotError.accountChangeRequiresSignOut }
        let update = [kSecValueData as String: data] as CFDictionary
        guard SecItemUpdate(query as CFDictionary, update) == errSecSuccess else { throw DotError.invalidCredentials }
    }
}
#endif
