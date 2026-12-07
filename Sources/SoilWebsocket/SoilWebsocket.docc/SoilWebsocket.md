# ``SoilWebsocket``

Connect SOIL components over WebSockets, with both a server and a client.

## Overview

``WebSocketConnection`` conforms to `FrameConnection` from [SOIL](https://github.com/DLR-RB/soil-core-swift).
You can apply any `MessageEncoding` to it, and then use it with remote and hosted components like any other connection.
A common use is connecting a JavaScript SOIL implementation in a browser or Node.js to Swift components.

```swift
import Soil
import SoilWebsocket

// Server: host a storage for every client that connects
let storage = InMemoryStorage()
let server = try await WebSocketServer(port: 8080, path: "/soil")
for await connection in server.connections {
    let messages = await connection.apply(encoding: JsonMessageEncoding())
    let hosted = await HostedStorage(hosting: storage, through: messages)
    // Keep `hosted` alive for as long as the connection is used
}

// Client: use the storage of the server
let connection = try await WebSocketConnection.connect(to: URL(string: "ws://localhost:8080/soil")!)
let messages = await connection.apply(encoding: JsonMessageEncoding())
let remote = await RemoteStorage(connection: messages)
let value = await remote.currentValue(for: ["sensor", "value"])
```

Each SOIL frame is sent as exactly one WebSocket message, so no additional framing is needed.
Frames are delivered to the receiver in order, one at a time.
Frames received before a receiver is set are buffered, so that no frames are lost while setting up components.

The package is based on [SwiftNIO](https://github.com/apple/swift-nio),
and supports secure websockets (`wss://`) using [SwiftNIO SSL](https://github.com/apple/swift-nio-ssl).

## Topics

### Essentials

- <doc:ServersAndClients>
- <doc:SecureConnections>
- <doc:JavaScriptClients>

### Server

- ``WebSocketServer``

### Connections

- ``WebSocketConnection``
- ``WebSocketConnection/ConnectionError``

### Configuration

- ``WebSocketConfiguration``
- ``WebSocketConfiguration/MessageType``
