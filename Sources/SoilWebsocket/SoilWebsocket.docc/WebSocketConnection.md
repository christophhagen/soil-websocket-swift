# ``SoilWebsocket/WebSocketConnection``

## Topics

### Connecting to a Server

- ``connect(to:headers:configuration:tlsConfiguration:group:)``
- ``connect(host:port:path:headers:configuration:tlsConfiguration:group:)``
- ``ConnectionError``

### Exchanging Frames

- ``send(message:)``
- ``setReceiver(_:)``
- ``getReceiver()``

### Connection State

- ``isOpen()``
- ``close()``
- ``onClose(perform:)``
- ``localAddress``
- ``remoteAddress``
