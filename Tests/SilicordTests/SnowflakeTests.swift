import Foundation
import Silicord
import Testing

@Suite struct SnowflakeTests {
    @Test func resourceKindsHaveDistinctTypes() {
        let types = [
            ObjectIdentifier(UserID.self), ObjectIdentifier(GuildID.self),
            ObjectIdentifier(ChannelID.self), ObjectIdentifier(MessageID.self),
            ObjectIdentifier(ApplicationID.self), ObjectIdentifier(RoleID.self),
        ]
        #expect(Set(types).count == types.count)
    }

    @Test func sameKindEqualityAndHashingUseTheRawValue() throws {
        let raw = UserID(rawValue: 42)
        let parsed = try #require(UserID("00042"))
        let different = UserID(rawValue: 43)

        #expect(raw == parsed)
        #expect(raw != different)
        #expect(Set([raw, parsed, different]).count == 2)
    }

    @Test(arguments: [
        ("0", 0),
        ("000", 0),
        ("00042", 42),
        ("308994132968210433", 308_994_132_968_210_433),
        ("9223372036854775808", 9_223_372_036_854_775_808),
        ("18446744073709551615", UInt64.max),
        ("00018446744073709551615", UInt64.max),
    ] as [(String, UInt64)])
    func decimalConversion(input: String, expected: UInt64) throws {
        let id = try #require(ChannelID(input))
        #expect(id.rawValue == expected)
        #expect(String(id) == String(expected))
        #expect(ChannelID(String(id)) == id)
    }

    @Test(arguments: [
        "", "-1", "-0", "+1", " 1", "1 ", "1\n", "1\0", "1_000", "1.0", "1e3",
        "0x10", "0b10", "12a", "١٢", "１２", "18446744073709551616", "999999999999999999999",
    ])
    func rejectsInvalidDecimal(input: String) {
        #expect(RoleID(input) == nil)
    }

    @Test(arguments: [UInt64.zero, 9_007_199_254_740_993, UInt64.max])
    func codableRoundTripUsesAJSONString(rawValue: UInt64) throws {
        let id = MessageID(rawValue: rawValue)
        let data = try JSONEncoder().encode(id)
        #expect(data == Data("\"\(rawValue)\"".utf8))
        #expect(try JSONDecoder().decode(MessageID.self, from: data) == id)
    }

    @Test func decodesLeadingZerosAndEncodesCanonicalDecimal() throws {
        let id = try JSONDecoder().decode(ApplicationID.self, from: Data(#""0042""#.utf8))
        #expect(id.rawValue == 42)
        #expect(try JSONEncoder().encode(id) == Data(#""42""#.utf8))
    }

    @Test(arguments: ["42", "-1", "18446744073709551615", "1.5", "null", "true", "{}", "[]"])
    func rejectsNonStringJSON(json: String) {
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(UserID.self, from: Data(json.utf8))
        }
    }

    @Test(arguments: ["", "-1", "+1", "1.5", "18446744073709551616"])
    func malformedNestedStringsReportTheField(input: String) throws {
        struct Payload: Decodable {
            let guildID: GuildID
        }

        let data = try JSONEncoder().encode(["guildID": input])
        do {
            _ = try JSONDecoder().decode(Payload.self, from: data)
            Issue.record("Expected an invalid snowflake to fail decoding.")
        } catch DecodingError.dataCorrupted(let context) {
            #expect(context.codingPath.map(\.stringValue) == ["guildID"])
        }
    }

    @Test(arguments: [
        (0, 1_420_070_400_000),
        (4_194_303, 1_420_070_400_000),
        (4_194_304, 1_420_070_400_001),
        (308_994_132_968_210_433, 1_493_740_342_133),
        (UInt64.max, 5_818_116_911_103),
    ] as [(UInt64, UInt64)])
    func creationTimestamps(rawValue: UInt64, expected: UInt64) {
        let id = MessageID(rawValue: rawValue)
        #expect(id.creationTimestampMilliseconds == expected)
        #expect((id.creationDate.timeIntervalSince1970 * 1_000).rounded() == Double(expected))
    }
}
