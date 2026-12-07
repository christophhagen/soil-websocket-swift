import Foundation
import NIOConcurrencyHelpers
import NIOCore
import NIOFoundationCompat
import NIOWebSocket
import Soil

/**
 A frame connection to a remote component over a websocket.

 Each SOIL frame is transmitted as a single websocket message.
 Incoming text and binary messages are both forwarded to the receiver as frames,
 outgoing frames are sent as binary messages by default.

 Connections are created by a ``WebSocketServer`` for each connecting client,
 or by connecting to a server using ``connect(to:headers:configuration:tlsConfiguration:group:)``
 or ``connect(host:port:path:headers:configuration:tlsConfiguration:group:)``.
 Both unencrypted (`ws://`) and secure (`wss://`) connections are supported.
 */
public final class WebSocketConnection: FrameConnection {

    /// The underlying NIO channel
    private let channel: any Channel

    /// The opcode used for outgoing messages
    private let opcode: WebSocketOpcode

    /// The receiver of incoming frames (weakly referenced, like other SOIL connections)
    private let receiver = NIOLockedValueBox(WeakReceiver())

    /// Completed when a receiver is set for the first time, or when the connection is closed
    private let deliveryStarted: EventLoopPromise<Void>

    /// Completed when the connection is closed, and all received frames are delivered
    private let framesDelivered: EventLoopPromise<Void>

    /**
     Create a connection and attach the websocket handlers to the channel.
     - Note: Must be called on the event loop of the channel, after the websocket upgrade completed.
     */
    init(channel: any Channel, isClient: Bool, configuration: WebSocketConfiguration) throws {
        self.channel = channel
        self.opcode = configuration.messageType.opcode
        let deliveryStarted = channel.eventLoop.makePromise(of: Void.self)
        self.deliveryStarted = deliveryStarted
        let framesDelivered = channel.eventLoop.makePromise(of: Void.self)
        self.framesDelivered = framesDelivered

        let (frames, continuation) = AsyncStream<Data>.makeStream()
        try channel.pipeline.syncOperations.addHandlers(
            NIOWebSocketFrameAggregator(
                minNonFinalFragmentSize: 0,
                maxAccumulatedFrameCount: .max,
                maxAccumulatedFrameSize: configuration.maxMessageSize
            ),
            WebSocketFrameHandler(isClient: isClient, frames: continuation)
        )

        // Frames are buffered until the first receiver is set, so that no frames are lost while setting up components.
        // Delivery also starts when the channel closes, to drop remaining frames and notify about the closing.
        channel.closeFuture.whenComplete { _ in self.startDelivery() }

        // Forward frames in order, waiting for each to be processed.
        // The task ends when the channel is closed.
        Task {
            try? await deliveryStarted.futureResult.get()
            for await frame in frames {
                await self.receiver.withLockedValue { $0.value }?.accept(frame: frame).wait()
            }
            framesDelivered.succeed()
        }
    }

    /// The local address of the connection
    public var localAddress: SocketAddress? {
        channel.localAddress
    }

    /// The address of the remote peer
    public var remoteAddress: SocketAddress? {
        channel.remoteAddress
    }

    // MARK: FrameConnection

    /**
     Send a frame as a single websocket message.
     - Parameter message: The frame to send
     - Returns: A request which completes when the message is written to the socket.
     */
    @discardableResult
    public func send(message: Data) -> any Request {
        let frame = WebSocketFrame(fin: true, opcode: opcode, data: ByteBuffer(data: message))
        return FutureRequest(channel.writeAndFlush(frame))
    }

    /**
     Set the receiver of incoming frames.

     The receiver is referenced weakly, so it must be kept alive elsewhere.
     Frames received before the first receiver is set are buffered and delivered once a receiver is set.
     Frames are delivered in order, and the next frame is only delivered after the previous one is processed.
     - Parameter receiver: The new receiver, or `nil` to drop incoming frames
     - Returns: A completed request, since the receiver is set immediately
     */
    @discardableResult
    public func setReceiver(_ receiver: (any FrameReceiver)?) -> any Request {
        self.receiver.withLockedValue { $0.value = receiver }
        if receiver != nil {
            startDelivery()
        }
        return CompletedRequest()
    }

    /// Start forwarding received frames to the receiver, if not already started
    private func startDelivery() {
        let isFirst = receiver.withLockedValue { state in
            defer { state.isDelivering = true }
            return !state.isDelivering
        }
        if isFirst {
            deliveryStarted.succeed()
        }
    }

