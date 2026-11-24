import NIOWebSocket

/**
 Options for websocket connections.
 */
public struct WebSocketConfiguration: Sendable {

    /**
     The websocket message type used for outgoing frames.
     */
    public enum MessageType: Sendable {

        /// Send frames as binary messages (`ArrayBuffer` or `Blob` in JavaScript)
        case binary

        /// Send frames as text messages (`string` in JavaScript).
        /// Only use this with encodings that produce valid UTF-8, e.g. JSON.
        case text

        var opcode: WebSocketOpcode {
            switch self {
            case .binary: .binary
            case .text: .text
            }
        }
    }

    /// The maximum size of a received message (in bytes), larger messages close the connection.
    public var maxMessageSize: Int

    /// The websocket message type used for outgoing frames.
    public var messageType: MessageType

    /**
     Create a websocket configuration.
     - Parameter maxMessageSize: The maximum size of a received message in bytes (default: 16 MiB)
     - Parameter messageType: The websocket message type for outgoing frames (default: `.binary`)
     */
    public init(maxMessageSize: Int = 1 << 24, messageType: MessageType = .binary) {
        precondition(maxMessageSize > 0 && maxMessageSize <= UInt32.max, "Invalid maximum message size")
        self.maxMessageSize = maxMessageSize
        self.messageType = messageType
    }
}
