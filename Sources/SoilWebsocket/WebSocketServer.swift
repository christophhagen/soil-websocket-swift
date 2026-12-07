import NIOCore
import NIOHTTP1
import NIOPosix
import NIOSSL
import NIOWebSocket

/**
 A websocket server accepting connections from SOIL components.

 Each client that successfully upgrades to a websocket is provided as a ``WebSocketConnection``
 through the ``connections`` stream:

 ```swift
 let server = try await WebSocketServer(port: 8080, path: "/soil")
 for await connection in server.connections {
     let messages = await connection.apply(encoding: JsonMessageEncoding())
     ...
 }
 ```
 */
public final class WebSocketServer: Sendable {

    /// The connections of clients which successfully connected to the server.
    /// - Note: The stream should only be iterated once, and finishes when the server is closed.
    public let connections: AsyncStream<WebSocketConnection>

    /// The listening server channel
    private let channel: any Channel

    /**
     Start a websocket server.
     - Parameter host: The address to bind to (default: all interfaces)
     - Parameter port: The port to listen on, use `0` to select a free port.
     - Parameter path: The path where websocket upgrades are accepted, or `nil` to accept all paths.
     - Parameter configuration: The options for the websocket connections
     - Parameter tlsConfiguration: The TLS options to accept secure connections (`wss://`), or `nil` for unencrypted connections.
     Create a configuration with `TLSConfiguration.makeServerConfiguration(certificateChain:privateKey:)`.
     - Parameter group: The event loop group to use for networking
     - Throws: Errors when the TLS configuration is invalid, or when binding to the address fails.
     */
    public init(
        host: String = "0.0.0.0",
        port: Int,
        path: String? = nil,
        configuration: WebSocketConfiguration = .init(),
        tlsConfiguration: TLSConfiguration? = nil,
        group: any EventLoopGroup = MultiThreadedEventLoopGroup.singleton
    ) async throws {
        let (connections, continuation) = AsyncStream<WebSocketConnection>.makeStream()
        self.connections = connections
        let sslContext = try tlsConfiguration.map(NIOSSLContext.init)

        let channel = try await ServerBootstrap(group: group)
            .serverChannelOption(.socketOption(.so_reuseaddr), value: 1)
            .childChannelOption(.socketOption(.tcp_nodelay), value: 1)
            .childChannelInitializer { channel in
                channel.eventLoop.makeCompletedFuture {
                    if let sslContext {
                        try channel.pipeline.syncOperations.addHandler(NIOSSLServerHandler(context: sslContext))
                    }
                    let upgrader = NIOTypedWebSocketServerUpgrader<Void>(
                        maxFrameSize: configuration.maxMessageSize,
                        shouldUpgrade: { channel, head in
                            let accepted = path == nil || head.uri.split(separator: "?").first.map(String.init) == path
                            return channel.eventLoop.makeSucceededFuture(accepted ? HTTPHeaders() : nil)
                        },
                        upgradePipelineHandler: { channel, _ in
                            channel.eventLoop.makeCompletedFuture {
                                let connection = try WebSocketConnection(
                                    channel: channel,
                                    isClient: false,
                                    configuration: configuration
                                )
                                continuation.yield(connection)
                            }
                        }
                    )
                    let upgradeConfiguration = NIOTypedHTTPServerUpgradeConfiguration<Void>(
                        upgraders: [upgrader],
                        notUpgradingCompletionHandler: { channel in
                            channel.eventLoop.makeCompletedFuture {
                                try channel.pipeline.syncOperations.addHandler(RejectingHTTPHandler())
                            }
                        }
                    )
                    _ = try channel.pipeline.syncOperations.configureUpgradableHTTPServerPipeline(
                        configuration: .init(upgradeConfiguration: upgradeConfiguration)
                    )
                }
            }
            .bind(host: host, port: port)
            .get()
        self.channel = channel

        channel.closeFuture.whenComplete { _ in
            continuation.finish()
        }
    }

    /// The port on which the server is listening
    public var port: Int? {
        channel.localAddress?.port
    }

    /**
     Stop accepting new connections.
     - Note: Existing connections are not closed.
     */
    public func close() async {
        try? await channel.close()
    }
}

/**
 Responds to plain HTTP requests (without a valid websocket upgrade) and closes the connection.
 */
private final class RejectingHTTPHandler: ChannelInboundHandler {

    typealias InboundIn = HTTPServerRequestPart
    typealias OutboundOut = HTTPServerResponsePart

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        // Respond at the end of the request, since a refused upgrade request only forwards the `.end` part
        guard case .end = unwrapInboundIn(data) else {
            return
        }
        var headers = HTTPHeaders()
        headers.add(name: "Connection", value: "close")
        headers.add(name: "Content-Length", value: "0")
        let head = HTTPResponseHead(version: .http1_1, status: .badRequest, headers: headers)
        context.write(wrapOutboundOut(.head(head)), promise: nil)
        let loopBoundContext = NIOLoopBound(context, eventLoop: context.eventLoop)
        context.writeAndFlush(wrapOutboundOut(.end(nil))).whenComplete { _ in
            loopBoundContext.value.close(promise: nil)
        }
    }
}
