import Foundation
import NIOCore
import NIOHTTP1
import NIOPosix
import NIOWebSocket

extension WebSocketConnection {

    /**
     An error when connecting to a websocket server.
     */
    public enum ConnectionError: Error {

        /// The URL is not a valid `ws://` URL
        case invalidURL

        /// The server did not accept the websocket upgrade
        case upgradeRejected
    }

    /**
     Connect to a websocket server.
     - Parameter url: The url of the server, e.g. `ws://localhost:8080/soil`
     - Parameter headers: Additional HTTP headers for the upgrade request
     - Parameter configuration: The options for the websocket connection
     - Parameter group: The event loop group to use for networking
     - Returns: The established connection
     - Throws: ``ConnectionError`` or networking errors.
     - Note: Secure websockets (`wss://`) are not supported.
     */
    public static func connect(
        to url: URL,
        headers: [String: String] = [:],
        configuration: WebSocketConfiguration = .init(),
        group: any EventLoopGroup = MultiThreadedEventLoopGroup.singleton
    ) async throws -> WebSocketConnection {
        guard url.scheme?.lowercased() == "ws", let host = url.host else {
            throw ConnectionError.invalidURL
        }
        let path = url.path.isEmpty ? "/" : url.path
        return try await connect(
            host: host,
            port: url.port ?? 80,
            path: url.query.map { path + "?" + $0 } ?? path,
            headers: headers,
            configuration: configuration,
            group: group
        )
    }

    /**
     Connect to a websocket server.
     - Parameter host: The host name or address of the server
     - Parameter port: The port of the server
     - Parameter path: The request path for the websocket upgrade (default: `/`)
     - Parameter headers: Additional HTTP headers for the upgrade request
     - Parameter configuration: The options for the websocket connection
     - Parameter group: The event loop group to use for networking
     - Returns: The established connection
     - Throws: ``ConnectionError`` or networking errors.
     */
    public static func connect(
        host: String,
        port: Int,
        path: String = "/",
        headers: [String: String] = [:],
        configuration: WebSocketConfiguration = .init(),
        group: any EventLoopGroup = MultiThreadedEventLoopGroup.singleton
    ) async throws -> WebSocketConnection {
        var headers = HTTPHeaders(Array(headers))
        if !headers.contains(name: "Host") {
            headers.add(name: "Host", value: "\(host):\(port)")
        }
        headers.add(name: "Content-Length", value: "0")
        let requestHead = HTTPRequestHead(version: .http1_1, method: .GET, uri: path, headers: headers)

        let upgradeResult: EventLoopFuture<WebSocketConnection?> = try await ClientBootstrap(group: group)
            .channelOption(.socketOption(.tcp_nodelay), value: 1)
            .connect(host: host, port: port) { channel in
                channel.eventLoop.makeCompletedFuture {
                    let upgrader = NIOTypedWebSocketClientUpgrader<WebSocketConnection?>(
                        maxFrameSize: configuration.maxMessageSize,
                        upgradePipelineHandler: { channel, _ in
                            channel.eventLoop.makeCompletedFuture {
                                try WebSocketConnection(channel: channel, isClient: true, configuration: configuration)
                            }
                        }
                    )
                    let upgradeConfiguration = NIOTypedHTTPClientUpgradeConfiguration<WebSocketConnection?>(
                        upgradeRequestHead: requestHead,
                        upgraders: [upgrader],
                        notUpgradingCompletionHandler: { channel in
                            channel.close().map { nil }
                        }
                    )
                    return try channel.pipeline.syncOperations.configureUpgradableHTTPClientPipeline(
                        configuration: .init(upgradeConfiguration: upgradeConfiguration)
                    )
                }
            }

        guard let connection = try await upgradeResult.get() else {
            throw ConnectionError.upgradeRejected
        }
        return connection
    }
}
