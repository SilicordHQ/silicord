/// A nested Gateway resource without a dedicated Silicord model.
///
/// Checks object shape, not resource schemas, for fields such as partial message embeds, polls, and components.
public struct DiscordGatewayObject: Decodable, Equatable, Sendable, CustomDebugStringConvertible, CustomReflectable {
    /// A nested JSON value. Integer values in the signed or unsigned 64-bit
    /// range are preserved; other numbers use Double precision.
    public enum Value: Decodable, Equatable, Sendable {
        /// JSON null.
        case null
        /// A JSON boolean.
        case boolean(Bool)
        /// A JSON integer in the signed 64-bit range.
        case integer(Int64)
        /// A nonnegative JSON integer above Int64.max, up to UInt64.max.
        case unsignedInteger(UInt64)
        /// A JSON number not represented by either integer case.
        case number(Double)
        /// A JSON string.
        case string(String)
        /// A JSON array in wire order.
        case array([Value])
        /// A JSON object.
        case object(DiscordGatewayObject)

        /// Decodes a JSON value without converting Snowflake strings or 64-bit integers.
        public init(from decoder: any Decoder) throws {
            let field = try decoder.singleValueContainer()
            if field.decodeNil() {
                self = .null
            } else if let value = try? field.decode(String.self) {
                self = .string(value)
            } else if let value = try? field.decode(Bool.self) {
                self = .boolean(value)
            } else if let value = try? field.decode(Int64.self) {
                self = .integer(value)
            } else if let value = try? field.decode(UInt64.self) {
                self = .unsignedInteger(value)
            } else if let value = try? field.decode(Double.self) {
                self = .number(value)
            } else if let value = try? decoder.unkeyedContainer() {
                var elements = value
                var values: [Value] = []
                if let count = elements.count { values.reserveCapacity(count) }
                while !elements.isAtEnd { values.append(try elements.decode(Value.self)) }
                self = .array(values)
            } else {
                self = .object(try DiscordGatewayObject(from: decoder))
            }
        }
    }

    /// The object's fields by their original JSON keys.
    public let fields: [String: Value]

    /// Decodes a JSON object.
    public init(from decoder: any Decoder) throws {
        fields = try [String: Value](from: decoder)
    }

    /// A debug description that omits server-provided fields.
    public var debugDescription: String { "DiscordGatewayObject" }
    /// Reflection omits server-provided fields.
    public var customMirror: Mirror { Mirror(self, children: [:]) }
}
