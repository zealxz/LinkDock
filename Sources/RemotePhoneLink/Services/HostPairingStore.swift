import Foundation
import Security

enum HostPairingStore {
    private static let recordsKey = "hostPairedDevices.v1"
    private static let macIdentityKey = "hostMacIdentity.v1"
    private static let keychainService = "com.local.remotephonelink.host-pairing"

    static func macIdentity(defaults: UserDefaults = .standard) -> UUID {
        if let value = defaults.string(forKey: macIdentityKey),
           let identity = UUID(uuidString: value) {
            return identity
        }
        let identity = UUID()
        defaults.set(identity.uuidString.lowercased(), forKey: macIdentityKey)
        return identity
    }

    static func loadDevices(defaults: UserDefaults = .standard) -> [HostPairedDevice] {
        guard let data = defaults.data(forKey: recordsKey),
              let devices = try? JSONDecoder().decode([HostPairedDevice].self, from: data)
        else { return [] }
        return devices.sorted { $0.pairedAt > $1.pairedAt }
    }

    static func save(
        phoneID: String,
        phoneName: String,
        secret: Data,
        defaults: UserDefaults = .standard,
        now: Date = .now
    ) throws {
        let normalizedID = phoneID.lowercased()
        let baseQuery: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: keychainService,
            kSecAttrAccount: normalizedID,
        ]
        let updateStatus = SecItemUpdate(
            baseQuery as CFDictionary,
            [kSecValueData: secret] as CFDictionary
        )
        if updateStatus == errSecItemNotFound {
            var addQuery = baseQuery
            addQuery[kSecValueData] = secret
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw HostPairingError.keychainFailure(addStatus)
            }
        } else if updateStatus != errSecSuccess {
            throw HostPairingError.keychainFailure(updateStatus)
        }

        do {
            try HostLocalSecretStore.save(secret, phoneID: normalizedID)
        } catch {
            throw HostPairingError.localSecretFailure(error.localizedDescription)
        }

        var devices = loadDevices(defaults: defaults)
        if let index = devices.firstIndex(where: { $0.id == normalizedID }) {
            devices[index].name = String(phoneName.prefix(64))
            devices[index].pairedAt = now
        } else {
            devices.append(HostPairedDevice(
                id: normalizedID,
                name: String(phoneName.prefix(64)),
                pairedAt: now,
                lastSeenAt: nil
            ))
        }
        if let data = try? JSONEncoder().encode(devices) {
            defaults.set(data, forKey: recordsKey)
        }
    }

    /// Returns the pairing secret for a phone, or `nil` when the phone was
    /// never paired with this Mac. A Keychain failure other than "item not
    /// found" (denied authorization, locked keychain) throws instead of
    /// returning `nil`, so callers can tell the owner to fix the Keychain
    /// rather than wrongly suggesting a fresh pairing.
    static func secret(for phoneID: String) throws -> Data? {
        let normalizedID = phoneID.lowercased()
        if let localSecret = HostLocalSecretStore.load(phoneID: normalizedID) {
            return localSecret
        }
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: keychainService,
            kSecAttrAccount: normalizedID,
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne,
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess, let secret = result as? Data else {
            throw HostDiscoveryError.keychainUnavailable(status)
        }
        try? HostLocalSecretStore.save(secret, phoneID: normalizedID)
        return secret
    }

    static func remove(
        phoneID: String,
        defaults: UserDefaults = .standard
    ) throws {
        let normalizedID = phoneID.lowercased()
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: keychainService,
            kSecAttrAccount: normalizedID,
        ]
        let status = SecItemDelete(query as CFDictionary)
        try? HostLocalSecretStore.remove(phoneID: normalizedID)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw HostPairingError.keychainFailure(status)
        }

        let remaining = loadDevices(defaults: defaults).filter { $0.id != normalizedID }
        guard let data = try? JSONEncoder().encode(remaining) else { return }
        defaults.set(data, forKey: recordsKey)
    }

    static func markSeen(
        phoneID: String,
        at date: Date = .now,
        defaults: UserDefaults = .standard
    ) {
        let normalizedID = phoneID.lowercased()
        var devices = loadDevices(defaults: defaults)
        guard let index = devices.firstIndex(where: { $0.id == normalizedID }) else {
            return
        }
        devices[index].lastSeenAt = date
        guard let data = try? JSONEncoder().encode(devices) else { return }
        defaults.set(data, forKey: recordsKey)
    }
}

private enum HostLocalSecretStore {
    private static let expectedSecretBytes = 32

    static func load(phoneID: String) -> Data? {
        guard isValid(phoneID),
              let data = try? Data(contentsOf: secretURL(phoneID: phoneID)),
              data.count == expectedSecretBytes
        else { return nil }
        return data
    }

    static func save(_ secret: Data, phoneID: String) throws {
        guard isValid(phoneID), secret.count == expectedSecretBytes else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        let fileManager = FileManager.default
        let directory = secretsDirectory
        try fileManager.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try fileManager.setAttributes(
            [.posixPermissions: 0o700],
            ofItemAtPath: directory.path
        )
        let destination = secretURL(phoneID: phoneID)
        try secret.write(to: destination, options: .atomic)
        try fileManager.setAttributes(
            [.posixPermissions: 0o600],
            ofItemAtPath: destination.path
        )
    }

    static func remove(phoneID: String) throws {
        guard isValid(phoneID) else { return }
        let destination = secretURL(phoneID: phoneID)
        guard FileManager.default.fileExists(atPath: destination.path) else { return }
        try FileManager.default.removeItem(at: destination)
    }

    private static var secretsDirectory: URL {
        let applicationSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        )[0]
        return applicationSupport
            .appendingPathComponent("远程手机连接", isDirectory: true)
            .appendingPathComponent("PairingSecrets", isDirectory: true)
    }

    private static func secretURL(phoneID: String) -> URL {
        secretsDirectory.appendingPathComponent("\(phoneID).key", isDirectory: false)
    }

    private static func isValid(_ phoneID: String) -> Bool {
        phoneID.range(of: #"^[a-f0-9]{12}$"#, options: .regularExpression) != nil
    }
}
