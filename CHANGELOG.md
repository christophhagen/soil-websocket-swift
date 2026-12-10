# CHANGELOG

## 1.0.1

Bugfix release
- Fixes an issue where bytes were dropped immediately after connection upgrade, causing the first message to be lost

## 1.0.0

The first release of WebSocket connections for SOIL in Swift.

### SoilWebsocket

- `WebSocketServer` to accept websocket connections, optionally restricted to a request path
- `WebSocketConnection` as a SOIL `FrameConnection`, sending each frame as a single websocket message
- Client connections by URL (`ws://` and `wss://`) or by host and port, with additional upgrade headers
- Secure websockets on server and client, using SwiftNIO SSL
- `WebSocketConfiguration` for the maximum message size and the message type (binary or text) of outgoing frames
- In-order delivery of received frames, buffering frames until a receiver is set
- Handling of fragmented messages, pings and the closing handshake
- Compatibility with the standard `WebSocket` API in browsers and Node.js

### Documentation

- DocC documentation, including guides on servers and clients, secure connections and JavaScript clients

Requires [soil-core-swift](https://github.com/DLR-RB/soil-core-swift) 1.0.0 or later.

Supports macOS 13+, iOS 16+, tvOS 16+, watchOS 9+ and Linux (Swift 6.2+).
