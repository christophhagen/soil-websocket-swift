import Foundation
import NIOSSL
import Soil
import Testing
@testable import SoilWebsocket

/// Collects received frames for inspection
private actor FrameCollector: FrameReceiver {

    private(set) var frames: [Data] = []

    private var waiters: [(count: Int, continuation: CheckedContinuation<Void, Never>)] = []

    nonisolated func accept(frame data: Data) -> any Request {
        AsyncRequest { await self.append(data) }
    }

    private func append(_ data: Data) {
        frames.append(data)
        waiters.removeAll { waiter in
            guard frames.count >= waiter.count else { return false }
            waiter.continuation.resume()
            return true
        }
    }

    /// Wait until at least `count` frames are received
    func waitFor(count: Int) async {
        guard frames.count < count else { return }
        await withCheckedContinuation { waiters.append((count, $0)) }
    }
}

/// Start a server on a free port and connect a client to it
/// - Parameter host: The host name used by the client
/// - Parameter secure: Use TLS with the test certificates
private func makePair(
    host: String = "127.0.0.1",
    secure: Bool = false,
    configuration: WebSocketConfiguration = .init()
) async throws -> (server: WebSocketServer, serverSide: WebSocketConnection, client: WebSocketConnection) {
    let server = try await WebSocketServer(
        host: "127.0.0.1",
        port: 0,
        path: "/soil",
        configuration: configuration,
        tlsConfiguration: secure ? try TestCertificates.serverConfiguration() : nil
    )
    let port = try #require(server.port)
    let client = try await WebSocketConnection.connect(
        to: try #require(URL(string: "\(secure ? "wss" : "ws")://\(host):\(port)/soil")),
        configuration: configuration,
        tlsConfiguration: secure ? try TestCertificates.clientConfiguration() : nil
    )
    var iterator = server.connections.makeAsyncIterator()
    let serverSide = try #require(await iterator.next())
    return (server, serverSide, client)
}

@Test func framesAreExchangedInBothDirections() async throws {
    let (server, serverSide, client) = try await makePair()
    let serverReceiver = FrameCollector()
    let clientReceiver = FrameCollector()
    serverSide.setReceiver(serverReceiver)
    client.setReceiver(clientReceiver)

    let messages = (0..<100).map { Data("Message \($0)".utf8) }
    for message in messages {
        client.send(message: message)
        serverSide.send(message: message)
    }

    await serverReceiver.waitFor(count: messages.count)
    await clientReceiver.waitFor(count: messages.count)
    #expect(await serverReceiver.frames == messages)
    #expect(await clientReceiver.frames == messages)

    await client.close().wait()
    await server.close()
}

@Test func largeAndEmptyFrames() async throws {
    let (server, serverSide, client) = try await makePair()
    let receiver = FrameCollector()
    serverSide.setReceiver(receiver)

    let large = Data((0..<1_000_000).map { UInt8(truncatingIfNeeded: $0) })
    await client.send(message: large).wait()
    await client.send(message: Data()).wait()

    await receiver.waitFor(count: 2)
    #expect(await receiver.frames == [large, Data()])

    await client.close().wait()
    await server.close()
}

@Test func framesAreBufferedUntilReceiverIsSet() async throws {
    let (server, serverSide, client) = try await makePair()

    // Send frames before the server sets a receiver
    let messages = (0..<20).map { Data("Message \($0)".utf8) }
    for message in messages {
        await client.send(message: message).wait()
    }
    try await Task.sleep(for: .milliseconds(100))

    let receiver = FrameCollector()
    serverSide.setReceiver(receiver)
    await receiver.waitFor(count: messages.count)
    #expect(await receiver.frames == messages)

    await client.close().wait()
    await server.close()
}

@Test func closingNotifiesRemote() async throws {
    let (server, serverSide, client) = try await makePair()
    #expect(await serverSide.isOpen())

    let closed = AsyncStream<Void>.makeStream()
    await serverSide.onClose { closed.continuation.yield() }

    await client.close().wait()
    var iterator = closed.stream.makeAsyncIterator()
    await iterator.next()

    #expect(await !serverSide.isOpen())
    #expect(await !client.isOpen())
    await server.close()
}

