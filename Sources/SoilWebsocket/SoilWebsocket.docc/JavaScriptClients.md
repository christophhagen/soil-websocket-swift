# JavaScript Clients

Connect SOIL components in a browser or Node.js to a Swift server.

## Overview

``WebSocketServer`` is compatible with the standard `WebSocket` API in browsers and Node.js.
Each WebSocket message contains exactly one SOIL frame:

```javascript
const socket = new WebSocket("ws://localhost:8080/soil");
socket.binaryType = "arraybuffer"; // Receive binary messages as ArrayBuffer instead of Blob

socket.onmessage = (event) => {
    // event.data is an ArrayBuffer (binary) or a string (text messages)
    soilConnection.receive(event.data);
};

// Strings and binary data are both accepted by the server
socket.send(encodedFrame);
```

If the JavaScript side uses JSON encoding, configure the Swift side with
``WebSocketConfiguration/MessageType/text``, so that frames arrive as strings:

```swift
let server = try await WebSocketServer(
    port: 8080,
    path: "/soil",
    configuration: WebSocketConfiguration(messageType: .text)
)
for await connection in server.connections {
    let messages = await connection.apply(encoding: JsonMessageEncoding())
    ...
}
```

Browsers can't set HTTP headers for websocket connections.
To authenticate browser clients, perform a handshake with SOIL messages after connecting,
as described in <doc:ServersAndClients#Authentication>.
