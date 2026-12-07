# Secure Connections

Encrypt connections with TLS, using secure websockets (`wss://`).

## Overview

``WebSocketServer`` and ``WebSocketConnection`` accept a `TLSConfiguration` from
[SwiftNIO SSL](https://github.com/apple/swift-nio-ssl) to encrypt connections.
Without one, connections are unencrypted (`ws://`).

To create TLS configurations, add the `NIOSSL` product to your target:

```swift
.product(name: "NIOSSL", package: "swift-nio-ssl")
```

### Server

Provide the certificate chain and the private key of the server:

```swift
import NIOSSL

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
```

### Client

Connections to `wss://` URLs verify the server certificate with the trust roots of the system:

```swift
let connection = try await WebSocketConnection.connect(to: URL(string: "wss://example.com/soil")!)
```

Provide a custom configuration to trust other certificate authorities, e.g. for self-signed certificates:

```swift
var tls = TLSConfiguration.makeClientConfiguration()
tls.trustRoots = .certificates(try NIOSSLCertificate.fromPEMFile("ca.pem"))
let connection = try await WebSocketConnection.connect(
    to: URL(string: "wss://localhost:8443/soil")!,
    tlsConfiguration: tls
)
```

The default port for `wss://` URLs is 443.
Use ``WebSocketConnection/connect(host:port:path:headers:configuration:tlsConfiguration:group:)``
with a `tlsConfiguration` to connect securely by host and port.
Passing a `tlsConfiguration` with a `ws://` URL throws ``WebSocketConnection/ConnectionError/invalidURL``.

### Browsers

Browsers only connect to servers with a certificate they trust.
For local development, create a locally trusted certificate, e.g. with [mkcert](https://github.com/FiloSottile/mkcert).