@Test func rejectsWrongPath() async throws {
    let server = try await WebSocketServer(host: "127.0.0.1", port: 0, path: "/soil")
    let port = try #require(server.port)
    await #expect(throws: WebSocketConnection.ConnectionError.self) {
        _ = try await WebSocketConnection.connect(host: "127.0.0.1", port: port, path: "/other")
    }
    await server.close()
}

@Test func messagesOverEncodedConnection() async throws {
    let (server, serverSide, client) = try await makePair(configuration: .init(messageType: .text))
    let serverMessages = await serverSide.apply(encoding: JsonMessageEncoding())
    let clientMessages = await client.apply(encoding: JsonMessageEncoding())

    let storage = InMemoryStorage()
    let remote = await RemoteStorage(connection: clientMessages)
    let hosted = await HostedStorage(hosting: storage, through: serverMessages)

    // Request a value from the hosted storage through the websocket
    await storage.accept(.integer(42), for: ["a", "b"], at: .current()).wait()
    #expect(await remote.currentValue(for: ["a", "b"]) == .integer(42))
    withExtendedLifetime(hosted) { }

    await client.close().wait()
    await server.close()
}

// MARK: - Secure websockets

@Test(arguments: ["127.0.0.1", "localhost"])
func framesAreExchangedOverTLS(host: String) async throws {
    let (server, serverSide, client) = try await makePair(host: host, secure: true)
    let serverReceiver = FrameCollector()
    let clientReceiver = FrameCollector()
    serverSide.setReceiver(serverReceiver)
    client.setReceiver(clientReceiver)

    let large = Data((0..<1_000_000).map { UInt8(truncatingIfNeeded: $0) })
    let messages = [Data("Hello".utf8), Data(), large]
    for message in messages {
        client.send(message: message)
        serverSide.send(message: message)
    }

    await serverReceiver.waitFor(count: messages.count)
    await clientReceiver.waitFor(count: messages.count)
    #expect(await serverReceiver.frames == messages)
    #expect(await clientReceiver.frames == messages)

    await client.close().wait()
    #expect(await !client.isOpen())
    await server.close()
}

@Test func messagesOverEncodedTLSConnection() async throws {
    let (server, serverSide, client) = try await makePair(secure: true)
    let remote = await RemoteStorage(connection: await client.apply(encoding: JsonMessageEncoding()))
    let storage = InMemoryStorage()
    let hosted = await HostedStorage(hosting: storage, through: await serverSide.apply(encoding: JsonMessageEncoding()))

    await storage.accept(.integer(42), for: ["a", "b"], at: .current()).wait()
    #expect(await remote.currentValue(for: ["a", "b"]) == .integer(42))
    withExtendedLifetime(hosted) { }

    await client.close().wait()
    await server.close()
}

@Test func untrustedServerCertificateIsRejected() async throws {
    let server = try await WebSocketServer(
        host: "127.0.0.1",
        port: 0,
        tlsConfiguration: try TestCertificates.serverConfiguration()
    )
    let port = try #require(server.port)
    // The default trust roots don't include the test certificate authority
    await #expect(throws: NIOSSLError.self) {
        _ = try await WebSocketConnection.connect(to: try #require(URL(string: "wss://localhost:\(port)/")))
    }
    await server.close()
}

@Test func unencryptedClientIsRejectedByTLSServer() async throws {
    let server = try await WebSocketServer(
        host: "127.0.0.1",
        port: 0,
        tlsConfiguration: try TestCertificates.serverConfiguration()
    )
    let port = try #require(server.port)
    await #expect(throws: (any Error).self) {
        _ = try await WebSocketConnection.connect(host: "127.0.0.1", port: port)
    }
    await server.close()
}

@Test func tlsConfigurationRequiresSecureScheme() async throws {
    await #expect(throws: WebSocketConnection.ConnectionError.invalidURL) {
        _ = try await WebSocketConnection.connect(
            to: try #require(URL(string: "ws://localhost:1/")),
            tlsConfiguration: try TestCertificates.clientConfiguration()
        )
    }
}
