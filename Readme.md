# SoilWebsocket

[![CI](https://github.com/christophhagen/soil-websocket-swift/actions/workflows/ci.yml/badge.svg)](https://github.com/christophhagen/soil-websocket-swift/actions/workflows/ci.yml)
[![Swift versions](https://img.shields.io/endpoint?url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2Fchristophhagen%2Fsoil-websocket-swift%2Fbadge%3Ftype%3Dswift-versions)](https://swiftpackageindex.com/christophhagen/soil-websocket-swift)
[![Platforms](https://img.shields.io/endpoint?url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2Fchristophhagen%2Fsoil-websocket-swift%2Fbadge%3Ftype%3Dplatforms)](https://swiftpackageindex.com/christophhagen/soil-websocket-swift)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE.txt)

WebSocket connections for [SOIL](https://github.com/DLR-RB/soil-core-swift) components, with both a server and a client.

`WebSocketConnection` conforms to `FrameConnection` from SOIL. You can apply any `MessageEncoding` to it, and then use it with remote and hosted components like any other connection.
A common use is connecting a JavaScript SOIL implementation in a browser or Node.js to Swift components.

The API documentation is available on the [Swift Package Index](https://swiftpackageindex.com/christophhagen/soil-websocket-swift/documentation/soilwebsocket).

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

## Features

- Server and client side, both providing a `FrameConnection`
- Each SOIL frame is sent as exactly one WebSocket message, so no additional framing is needed
- Frames are delivered to the receiver in order, one at a time
- Frames received before a receiver is set are buffered, so that no frames are lost while setting up components
- Compatible with the standard `WebSocket` API in browsers and Node.js
- Binary or text messages for outgoing frames, both are accepted for incoming frames
- Handles fragmented messages, pings and the closing handshake
- Secure websockets (`wss://`) on server and client, using [SwiftNIO SSL](https://github.com/apple/swift-nio-ssl)
- Based on [SwiftNIO](https://github.com/apple/swift-nio), supporting Apple platforms and Linux

## Installation

This package supports [Swift Package Manager](https://swift.org/package-manager/).
Add the package as a dependency in your `Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/christophhagen/soil-websocket-swift.git", from: "1.0.0")
],
```

and add the product to any target that needs it:

```swift
.product(name: "SoilWebsocket", package: "soil-websocket-swift")
```

Alternatively, add it through Xcode via *File ▸ Add Package Dependencies…* and entering the repository URL.

For secure websockets, also add `.product(name: "NIOSSL", package: "swift-nio-ssl")` to create TLS configurations.

The package requires Swift 6.2 or later, and supports macOS 13, iOS 16, tvOS 16, watchOS 9 and Linux.

## Usage

### Server

The server accepts websocket upgrade requests and provides each connected client through the `connections` stream:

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
The `connections` stream should only be iterated once, and finishes when the server is closed.

`server.close()` stops accepting new connections, but existing connections stay open.
Close them individually with `connection.close()`.

### Client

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

If the server rejects the upgrade, `connect` throws `WebSocketConnection.ConnectionError.upgradeRejected`.

### Using a connection

A `WebSocketConnection` is a SOIL `FrameConnection`.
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

Server and client both accept a `WebSocketConfiguration`:

```swift
let configuration = WebSocketConfiguration(
    maxMessageSize: 1 << 24, // Largest accepted incoming message (default: 16 MiB)
    messageType: .text       // Send frames as text messages (default: .binary)
)
let server = try await WebSocketServer(port: 8080, configuration: configuration)
```

Messages larger than `maxMessageSize` close the connection.
Use `.text` only with encodings that produce valid UTF-8, such as JSON.

Both also accept an optional NIO `EventLoopGroup`. The default is `MultiThreadedEventLoopGroup.singleton`.

### Secure websockets

Server and client accept a `TLSConfiguration` from `NIOSSL` to encrypt connections.
Without one, connections are unencrypted (`ws://`).

```swift
import NIOSSL

// Server: provide the certificate chain and private key
let certificates = try NIOSSLCertificate.fromPEMFile("cert.pem")
let key = try NIOSSLPrivateKey(file: "key.pem", format: .pem)
let server = try await WebSocketServer(
    port: 8443,
    path: "/soil",
    tlsConfiguration: .makeServerConfiguration(
        certificateChain: certificates.map { .certificate($0) },
        privateKey: .privateKey(key)
    )
)

// Client: `wss://` URLs verify the server with the system trust roots
let connection = try await WebSocketConnection.connect(to: URL(string: "wss://example.com/soil")!)

// Client: trust a custom certificate authority, e.g. for self-signed certificates
var tls = TLSConfiguration.makeClientConfiguration()
tls.trustRoots = .certificates(try NIOSSLCertificate.fromPEMFile("ca.pem"))
let other = try await WebSocketConnection.connect(
    to: URL(string: "wss://localhost:8443/soil")!,
    tlsConfiguration: tls
)
```

The default port for `wss://` URLs is 443.
Use `connect(host:port:...)` with a `tlsConfiguration` to connect securely by host and port.
Passing a `tlsConfiguration` with a `ws://` URL throws `ConnectionError.invalidURL`.

Browsers only connect to servers with a certificate they trust.
For local development, create a locally trusted certificate, e.g. with [mkcert](https://github.com/FiloSottile/mkcert).

## Authentication

To authenticate clients, use [SoilAuthentication](https://github.com/christophhagen/soil-security-swift) from `soil-security-swift`.
It performs a handshake with SOIL messages at the start of a connection, which also works for browser clients, since they can't set HTTP headers for websockets:

```swift
for await connection in server.connections {
    let messages = try await connection.acceptAuthentication(using: TokenVerification(token: "secret"), encoding: JsonMessageEncoding())
    ...
}
```

## JavaScript clients

Connect with the standard `WebSocket` API. Each WebSocket message contains exactly one SOIL frame:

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

If the JavaScript side uses JSON encoding, configure the Swift side with `messageType: .text`, so that frames arrive as strings.

## Limitations

- Incoming frames are buffered without a limit when the receiver is slower than the sender, or not yet set.
- WebSocket extensions (e.g. `permessage-deflate`) and subprotocols are not negotiated.

## Documentation

The documentation catalog is located in `Sources/SoilWebsocket/SoilWebsocket.docc`, and contains detailed guides:

- [Servers and Clients](https://swiftpackageindex.com/christophhagen/soil-websocket-swift/documentation/soilwebsocket/serversandclients): Accepting and establishing connections, and exchanging frames
- [Secure Connections](https://swiftpackageindex.com/christophhagen/soil-websocket-swift/documentation/soilwebsocket/secureconnections): Encrypting connections with TLS
- [JavaScript Clients](https://swiftpackageindex.com/christophhagen/soil-websocket-swift/documentation/soilwebsocket/javascriptclients): Connecting browsers and Node.js

To preview the documentation, open the package in Xcode and select *Product ▸ Build Documentation*.

## Testing

```bash
swift build   # compile the library
swift test    # run the test suite
```

The tests start a local server and connect clients to it. They cover message exchange in both directions, large and empty messages, closing, path rejection, and a `RemoteStorage` using a `HostedStorage` over a websocket.
TLS tests use the test certificates in `Tests/SoilWebsocketTests/TestCertificates.swift` (for testing only, the private key is public).

## Copyright and license

### Copyright

SOIL WebSocket Transport in Swift (soil-websocket-swift)

Copyright 2026 Christoph Hagen ([info@christophhagen.de](mailto:info@christophhagen.de))

### License

This repository is provided under the [MIT license](LICENSE.txt).

## Contributing

Contributions to this project are welcome.
You may open issues, fix or expand documentation, provide new functionality or create more and better tests.
If you have a minor contribution you can open a pull request right away.
For any major contribution please open an issue first or discuss with the repository maintainer.
See [CONTRIBUTING.md](CONTRIBUTING.md) for details.