    /// The current receiver of incoming frames, if it is still alive
    public func getReceiver() async -> (any FrameReceiver)? {
        receiver.withLockedValue { $0.value }
    }

    // MARK: Connection

    /// Indicate if the underlying socket is still connected
    public func isOpen() async -> Bool {
        channel.isActive
    }

    /**
     Close the connection.

     Sends a websocket close frame with status `1000` (normal closure), and then closes the socket.
     - Returns: A request which completes when the socket is closed.
     */
    @discardableResult
    public func close() -> any Request {
        let channel = self.channel
        var data = channel.allocator.buffer(capacity: 2)
        data.write(webSocketErrorCode: .normalClosure)
        let frame = WebSocketFrame(fin: true, opcode: .connectionClose, data: data)
        let closed = channel.writeAndFlush(frame)
            .flatMap { channel.close() }
            .recover { _ in }
        return FutureRequest(closed)
    }

    /**
     Execute a closure when the connection is closed.

     The closure runs after all frames received before closing are delivered to the receiver.
     - Parameter block: The closure to execute
     */
    public func onClose(perform block: @escaping @Sendable () -> Void) async {
        framesDelivered.futureResult.whenComplete { _ in block() }
    }
}

// MARK: - Helpers

/// A weak reference to a frame receiver
private struct WeakReceiver {

    weak var value: (any FrameReceiver)?

    /// Indicate if frames are forwarded to the receiver, or buffered until a receiver is set
    var isDelivering = false
}

/// A request that completes with an event loop future
private struct FutureRequest: Request {

    let future: EventLoopFuture<Void>

    init(_ future: EventLoopFuture<Void>) {
        self.future = future
    }

    func wait() async {
        try? await future.get()
    }
}

// MARK: - Channel handler

/**
 Handles the websocket protocol details of a connection.

 - Forwards the payload of (aggregated) binary and text messages
 - Answers pings and close frames
 - Masks outgoing frames on the client side, as required by RFC 6455
 */
private final class WebSocketFrameHandler: ChannelDuplexHandler {

    typealias InboundIn = WebSocketFrame
    typealias OutboundIn = WebSocketFrame
    typealias OutboundOut = WebSocketFrame

    /// Indicate if the handler is used for a client, which must mask all frames
    private let isClient: Bool

    /// The stream of received messages
    private let frames: AsyncStream<Data>.Continuation

    /// Indicate if a close frame was already sent
    private var closeSent = false

    init(isClient: Bool, frames: AsyncStream<Data>.Continuation) {
        self.isClient = isClient
        self.frames = frames
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        let frame = unwrapInboundIn(data)
        switch frame.opcode {
        case .binary, .text:
            // The aggregator only unmasks fragmented messages, single frames may still be masked
            var payload = frame.unmaskedData
            frames.yield(payload.readData(length: payload.readableBytes) ?? Data())

        case .ping:
            let pong = WebSocketFrame(fin: true, opcode: .pong, data: frame.unmaskedData)
            context.writeAndFlush(wrapOutboundOut(prepare(pong)), promise: nil)

        case .connectionClose:
            guard !closeSent else {
                // Reply to our own close frame
                context.close(promise: nil)
                return
            }
            // Echo the status code (if any) and close the connection
            var payload = frame.unmaskedData
            let code = payload.readSlice(length: 2) ?? ByteBuffer()
            closeSent = true
            let reply = WebSocketFrame(fin: true, opcode: .connectionClose, data: code)
            let loopBoundContext = NIOLoopBound(context, eventLoop: context.eventLoop)
            context.writeAndFlush(wrapOutboundOut(prepare(reply))).whenComplete { _ in
                loopBoundContext.value.close(promise: nil)
            }

        default:
            // Ignore pongs and other control frames
            break
        }
    }

    func write(context: ChannelHandlerContext, data: NIOAny, promise: EventLoopPromise<Void>?) {
        let frame = unwrapOutboundIn(data)
        if frame.opcode == .connectionClose {
            // Only a single close frame may be sent
            guard !closeSent else {
                promise?.succeed()
                return
            }
            closeSent = true
        }
        context.write(wrapOutboundOut(prepare(frame)), promise: promise)
    }

    /// Mask a frame before sending, if required
    private func prepare(_ frame: WebSocketFrame) -> WebSocketFrame {
        guard isClient else {
            return frame
        }
        var frame = frame
        frame.maskKey = .random()
        return frame
    }

    func channelInactive(context: ChannelHandlerContext) {
        frames.finish()
        context.fireChannelInactive()
    }

    func errorCaught(context: ChannelHandlerContext, error: any Error) {
        context.close(promise: nil)
    }
}
