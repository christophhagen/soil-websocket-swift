import Foundation
import NIOCore
import NIOHTTP1
import NIOPosix
import NIOWebSocket
import Soil
import Testing
@testable import SoilWebsocket

/// Collects received frames
private actor ReceivedFrames: FrameReceiver {

    private(set) var frames: [Data] = []

    nonisolated func accept(frame data: Data) -> any Request {
        AsyncRequest { await self.append(data) }
    }

    private func append(_ data: Data) {
        frames.append(data)
    }
}

/**
 Buffers all writes of the server until a frame with the payload is written, and then writes all data at once,
 so that the upgrade response and the frame arrive in the same read on the client.

 The buffered writes are reported as completed, since the upgrade only continues once the response is written.
 */
private final class CoalescingHandler: ChannelOutboundHandler {

    typealias OutboundIn = ByteBuffer

    typealias OutboundOut = ByteBuffer

    private let payload: String

    /// The buffered data, `nil` once released
    private var buffered: ByteBuffer? = ByteBuffer()

    init(payload: String) {
        self.payload = payload
    }

    func write(context: ChannelHandlerContext, data: NIOAny, promise: EventLoopPromise<Void>?) {
        guard var buffered else {
            context.write(data, promise: promise)
            return
        }
        var buffer = unwrapOutboundIn(data)
        let isPayload = String(buffer: buffer) == payload
        buffered.writeBuffer(&buffer)
        promise?.succeed()
        guard isPayload else {
            self.buffered = buffered
            return
        }
        self.buffered = nil
        context.writeAndFlush(wrapOutboundOut(buffered), promise: nil)
    }

    func flush(context: ChannelHandlerContext) {
        if buffered == nil {
            context.flush()
        }
    }
}

/// A frame sent by the server right after the upgrade must not be lost, even if it arrives together with the upgrade response
@Test func frameSentWithUpgradeResponseIsReceived() async throws {
    let payload = "Sent with the upgrade response"
    let server = try await ServerBootstrap(group: MultiThreadedEventLoopGroup.singleton)
        .childChannelInitializer { channel in
            channel.eventLoop.makeCompletedFuture {
                try channel.pipeline.syncOperations.addHandler(CoalescingHandler(payload: payload))
                let upgrader = NIOWebSocketServerUpgrader(
                    shouldUpgrade: { channel, _ in channel.eventLoop.makeSucceededFuture([:]) },
                    upgradePipelineHandler: { channel, _ in
                        channel.writeAndFlush(WebSocketFrame(fin: true, opcode: .binary, data: ByteBuffer(string: payload)))
                    })
                try channel.pipeline.syncOperations.configureHTTPServerPipeline(
                    withServerUpgrade: (upgraders: [upgrader], completionHandler: { _ in }))
            }
        }
        .bind(host: "127.0.0.1", port: 0)
        .get()
    let port = try #require(server.localAddress?.port)

    let client = try await WebSocketConnection.connect(host: "127.0.0.1", port: port, path: "/")
    let receiver = ReceivedFrames()
    client.setReceiver(receiver)

    // The frame is either delivered quickly, or never
    let deadline = ContinuousClock.now + .seconds(2)
    while await receiver.frames.isEmpty, ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(10))
    }
    #expect(await receiver.frames == [Data(payload.utf8)])

    await client.close().wait()
    try await server.close()
}
