//
//  PTPIPConnection.swift
//  AlphaRemote
//
//  PTP/IP 客户端：命令通道 + 事件通道（TCP 15740）。
//  实现 ISO 15740 PTP-IP 的握手、操作请求/响应、数据阶段与事件分发。
//  参考 Sony Camera Remote Command 示例中的 PTPIPConnection 行为。
//

import Foundation
import Network

// MARK: - 错误与结果

enum PTPIPError: LocalizedError {
    case connectTimeout
    case connectFailed(String)
    case connectionClosed(String)
    case sendFailed(String)
    case timeout
    case protocolError(String)
    case notConnected

    var errorDescription: String? {
        switch self {
        case .connectTimeout: return "连接超时"
        case .connectFailed(let m): return "连接失败：\(m)"
        case .connectionClosed(let m): return "连接已断开：\(m)"
        case .sendFailed(let m): return "发送失败：\(m)"
        case .timeout: return "操作超时"
        case .protocolError(let m): return "协议错误：\(m)"
        case .notConnected: return "尚未连接相机"
        }
    }
}

struct PTPIPResult {
    let responseCode: UInt16
    let params: [UInt32]
    let data: Data?

    var isOK: Bool { responseCode == PTPResponse.ok.rawValue }
    var responseLabel: String { PTPResponse.describe(responseCode) }
}

// MARK: - PTP/IP 连接

final class PTPIPConnection {

    // 所有回调（onLog / onEvent / onDisconnect / 操作 completion）都在 `queue` 上调用。
    var onLog: ((String) -> Void)?
    var onEvent: ((PTPEvent) -> Void)?
    var onDisconnect: ((String) -> Void)?

    let queue = DispatchQueue(label: "com.alpharemote.ptpip")
    private let host: String
    private let port: UInt16

    private enum Phase {
        case idle
        case connectingCommand
        case waitingCommandAck
        case connectingEvent
        case waitingEventAck
        case ready
        case closing
    }

    private enum PacketType: UInt32 {
        case initCommandRequest = 1
        case initCommandAck = 2
        case initEventRequest = 3
        case initEventAck = 4
        case initFail = 5
        case operationRequest = 6
        case operationResponse = 7
        case event = 8
        case startData = 9
        case data = 10
        case cancel = 11
        case endData = 12
    }

    private struct PendingOperation {
        let opCode: UInt16
        let transactionID: UInt32
        let completion: (Result<PTPIPResult, PTPIPError>) -> Void
        var inData = Data()
        var expectedTotal: UInt64 = 0
        var timeoutItem: DispatchWorkItem?
    }

    private struct QueuedOperation {
        let opCode: UInt16
        let params: [UInt32]
        let outData: Data?
        let timeout: TimeInterval
        let completion: (Result<PTPIPResult, PTPIPError>) -> Void
    }

    private var phase: Phase = .idle
    private var commandConnection: NWConnection?
    private var eventConnection: NWConnection?
    private var commandBuffer = Data()
    private var eventBuffer = Data()
    private var handshakeTimer: DispatchWorkItem?
    private var connectCompletion: ((Result<Void, PTPIPError>) -> Void)?
    private var connectionNumber: UInt32 = 0
    private var nextTransactionID: UInt32 = 1
    private var pending: PendingOperation?
    private var opQueue: [QueuedOperation] = []

    init(host: String, port: UInt16 = 15740) {
        self.host = host
        self.port = port
    }

    var isReady: Bool { queue.sync { phase == .ready } }

    // MARK: 连接

    /// 建立 TCP 命令通道 → Init_Command → 事件通道 → Init_Event。完成后进入 ready（尚未 OpenSession）。
    func connect(timeout: TimeInterval = 8, completion: @escaping (Result<Void, PTPIPError>) -> Void) {
        queue.async {
            guard self.phase == .idle || self.phase == .closing else {
                completion(.failure(.protocolError("连接流程已在进行中")))
                return
            }
            self.log("PTP/IP 连接 \(self.host):\(self.port)")
            self.connectCompletion = completion
            self.phase = .connectingCommand
            self.openCommandConnection()

            self.handshakeTimer?.cancel()
            let item = DispatchWorkItem { [weak self] in
                guard let self else { return }
                guard self.phase != .ready && self.phase != .idle && self.phase != .closing else { return }
                self.log("PTP/IP 握手超时")
                self.connectCompletion?(.failure(.connectTimeout))
                self.connectCompletion = nil
                self.teardown()
            }
            self.handshakeTimer = item
            self.queue.asyncAfter(deadline: .now() + timeout, execute: item)
        }
    }

