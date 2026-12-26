import CryptoKit
import Foundation
import Security
@preconcurrency import Network

/// No App Group entitlement, network host, or clipboard is required. Each
/// process keeps a separate local Keychain item, created by explicit setup.
enum KeyboardKey {
    private static var item: [String:Any] {
        [kSecClass as String:kSecClassGenericPassword,
         kSecAttrService as String:(Bundle.main.bundleIdentifier ?? "Skydive") + ".keyboard.v1",
         kSecAttrAccount as String:"local-insertion"]
    }

    static func load() -> Data? {
        var q = item
        q[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary,&result) == errSecSuccess,
              let bytes = result as? Data, bytes.count == 32 else { return nil }
        return bytes
    }

    static func save(_ bytes: Data) -> Bool {
        guard bytes.count == 32 else { return false }
        let values: [String:Any] = [kSecValueData as String:bytes,
            kSecAttrAccessible as String:kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        let status = SecItemUpdate(item as CFDictionary,values as CFDictionary)
        if status == errSecItemNotFound {
            return SecItemAdd(item.merging(values){ _,v in v } as CFDictionary,nil) == errSecSuccess
        }
        return status == errSecSuccess
    }

    static func clear() { SecItemDelete(item as CFDictionary) }

    static func generate() -> Data {
        SymmetricKey(size:.bits256).withUnsafeBytes { Data($0) }
    }
}

/// Only public key markers enter the dedicated setup field. Both sides keep
/// their ephemeral private key in memory and store only the derived local key.
struct KeyboardPairing {
    private let ephemeral = Curve25519.KeyAgreement.PrivateKey()

    var marker: String { "SD80#" + ephemeral.publicKey.rawRepresentation.base64EncodedString() }

    func localKey(peer marker: String) -> Data? {
        guard marker != self.marker, let data = KeyboardDraft.pairingPublicKey(marker),
              let remote = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation:data),
              let shared = try? ephemeral.sharedSecretFromKeyAgreement(with:remote) else { return nil }
        let key = shared.hkdfDerivedSymmetricKey(using:SHA256.self,
            salt:Data("Skydive local keyboard pairing v1".utf8),sharedInfo:Data(),outputByteCount:32)
        return key.withUnsafeBytes { Data($0) }
    }
}

enum KeyboardWire {
    static let endpoint = NWEndpoint.hostPort(host:.ipv4(.loopback),port:48713)
    static func parameters() -> NWParameters {
        let config = NWParameters.udp
        config.requiredInterfaceType = .loopback
        return config
    }
    private static func context(_ reply: Bool) -> Data {
        Data((reply ? "Skydive.keyboard.reply.v1" : "Skydive.keyboard.request.v1").utf8)
    }
    static func seal(_ packet: KeyboardPacket, key: Data, reply: Bool) throws -> Data {
        let payload = try packet.encoded()
        guard key.count == 32, let data = try AES.GCM.seal(
            payload, using:SymmetricKey(data:key), authenticating:context(reply)
        ).combined else { throw CocoaError(.coderInvalidValue) }
        return data
    }
    static func open(_ data: Data, key: Data, reply: Bool) throws -> KeyboardPacket {
        guard key.count == 32, data.count < 9216 else { throw CocoaError(.coderInvalidValue) }
        let payload = try AES.GCM.open(AES.GCM.SealedBox(combined:data),
            using:SymmetricKey(data:key),authenticating:context(reply))
        return try KeyboardPacket.decode(payload)
    }
}
