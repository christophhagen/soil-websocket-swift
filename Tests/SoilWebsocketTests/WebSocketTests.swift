import Foundation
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
private func makePair(
    configuration: WebSocketConfiguration = .init()
) async throws -> (server: WebSocketServer, serverSide: WebSocketConnection, client: WebSocketConnection) {
    let server = try await WebSocketServer(host: "127.0.0.1", port: 0, path: "/soil", configuration: configuration)
    let port = try #require(server.port)
    let client = try await WebSocketConnection.connect(
        to: try #require(URL(string: "ws://127.0.0.1:\(port)/soil")),
        configuration: configuration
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
    let serverMessages = await serverSide.apply(encoding: JsonEncoding())
    let clientMessages = await client.apply(encoding: JsonEncoding())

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