    /// 主动断开：若已就绪则先发 CloseSession，再关闭两条连接。
    func disconnect(completion: (() -> Void)? = nil) {
        queue.async {
            self.handshakeTimer?.cancel()
            self.handshakeTimer = nil
            guard self.phase == .ready else {
                self.teardown()
                completion?()
                return
            }
            self.phase = .closing
            // 不等队列，直接发 CloseSession
            self.pending = nil
            self.opQueue.removeAll()
            let txid = self.nextTransactionID
            self.nextTransactionID += 1
            self.pending = PendingOperation(opCode: PTPOp.closeSession.rawValue, transactionID: txid) { _ in }
            self.scheduleTimeout(transactionID: txid, seconds: 1.2)
            let request = self.makeOperationRequest(opCode: PTPOp.closeSession.rawValue, transactionID: txid, params: [], hasOutData: false)
            self.commandConnection?.send(content: request, completion: .contentProcessed { _ in })
            self.queue.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                self?.teardown()
                completion?()
            }
        }
    }

    // MARK: 操作

    func send(opCode: UInt16,
              params: [UInt32] = [],
              outData: Data? = nil,
              timeout: TimeInterval = 6,
              completion: @escaping (Result<PTPIPResult, PTPIPError>) -> Void) {
        queue.async {
            guard self.phase == .ready else {
                completion(.failure(.notConnected))
                return
            }
            let op = QueuedOperation(opCode: opCode, params: params, outData: outData, timeout: timeout, completion: completion)
            if self.pending == nil {
                self.startOperation(op)
            } else {
                self.opQueue.append(op)
            }
        }
    }

    /// 仅用于协议测试：阻塞式发送（不要在 queue 上调用）。
    func sendSync(opCode: UInt16, params: [UInt32] = [], outData: Data? = nil, timeout: TimeInterval = 10) throws -> PTPIPResult {
        let semaphore = DispatchSemaphore(value: 0)
        final class Box { var value: Result<PTPIPResult, PTPIPError>? }
        let box = Box()
        send(opCode: opCode, params: params, outData: outData, timeout: timeout) { result in
            box.value = result
            semaphore.signal()
        }
        if semaphore.wait(timeout: .now() + timeout + 6) == .timedOut {
            throw PTPIPError.timeout
        }
        guard let value = box.value else { throw PTPIPError.timeout }
        return try value.get()
    }

    // MARK: 底层连接

    private func openCommandConnection() {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            failHandshake(.connectFailed("端口无效"))
            return
        }
        let connection = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp)
        commandConnection = connection
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            self.queue.async {
                guard self.commandConnection === connection else { return }
                switch state {
                case .ready:
                    guard self.phase == .connectingCommand else { return }
                    self.phase = .waitingCommandAck
                    self.log("命令通道已连接，发送 Init_Command")
                    self.receiveCommand()
                    let data = self.makeInitCommandRequest()
                    connection.send(content: data, completion: .contentProcessed { [weak self] error in
                        guard let self else { return }
                        self.queue.async {
                            if let error {
                                self.failHandshake(.connectFailed(error.localizedDescription))
                            }
                        }
                    })
                case .failed(let error):
                    if self.phase == .closing || self.phase == .idle { return }
                    if self.phase == .connectingCommand || self.phase == .waitingCommandAck {
                        self.failHandshake(.connectFailed(error.localizedDescription))
                    } else {
                        self.handleChannelClosed("命令通道错误：\(error.localizedDescription)")
                    }
                case .waiting(let error):
                    self.log("命令通道等待中：\(error.localizedDescription)")
                default:
                    break
                }
            }
        }
        connection.start(queue: queue)
    }

    private func openEventConnection() {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            failHandshake(.connectFailed("端口无效"))
            return
        }
        let connection = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp)
        eventConnection = connection
        phase = .connectingEvent
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            self.queue.async {
                guard self.eventConnection === connection else { return }
                switch state {
                case .ready:
                    guard self.phase == .connectingEvent else { return }
                    self.phase = .waitingEventAck
                    self.log("事件通道已连接，发送 Init_Event")
                    self.receiveEvent()
                    let data = self.makeInitEventRequest()
                    connection.send(content: data, completion: .contentProcessed { [weak self] error in
                        guard let self else { return }
                        self.queue.async {
                            if let error {
                                self.failHandshake(.connectFailed(error.localizedDescription))
                            }
                        }
                    })
                case .failed(let error):
                    if self.phase == .closing || self.phase == .idle { return }
                    if self.phase == .connectingEvent || self.phase == .waitingEventAck {
                        self.failHandshake(.connectFailed(error.localizedDescription))
                    } else {
                        self.handleChannelClosed("事件通道错误：\(error.localizedDescription)")
                    }
                default:
                    break
                }
            }
        }
        connection.start(queue: queue)
    }

    private func receiveCommand() {
        commandConnection?.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            self.queue.async {
                guard self.phase != .idle else { return }
                if let data, !data.isEmpty {
                    self.commandBuffer.append(data)
                    self.drainCommandBuffer()
                }
                if let error {
                    if self.phase == .ready {
                        self.handleChannelClosed("命令通道接收失败：\(error.localizedDescription)")
                    } else if self.phase != .closing {
                        self.failHandshake(.connectFailed(error.localizedDescription))
                    }
                    return
                }
                if isComplete {
                    if self.phase == .ready {
                        self.handleChannelClosed("命令通道被相机关闭")
                    } else if self.phase != .closing && self.phase != .idle {
                        self.failHandshake(.connectFailed("命令通道被关闭"))
                    }
                    return
                }
                if self.phase != .idle && self.phase != .closing {
                    self.receiveCommand()
                }
            }
        }
    }

    private func receiveEvent() {
        eventConnection?.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            self.queue.async {
                guard self.phase != .idle else { return }
                if let data, !data.isEmpty {
                    self.eventBuffer.append(data)
                    self.drainEventBuffer()
                }
                if error != nil || isComplete {
                    if self.phase == .ready {
                        self.handleChannelClosed("事件通道已关闭")
                    } else if self.phase != .closing && self.phase != .idle {
                        self.failHandshake(.connectFailed("事件通道被关闭"))
                    }
                    return
                }
                if self.phase != .idle && self.phase != .closing {
                    self.receiveEvent()
                }
            }
        }
    }

    // MARK: 收包与派发

    private func popPacket(from buffer: inout Data) -> Data? {
        guard buffer.count >= 8 else { return nil }
        let length = Int(buffer.leU32(0))
        guard length >= 8, length <= 64 * 1024 * 1024 else {
            // 数据错乱，无法恢复
            let garbage = buffer.prefix(32)
            log("PTP/IP 收到非法包长度 \(length)，丢弃缓冲 \(garbage.count) 字节")
            buffer.removeAll()
            return nil
        }
        guard buffer.count >= length else { return nil }
        let start = buffer.startIndex
        let packet = buffer.subdata(in: start..<(start + length))
        buffer.removeSubrange(start..<(start + length))
        return packet
    }

    private func drainCommandBuffer() {
        while let packet = popPacket(from: &commandBuffer) {
            handleCommandPacket(packet)
        }
    }

    private func drainEventBuffer() {
        while let packet = popPacket(from: &eventBuffer) {
            handleEventPacket(packet)
        }
    }

    private func handleCommandPacket(_ packet: Data) {
        let rawType = packet.leU32(4)
        guard let type = PacketType(rawValue: rawType) else {
            log("未知 PTP/IP 包类型 \(rawType)")
            return
        }
        switch type {
        case .initCommandAck:
            guard packet.count >= 12 else {
                failHandshake(.protocolError("Init_Command_Ack 过短"))
                return
            }
            connectionNumber = packet.leU32(8)
            log("收到 Init_Command_Ack，连接号 \(connectionNumber)")
            openEventConnection()

        case .initFail:
            failHandshake(.connectFailed("相机返回 Init_Fail（可能已达最大连接数或正忙）"))

        case .operationResponse:
            handleOperationResponse(packet)

        case .startData:
            guard packet.count >= 20 else { return }
            let txid = packet.leU32(8)
            guard var p = pending, p.transactionID == txid else { return }
            p.inData.removeAll(keepingCapacity: true)
            p.expectedTotal = packet.leU64(12)
            pending = p
            log("数据阶段开始，预期 \(p.expectedTotal) 字节 (0x\(hex16(p.opCode)))")

        case .data, .endData:
            guard packet.count >= 12 else { return }
            let txid = packet.leU32(8)
            guard var p = pending, p.transactionID == txid else { return }
            if packet.count > 12 {
                p.inData.append(packet.subdata(in: 12..<packet.count))
            }
            pending = p

        case .event:
            handleEventPacket(packet)

        case .cancel:
            break

        default:
            break
        }
    }

    private func handleOperationResponse(_ packet: Data) {
        guard packet.count >= 14 else {
            finishPending(.failure(.protocolError("Operation_Response 过短")))
            return
        }
        let responseCode = packet.leU16(8)
        let txid = packet.leU32(10)
        var params: [UInt32] = []
        var off = 14
        while off + 4 <= packet.count {
            params.append(packet.leU32(off))
            off += 4
        }
        guard let p = pending, p.transactionID == txid else {
            log("忽略过期响应 txid=\(txid) \(PTPResponse.describe(responseCode))")
            return
        }
        let result = PTPIPResult(responseCode: responseCode, params: params, data: p.inData.isEmpty ? nil : p.inData)
        finishPending(.success(result))
    }

    private func handleEventPacket(_ packet: Data) {
        guard packet.count >= 8 else { return }
        let rawType = packet.leU32(4)
        guard let type = PacketType(rawValue: rawType) else { return }
        switch type {
        case .initEventAck:
            guard phase == .waitingEventAck || phase == .connectingEvent else { return }
            handshakeTimer?.cancel()
            handshakeTimer = nil
            phase = .ready
            log("PTP/IP 握手完成（命令通道 + 事件通道就绪）")
            let completion = connectCompletion
            connectCompletion = nil
            completion?(.success(()))

        case .event:
            guard packet.count >= 14 else { return }
            let code = packet.leU16(8)
            let txid = packet.leU32(10)
            var params: [UInt32] = []
            var off = 14
            while off + 4 <= packet.count {
                params.append(packet.leU32(off))
                off += 4
            }
            onEvent?(PTPEvent(code: code, transactionID: txid, params: params))

        case .initFail:
            failHandshake(.connectFailed("事件通道返回 Init_Fail"))

        default:
            break
        }
    }

    // MARK: 操作生命周期

    private func startOperation(_ op: QueuedOperation) {
        guard phase == .ready, let connection = commandConnection else {
            op.completion(.failure(.notConnected))
            return
        }
        let txid = nextTransactionID
        nextTransactionID &+= 1
        if nextTransactionID == 0 { nextTransactionID = 1 }
        pending = PendingOperation(opCode: op.opCode, transactionID: txid, completion: op.completion)
        scheduleTimeout(transactionID: txid, seconds: op.timeout)

        let request = makeOperationRequest(opCode: op.opCode, transactionID: txid, params: op.params, hasOutData: op.outData != nil)
        connection.send(content: request, completion: .contentProcessed { [weak self] error in
            guard let self else { return }
            self.queue.async {
                guard let error else {
                    if let outData = op.outData {
                        self.sendOutData(outData, transactionID: txid)
                    }
                    return
                }
                if self.pending?.transactionID == txid {
                    self.finishPending(.failure(.sendFailed(error.localizedDescription)))
                }
            }
        })
    }

    private func startNextOperation() {
        guard phase == .ready, pending == nil, !opQueue.isEmpty else { return }
        let next = opQueue.removeFirst()
        startOperation(next)
    }

    private func scheduleTimeout(transactionID: UInt32, seconds: TimeInterval) {
        pending?.timeoutItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            guard let p = self.pending, p.transactionID == transactionID else { return }
            self.log("操作超时：0x\(hex16(p.opCode)) txid=\(transactionID)")
            self.finishPending(.failure(.timeout))
        }
        pending?.timeoutItem = item
        queue.asyncAfter(deadline: .now() + seconds, execute: item)
    }

    private func finishPending(_ result: Result<PTPIPResult, PTPIPError>) {
        guard let p = pending else { return }
        p.timeoutItem?.cancel()
        pending = nil
        p.completion(result)
        startNextOperation()
    }

    private func sendOutData(_ outData: Data, transactionID: UInt32) {
        guard let connection = commandConnection else { return }
        var start = Data()
        start.appendLE(UInt32(20))
        start.appendLE(PacketType.startData.rawValue)
        start.appendLE(transactionID)
        start.appendLE(UInt64(outData.count))

        var end = Data()
        end.appendLE(UInt32(12 + outData.count))
        end.appendLE(PacketType.endData.rawValue)
        end.appendLE(transactionID)
        end.append(outData)

        connection.send(content: start, completion: .contentProcessed { [weak self] error in
            guard let self else { return }
            self.queue.async {
                if let error {
                    if self.pending?.transactionID == transactionID {
                        self.finishPending(.failure(.sendFailed(error.localizedDescription)))
                    }
                    return
                }
                connection.send(content: end, completion: .contentProcessed { [weak self] error in
                    guard let self else { return }
                    self.queue.async {
                        if let error, self.pending?.transactionID == transactionID {
                            self.finishPending(.failure(.sendFailed(error.localizedDescription)))
                        }
                    }
                })
            }
        })
    }

    // MARK: 失败处理

    private func failHandshake(_ error: PTPIPError) {
        guard phase != .idle && phase != .closing else { return }
        log("握手失败：\(error.localizedDescription)")
        handshakeTimer?.cancel()
        handshakeTimer = nil
        let completion = connectCompletion
        connectCompletion = nil
        teardown()
        completion?(.failure(error))
    }

    private func handleChannelClosed(_ message: String) {
        guard phase == .ready else { return }
        log(message)
        teardown()
        onDisconnect?(message)
    }

    private func teardown() {
        phase = .idle
        handshakeTimer?.cancel()
        handshakeTimer = nil
        connectCompletion = nil
        commandConnection?.stateUpdateHandler = nil
        eventConnection?.stateUpdateHandler = nil
        commandConnection?.cancel()
        eventConnection?.cancel()
        commandConnection = nil
        eventConnection = nil
        commandBuffer.removeAll()
        eventBuffer.removeAll()
        connectionNumber = 0
        pending?.timeoutItem?.cancel()
        if let p = pending {
            pending = nil
            p.completion(.failure(.connectionClosed("连接已关闭")))
        }
        let queued = opQueue
        opQueue.removeAll()
        for op in queued {
            op.completion(.failure(.connectionClosed("连接已关闭")))
        }
    }

    // MARK: 组包

    private func makeInitCommandRequest() -> Data {
        let name = "AlphaRemote"
        let nameBytes = utf16NullTerminated(name)
        var data = Data()
        data.appendLE(UInt32(8 + 16 + nameBytes.count + 4))
        data.appendLE(PacketType.initCommandRequest.rawValue)
        var uuid = UUID().uuid
        withUnsafeBytes(of: &uuid) { data.append(contentsOf: $0) }
        data.append(nameBytes)
        data.appendLE(UInt32(0x00010000)) // PTP-IP 版本 1.0
        return data
    }

    private func makeInitEventRequest() -> Data {
        var data = Data()
        data.appendLE(UInt32(12))
        data.appendLE(PacketType.initEventRequest.rawValue)
        data.appendLE(connectionNumber)
        return data
    }

    private func makeOperationRequest(opCode: UInt16, transactionID: UInt32, params: [UInt32], hasOutData: Bool) -> Data {
        var data = Data()
        data.appendLE(UInt32(18 + params.count * 4))
        data.appendLE(PacketType.operationRequest.rawValue)
        data.appendLE(UInt32(hasOutData ? 2 : 1)) // 1 = 无数据阶段, 2 = 有发送数据阶段
        data.appendLE(opCode)
        data.appendLE(transactionID)
        for p in params { data.appendLE(p) }
        return data
    }

    private func utf16NullTerminated(_ text: String) -> Data {
        var data = Data()
        for unit in text.utf16 { data.appendLE(unit) }
        data.appendLE(UInt16(0))
        return data
    }

    private func log(_ message: String) {
        onLog?(message)
    }
}