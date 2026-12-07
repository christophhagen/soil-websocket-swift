# Servers and Clients

Accept connections with a server, connect to a server as a client, and exchange SOIL frames.

## Overview

Both sides of a websocket are represented by a ``WebSocketConnection``, which is a SOIL `FrameConnection`.
After a connection is established, the server and the client side behave the same.

### Running a server

A ``WebSocketServer`` accepts websocket upgrade requests,
and provides each connected client through the ``WebSocketServer/connections`` stream:

```swift
let server = try await WebSocketServer(
    host: "0.0.0.0",    // Listen on all interfaces (default)
    port: 8080,         // Use 0 to select a free port, see `server.port`
    path: "/soil"       // Only accept upgrades for this path, `nil` accepts all paths
)

for await connection in server.connections {
    print("Client connected from \(connection.remoteAddress?.description ?? "unknown")")
    // Set up components for the connection
}
```

Requests with a different path, or plain HTTP requests, are answered with `400 Bad Request`.
The ``WebSocketServer/connections`` stream should only be iterated once, and finishes when the server is closed.

``WebSocketServer/close()`` stops accepting new connections, but existing connections stay open.
Close them individually with ``WebSocketConnection/close()``.

### Connecting to a server

Connect to a server by URL, or by host and port:

```swift
let connection = try await WebSocketConnection.connect(to: URL(string: "ws://localhost:8080/soil")!)

let other = try await WebSocketConnection.connect(
    host: "localhost",
    port: 8080,
    path: "/soil",
    headers: ["Authorization": "Bearer ..."] // Additional headers for the upgrade request
)
```

If the server rejects the upgrade, the functions throw ``WebSocketConnection/ConnectionError/upgradeRejected``.

### Using a connection

Apply an encoding to get a `MessageConnection` for remote and hosted components:

```swift
let messages = await connection.apply(encoding: JsonMessageEncoding())
```

You can also exchange raw frames directly:

```swift
connection.setReceiver(myFrameReceiver)          // Receiver is referenced weakly, earlier frames are buffered until set
await connection.send(message: Data([1, 2, 3])).wait()

await connection.onClose { print("Connection closed") } // Runs after all received frames are delivered
await connection.close().wait()                  // Sends a close frame (code 1000), then closes the socket
```

### Configuration

Server and client both accept a ``WebSocketConfiguration``:

```swift
let configuration = WebSocketConfiguration(
    maxMessageSize: 1 << 24, // Largest accepted incoming message (default: 16 MiB)
    messageType: .text       // Send frames as text messages (default: .binary)
)
let server = try await WebSocketServer(port: 8080, configuration: configuration)
```

Messages larger than ``WebSocketConfiguration/maxMessageSize`` close the connection.
Use ``WebSocketConfiguration/MessageType/text`` only with encodings that produce valid UTF-8, such as JSON.
Incoming text and binary messages are both accepted, regardless of the configured message type.

Both also accept an optional NIO `EventLoopGroup`. The default is `MultiThreadedEventLoopGroup.singleton`.

### Authentication

To authenticate clients, use `SoilAuthentication` from [soil-security-swift](https://github.com/christophhagen/soil-security-swift).
It performs a handshake with SOIL messages at the start of a connection,
which also works for browser clients, since they can't set HTTP headers for websockets:

```swift
for await connection in server.connections {
    let messages = try await connection.acceptAuthentication(
        using: TokenVerification(token: "secret"),
        encoding: JsonMessageEncoding()
    )
    ...
}
```

### Limitations

- Incoming frames are buffered without a limit when the receiver is slower than the sender, or not yet set.
- WebSocket extensions (e.g. `permessage-deflate`) and subprotocols are not negotiated.
