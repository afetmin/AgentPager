import CryptoKit
import Foundation

public enum ControlSigner {
    public static func sign(_ envelope: SignedControlEnvelope, secret: Data) throws -> String {
        let key = SymmetricKey(data: secret)
        let text = try signingText(for: envelope)
        let authentication = HMAC<SHA256>.authenticationCode(
            for: Data(text.utf8),
            using: key
        )
        return Data(authentication).base64EncodedString()
    }

    public static func signingText(for envelope: SignedControlEnvelope) throws -> String {
        let payloadText = try canonicalPayload(envelope.payload)
        return [
            String(envelope.version),
            envelope.messageId.lowercased(),
            String(envelope.sentAt),
            envelope.deviceId,
            String(envelope.sequence),
            envelope.nonce,
            envelope.type,
            payloadText,
        ].joined(separator: "\n")
    }

    private static func canonicalPayload(_ payload: ControlPayload) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(payload)
        guard let text = String(data: data, encoding: .utf8) else {
            throw EncodingError.invalidValue(
                payload,
                .init(codingPath: [], debugDescription: "无法生成规范 JSON")
            )
        }
        return text
    }
}
