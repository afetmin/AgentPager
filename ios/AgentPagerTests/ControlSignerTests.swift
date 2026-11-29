import Foundation
import XCTest
@testable import AgentPager

final class ControlSignerTests: XCTestCase {
    func testSigningTextMatchesSwiftAndKotlinSpec() throws {
        let envelope = SignedControlEnvelope(
            messageId: "6f539e96-6bce-4fdc-94d5-3cf4ea755622",
            sentAt: 1_785_067_200_000,
            deviceId: "nova4",
            sequence: 7,
            nonce: "nonce-7",
            payload: ControlPayload(taskID: "task-1", action: .approve),
            signature: ""
        )

        let expected = """
        1
        6f539e96-6bce-4fdc-94d5-3cf4ea755622
        1785067200000
        nova4
        7
        nonce-7
        control.request
        {"action":"approve","taskID":"task-1"}
        """
        XCTAssertEqual(try ControlSigner.signingText(for: envelope), expected)
    }

    func testSigningTextWithValueEscapesCleanlyWithoutSlashEscaping() throws {
        let envelope = SignedControlEnvelope(
            messageId: "6F539E96-6BCE-4FDC-94D5-3CF4EA755622",
            sentAt: 1_785_067_200_000,
            deviceId: "iphone-17",
            sequence: 8,
            nonce: "nonce-8",
            payload: ControlPayload(taskID: "task-1", action: .answer, value: "a/b"),
            signature: ""
        )

        let text = try ControlSigner.signingText(for: envelope)
        XCTAssertTrue(text.contains("\n6f539e96-6bce-4fdc-94d5-3cf4ea755622\n"))
        XCTAssertTrue(text.hasSuffix("{\"action\":\"answer\",\"taskID\":\"task-1\",\"value\":\"a/b\"}"))
    }

    func testStableHMACSignature() throws {
        let secret = Data(repeating: 0x42, count: 32)
        let envelope = SignedControlEnvelope(
            messageId: "6f539e96-6bce-4fdc-94d5-3cf4ea755622",
            sentAt: 1_785_067_200_000,
            deviceId: "nova4",
            sequence: 7,
            nonce: "nonce-7",
            payload: ControlPayload(taskID: "task-1", action: .approve),
            signature: ""
        )

        let first = try ControlSigner.sign(envelope, secret: secret)
        let second = try ControlSigner.sign(envelope, secret: secret)
        XCTAssertEqual(first, second)
        XCTAssertEqual(Data(base64Encoded: first)?.count, 32)

        var denied = envelope
        denied.payload.action = .deny
        XCTAssertNotEqual(first, try ControlSigner.sign(denied, secret: secret))
    }
}
