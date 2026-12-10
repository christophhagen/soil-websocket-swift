import Foundation
import NIOCore
import NIOHTTP1
import NIOPosix
import NIOSSL
import NIOWebSocket

extension WebSocketConnection {

    /**
     An error when connecting to a websocket server.
     */
    public enum ConnectionError: Error {

        /// The URL is not a valid `ws://` or `wss://` URL,
        /// or a TLS configuration was provided for a `ws://` URL
        case invalidURL

        /// The server did not accept the websocket upgrade
        case upgradeRejected
    }

    /**
     Connect to a websocket server.
     - Parameter url: The url of the server, e.g. `ws://localhost:8080/soil` or `wss://example.com/soil`
     - Parameter headers: Additional HTTP headers for the upgrade request
     - Parameter configuration: The options for the websocket connection
     - Parameter tlsConfiguration: The TLS options for `wss://` URLs.
     If `nil`, the server certificate is verified using the default trust roots of the system.
     - Parameter group: The event loop group to use for networking
     - Returns: The established connection
     - Throws: ``ConnectionError``, TLS or networking errors.
     */
    public static func connect(
        to url: URL,
        headers: [String: String] = [:],
        configuration: WebSocketConfiguration = .init(),
        tlsConfiguration: TLSConfiguration? = nil,
        group: any EventLoopGroup = MultiThreadedEventLoopGroup.singleton
    ) async throws -> WebSocketConnection {
        guard let host = url.host else {
            throw ConnectionError.invalidURL
        }
        let isSecure: Bool
        switch url.scheme?.lowercased() {
        case "ws" where tlsConfiguration == nil: isSecure = false
        case "wss": isSecure = true
        default: throw ConnectionError.invalidURL
        }
        let path = url.path.isEmpty ? "/" : url.path
        return try await connect(
            host: host,
            port: url.port ?? (isSecure ? 443 : 80),
            path: url.query.map { path + "?" + $0 } ?? path,
            headers: headers,
            configuration: configuration,
            tlsConfiguration: isSecure ? (tlsConfiguration ?? .makeClientConfiguration()) : nil,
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
     - Parameter tlsConfiguration: The TLS options for a secure connection, or `nil` for an unencrypted connection
     - Parameter group: The event loop group to use for networking
     - Returns: The established connection
     - Throws: ``ConnectionError``, TLS or networking errors.
     */
    public static func connect(
        host: String,
        port: Int,
        path: String = "/",
        headers: [String: String] = [:],
        configuration: WebSocketConfiguration = .init(),
        tlsConfiguration: TLSConfiguration? = nil,
        group: any EventLoopGroup = MultiThreadedEventLoopGroup.singleton
    ) async throws -> WebSocketConnection {
        let sslContext = try tlsConfiguration.map(NIOSSLContext.init)
        // Server name indication (SNI) is not allowed for IP addresses,
        // the certificate is then verified against the address of the server
        let isIPAddress = (try? SocketAddress(ipAddress: host, port: 0)) != nil
        let serverHostname = isIPAddress ? nil : host

        var headers = HTTPHeaders(Array(headers))
        if !headers.contains(name: "Host") {
            headers.add(name: "Host", value: "\(host):\(port)")
        }
        headers.add(name: "Content-Length", value: "0")
        let requestHead = HTTPRequestHead(version: .http1_1, method: .GET, uri: path, headers: headers)

        let upgradeResult: EventLoopFuture<WebSocketConnection?> = try await ClientBootstrap(group: group)
            .channelOption(.tcpOption(.tcp_nodelay), value: 1)
            .connect(host: host, port: port) { channel in
                channel.eventLoop.makeCompletedFuture {
                    if let sslContext {
                        let handler = try NIOSSLClientHandler(context: sslContext, serverHostname: serverHostname)
                        try channel.pipeline.syncOperations.addHandler(handler)
                    }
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
                    var pipelineConfiguration = NIOUpgradableHTTPClientPipelineConfiguration(upgradeConfiguration: upgradeConfiguration)
                    // The server may send frames right after the upgrade response, which then arrive in the same read.
                    // These bytes remain in the HTTP decoder, and would be dropped when it is removed after the upgrade.
                    pipelineConfiguration.leftOverBytesStrategy = .forwardBytes
                    return try channel.pipeline.syncOperations.configureUpgradableHTTPClientPipeline(
                        configuration: pipelineConfiguration
                    )
                }
            }

        guard let connection = try await upgradeResult.get() else {
            throw ConnectionError.upgradeRejected
        }
        return connection
    }
}
