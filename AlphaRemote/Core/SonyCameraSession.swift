//
//  SonyCameraSession.swift
//  AlphaRemote
//
//  Sony 相机 PTP/IP 会话：连接握手 → OpenSession → Sony 认证（SDIO_Connect 三阶段）
//  → 读取设备信息与全部扩展属性 → 遥控参数 / 控制（快门、录像、对焦）
//  → 实时取景 → 拍摄并取回照片 → 浏览相机存储卡并下载。
//
//  所有公开方法要么是阻塞式的（设计为在后台串行队列调用），要么自带完成回调。
//

import Foundation

// MARK: - 错误

enum SonyError: LocalizedError {
    case ptp(PTPIPError)
    case notConnected
    case commandFailed(op: String, code: UInt16)
    case invalidResponse(String)
    case busy(String)
    case unsupported(String)

    var errorDescription: String? {
        switch self {
        case .ptp(let e): return e.localizedDescription
        case .notConnected: return "尚未连接相机"
        case .commandFailed(let op, let code): return "\(op) 失败：\(PTPResponse.describe(code))"
        case .invalidResponse(let m): return "响应异常：\(m)"
        case .busy(let m): return m
        case .unsupported(let m): return m
        }
    }
}

// MARK: - 相机信息

struct SonyCameraInfo {
    let host: String
    let model: String
    let deviceVersion: String
    let serialNumber: String
    let capabilities: SonyCapabilities?
}

struct CaptureOutcome {
    let imageData: Data?
}

// MARK: - 会话

final class SonyCameraSession {

    var onLog: ((String) -> Void)?
    /// 在连接内部队列上回调（非主线程）。
    var onEvent: ((PTPEvent) -> Void)?
    var onDisconnect: ((String) -> Void)?

    let host: String
    private let conn: PTPIPConnection
    /// 连接握手、认证等一次性流程使用的串行队列。
    private let setupQueue = DispatchQueue(label: "com.alpharemote.sony.setup")

    private enum ParamStyle { case auto, twoParams, oneParam }
    private var controlStyle: ParamStyle = .auto
    private var setPropStyle: ParamStyle = .auto
    private var workingPropParams: [UInt32]?

    private let cacheLock = NSLock()
    private var propCache: [UInt16: SonyProperty] = [:]
    private var _capabilities: SonyCapabilities?

    private var capturing = false

    init(host: String, port: UInt16 = 15740) {
        self.host = host
        self.conn = PTPIPConnection(host: host, port: port)
        self.conn.onLog = { [weak self] line in self?.log(line) }
        self.conn.onEvent = { [weak self] event in self?.onEvent?(event) }
        self.conn.onDisconnect = { [weak self] reason in self?.onDisconnect?(reason) }
    }

    var capabilities: SonyCapabilities? {
        cacheLock.lock(); defer { cacheLock.unlock() }
        return _capabilities
    }

    // MARK: 连接

    func connect(timeout: TimeInterval = 8, completion: @escaping (Result<SonyCameraInfo, Error>) -> Void) {
        conn.connect(timeout: timeout) { [weak self] result in
            guard let self else { return }
            switch result {
            case .failure(let error):
                completion(.failure(SonyError.ptp(error)))
            case .success:
                self.setupQueue.async {
                    do {
                        let info = try self.handshakeSequence()
                        completion(.success(info))
                    } catch {
                        self.log("连接流程失败：\(error.localizedDescription)")
                        self.conn.disconnect()
                        completion(.failure(error))
                    }
                }
            }
        }
    }

    func disconnect() {
        conn.disconnect()
    }

    private func handshakeSequence() throws -> SonyCameraInfo {
        log("PTP/IP 握手成功，发送 OpenSession")
        let open = try rawSend(.openSession, params: [1], timeout: 8)
        if !open.isOK && open.responseCode != PTPResponse.sessionAlreadyOpened.rawValue {
            throw SonyError.commandFailed(op: "OpenSession", code: open.responseCode)
        }
        let caps = try authenticate()
        cacheLock.lock(); _capabilities = caps; cacheLock.unlock()

        let info = fetchDeviceInfo()
        if let info {
            log("相机：\(info.displayName) 固件 \(info.deviceVersion) 序列号 \(info.serialNumber)")
        }

        do {
            _ = try refreshProperties()
            log("已读取 \(snapshotProperties().count) 个相机属性")
        } catch {
            log("读取属性失败（继续）：\(error.localizedDescription)")
        }
        applyInitialSettings()

        return SonyCameraInfo(host: host,
                              model: info?.displayName ?? "Sony Camera",
                              deviceVersion: info?.deviceVersion ?? "",
                              serialNumber: info?.serialNumber ?? "",
                              capabilities: caps)
    }

    /// Sony 认证：SDIO_Connect 阶段 1 → 2 → 扩展信息 → 3。
    private func authenticate() throws -> SonyCapabilities? {
        _ = try sendOK(.sdioConnect, params: [1, 0, 0], timeout: 8, label: "SDIO_Connect(1)")
        _ = try sendOK(.sdioConnect, params: [2, 0, 0], timeout: 8, label: "SDIO_Connect(2)")

        var caps: SonyCapabilities?

        // 方式 A（Sony 官方示例，PTP2 风格）：[0x012C, 1] 返回属性码 / 控制码能力列表
        if let r = try? rawSend(.sdioGetExtDeviceInfo, params: [0x012C, 1], timeout: 5), r.isOK,
           let d = r.data, let parsed = SonyCapabilities.parse(d),
           !(parsed.propertyCodes.isEmpty && parsed.controlCodes.isEmpty) {
            caps = parsed
            log("扩展设备信息：\(parsed.propertyCodes.count) 个属性码，\(parsed.controlCodes.count) 个控制码")
        } else {
            // 方式 B（PTP3 / 新机型）：[0x00C8] 返回协议版本，需要时重试
            for attempt in 0..<6 {
                if let r = try? rawSend(.sdioGetExtDeviceInfo, params: [0x00C8], timeout: 5),
                   r.isOK, let d = r.data, d.count >= 2 {
                    log("PTP 协议版本 0x\(hex16(d.leU16(0)))（第 \(attempt + 1) 次请求）")
                    break
                }
                Thread.sleep(forTimeInterval: 0.15)
            }
        }

        _ = try sendOK(.sdioConnect, params: [3, 0, 0], timeout: 8, label: "SDIO_Connect(3)")
        log("Sony 认证完成")
        return caps
    }

    private func fetchDeviceInfo() -> PTPDeviceInfo? {
        guard let r = try? rawSend(.getDeviceInfo, timeout: 6), r.isOK, let d = r.data else { return nil }
        return PTPDeviceInfo.parse(d)
    }

    /// 连接后把相机切到 PC 遥控位置键（若支持）。失败不影响使用。
    private func applyInitialSettings() {
        let snap = snapshotProperties()
        if let p = snap[PTPPropCode.positionKeySetting], p.isWritable, p.current.intValue != 1 {
            do {
                try setProperty(code: PTPPropCode.positionKeySetting, value: 1)
                log("已设置 Position Key Setting = PC 遥控")
                _ = try? refreshProperties()
            } catch {
                log("设置 PC 遥控开关失败（忽略）：\(error.localizedDescription)")
            }
        }
    }

    // MARK: 属性

    func snapshotProperties() -> [UInt16: SonyProperty] {
        cacheLock.lock(); defer { cacheLock.unlock() }
        return propCache
    }

    private func mergeProperties(_ parsed: [SonyProperty]) {
        guard !parsed.isEmpty else { return }
        cacheLock.lock()
        for p in parsed {
            if let old = propCache[p.code] {
                propCache[p.code] = old.merged(with: p)
            } else {
                propCache[p.code] = p
            }
        }
        cacheLock.unlock()
    }

    /// 读取全部扩展属性。首次会自动探测相机接受的参数形式。
    @discardableResult
    func refreshProperties() throws -> [UInt16: SonyProperty] {
        if let wp = workingPropParams {
            do {
                let r = try rawSend(.sdioGetAllExtDevicePropInfo, params: wp, timeout: 10)
                if r.isOK, let d = r.data, d.count >= 8 {
                    let parsed = SonyPropertyParser.parseAll(d)
                    mergeProperties(parsed)
                    return snapshotProperties()
                }
                workingPropParams = nil
            } catch let e as SonyError {
                if case .ptp = e { throw e }
                workingPropParams = nil
            }
        }

        var lastError: Error = SonyError.invalidResponse("获取相机属性失败")
        for params in [[0], [], [1]] as [[UInt32]] {
            let r = try rawSend(.sdioGetAllExtDevicePropInfo, params: params, timeout: 10)
            guard r.isOK, let d = r.data, d.count >= 8 else {
                lastError = SonyError.commandFailed(op: "GetAllExtDevicePropInfo\(params)", code: r.responseCode)
                continue
            }
            let parsed = SonyPropertyParser.parseAll(d)
            guard !parsed.isEmpty else {
                lastError = SonyError.invalidResponse("属性数据集为空")
                continue
            }
            workingPropParams = params
            mergeProperties(parsed)
            return snapshotProperties()
        }
        throw lastError
    }

    /// 写入一个属性值。
    func setProperty(code: UInt16, value: Int64) throws {
        guard let p = snapshotProperties()[code] else {
            throw SonyError.invalidResponse("未知属性 0x\(hex16(code))")
        }
        guard p.isWritable else {
            throw SonyError.commandFailed(op: p.name, code: PTPResponse.accessDenied.rawValue)
        }
        let out = PTPValue.encode(value, type: p.dataType)
        try sendStyled(.sdioSetExtDevicePropValue, code: code, outData: out, style: &setPropStyle)
    }

    /// 发送相机控制码（快门、对焦、录像等）。
    func control(_ code: UInt16, value: Int) throws {
        let out = PTPValue.encode(Int64(value), type: .uint16)
        try sendStyled(.sdioControlDevice, code: code, outData: out, style: &controlStyle)
    }

    /// 轮询某个属性直到满足条件（通过刷新全部属性实现，兼容性最好）。
    func waitForProperty(_ code: UInt16, timeout: TimeInterval, interval: TimeInterval = 0.2,
                         where predicate: (Int64) -> Bool) -> Int64? {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if let snap = try? refreshProperties(),
               let v = snap[code]?.current.intValue, predicate(v) {
                return v
            }
            Thread.sleep(forTimeInterval: interval)
        } while Date() < deadline
        return nil
    }

    // MARK: 遥控拍摄

    /// 半按（对焦）/ 松开。
    func halfPress(_ down: Bool) throws {
        try control(PTPControlCode.s1Button.rawValue, value: down ? 2 : 1)
    }

    /// 完整拍照流程：半按对焦 → 全按释放 → 等待写入完成 → 取回 JPEG。
    /// 阻塞式，请在后台队列调用。
    func captureStill(onStep: ((String) -> Void)? = nil) throws -> CaptureOutcome {
        if capturing { throw SonyError.busy("上一次拍摄尚未结束") }
        capturing = true
        defer { capturing = false }

        let snap = snapshotProperties()
        let focusMode = snap[PTPPropCode.focusMode]?.current.intValue ?? 2
        let manualFocus = (focusMode == 1)

        if manualFocus {
            onStep?("手动对焦：跳过半按")
            _ = try? control(PTPControlCode.s1Button.rawValue, value: 2)
        } else {
            onStep?("半按对焦…")
            do {
                try control(PTPControlCode.s1Button.rawValue, value: 2)
            } catch {
                log("半按快门失败（继续）：\(error.localizedDescription)")
            }
            let focused = waitForProperty(PTPPropCode.focusIndication, timeout: 3.5, interval: 0.18) { v in
                v == 2 || v == 6
            }
            log(focused != nil ? "对焦确认 (D213=\(focused!))" : "对焦确认超时，继续释放快门")
        }

        onStep?("释放快门…")
        try control(PTPControlCode.s2Button.rawValue, value: 2)
        usleep(60_000)
        try control(PTPControlCode.s2Button.rawValue, value: 1)
        _ = try? control(PTPControlCode.s1Button.rawValue, value: 1)

        onStep?("等待相机写入照片…")
        let ready = waitForProperty(PTPPropCode.objectInMemory, timeout: 7.0, interval: 0.25) { $0 >= 0x8000 }
        log(ready != nil ? "照片已就绪 (D215=0x\(hex16(UInt16(truncatingIfNeeded: ready!))))" : "等待 D215 就绪超时，仍尝试取回")

        onStep?("取回刚拍摄的照片…")
        usleep(120_000)
        do {
            if let d = try fetchCapturedImage() {
                return CaptureOutcome(imageData: d)
            }
        } catch {
            log("取回刚拍摄的照片失败：\(error.localizedDescription)")
        }
        return CaptureOutcome(imageData: nil)
    }

    /// 通过虚拟句柄 0xFFFFC001 取回最近一次拍摄的照片（JPEG）。
    func fetchCapturedImage() throws -> Data? {
        if let infoResp = try? rawSend(.getObjectInfo, params: [PTPVirtualHandle.capturedImage, 0], timeout: 4), !infoResp.isOK {
            log("GetObjectInfo(0xFFFFC001) 返回 \(infoResp.responseLabel)")
        }
        let r: PTPIPResult
        do {
            r = try rawSend(.getObject, params: [PTPVirtualHandle.capturedImage], timeout: 20)
        } catch {
            log("GetObject(0xFFFFC001) 传输失败：\(error.localizedDescription)")
            throw error
        }
        guard r.isOK, let d = r.data, !d.isEmpty else {
            if r.isOK { return nil }
            log("GetObject(0xFFFFC001) 返回 \(r.responseLabel)")
            throw SonyError.commandFailed(op: "GetObject(Captured)", code: r.responseCode)
        }
        log("GetObject(0xFFFFC001) 返回 \(d.count) 字节")
        if let jpeg = d.extractJPEG() { return jpeg }
        return d.count > 64 ? d : nil
    }

    /// 开始 / 停止录像（按下-释放一次切换按键）。
    func toggleMovieRecording() throws {
        let caps = capabilities
        let code: UInt16
        if caps == nil || caps!.supportsControl(PTPControlCode.movieRecToggle.rawValue) {
            code = PTPControlCode.movieRecToggle.rawValue
        } else if caps!.supportsControl(PTPControlCode.movieHold.rawValue) {
            code = PTPControlCode.movieHold.rawValue
        } else {
            throw SonyError.unsupported("当前相机未声明录像控制能力")
        }
        try control(code, value: 2)
        usleep(80_000)
        try control(code, value: 1)
    }

    // MARK: 实时取景

    /// 取一帧实时取景 JPEG。无帧（相机忙/未就绪）时返回 nil。
    func getLiveViewFrame() throws -> Data? {
        let r = try rawSend(.getObject, params: [PTPVirtualHandle.liveView], timeout: 4)
        guard r.isOK else {
            if r.responseCode == PTPResponse.deviceBusy.rawValue
                || r.responseCode == PTPResponse.accessDenied.rawValue
                || r.responseCode == PTPResponse.invalidObjectHandle.rawValue {
                return nil
            }
            throw SonyError.commandFailed(op: "GetObject(LiveView)", code: r.responseCode)
        }
        guard let d = r.data, !d.isEmpty else { return nil }
        if d.count >= 16 {
            let off = Int(d.leU32(0))
            let size = Int(d.leU32(4))
            if size > 0, off >= 0, off + size <= d.count {
                let start = d.startIndex + off
                let frame = d.subdata(in: start..<(start + size))
                if frame.count > 4, frame[frame.startIndex] == 0xFF, frame[frame.startIndex + 1] == 0xD8 {
                    return frame
                }
            }
        }
        if let jpeg = d.extractJPEG() { return jpeg }
        if d[0] == 0xFF && d[1] == 0xD8 { return d }
        return nil
    }

    // MARK: 相机存储卡内容

    func getStorageIDs() throws -> [UInt32] {
        let r = try sendOK(.getStorageIDs, timeout: 8)
        guard let d = r.data, d.count >= 4 else { throw SonyError.invalidResponse("GetStorageIDs 数据为空") }
        let n = Int(min(d.leU32(0), 32))
        var ids: [UInt32] = []
        for i in 0..<n where 4 + i * 4 + 4 <= d.count {
            let id = d.leU32(4 + i * 4)
            if id != 0 { ids.append(id) }
        }
        return ids
    }

    func getObjectHandles(storageID: UInt32) throws -> [UInt32] {
        let r = try rawSend(.getObjectHandles, params: [storageID, 0, 0], timeout: 12)
        guard r.isOK, let d = r.data, d.count >= 4 else {
            if r.isOK { return [] }
            throw SonyError.commandFailed(op: "GetObjectHandles", code: r.responseCode)
        }
        let n = Int(min(d.leU32(0), 20000))
        var out: [UInt32] = []
        out.reserveCapacity(n)
        for i in 0..<n where 4 + i * 4 + 4 <= d.count {
            let h = d.leU32(4 + i * 4)
            if h != 0 && h < 0xFFFFC000 { out.append(h) }
        }
        return out
    }

    func getObjectInfo(handle: UInt32) throws -> PTPObjectInfo? {
        let r = try rawSend(.getObjectInfo, params: [handle, 0], timeout: 10)
        guard r.isOK, let d = r.data else {
            if r.isOK { return nil }
            throw SonyError.commandFailed(op: "GetObjectInfo(\(handle))", code: r.responseCode)
        }
        return PTPObjectInfo.parse(handle: handle, data: d)
    }

    func getThumb(handle: UInt32) throws -> Data? {
        let r = try rawSend(.getThumb, params: [handle], timeout: 12)
        guard r.isOK, let d = r.data, !d.isEmpty else { return nil }
        return d.extractJPEG() ?? d
    }

    func getPartialObject(handle: UInt32, offset: UInt32, count: UInt32, timeout: TimeInterval = 25) throws -> Data? {
        let r = try rawSend(.getPartialObject, params: [handle, offset, count], timeout: timeout)
        guard r.isOK else {
            throw SonyError.commandFailed(op: "GetPartialObject", code: r.responseCode)
        }
        return r.data
    }

    func getObject(handle: UInt32, timeout: TimeInterval = 40) throws -> Data? {
        let r = try rawSend(.getObject, params: [handle], timeout: timeout)
        guard r.isOK else {
            throw SonyError.commandFailed(op: "GetObject", code: r.responseCode)
        }
        return r.data
    }

    /// 分块下载（GetPartialObject），无法分块时回退整对象下载（GetObject）。
    /// `expectedSize` 为 0 时按未知大小循环分块，直到相机返回短块或空块。
    func downloadObject(handle: UInt32, expectedSize: UInt32,
                        progress: ((Double) -> Void)? = nil,
                        isCancelled: (() -> Bool)? = nil) throws -> Data {
        let chunkSize: UInt32 = 4 * 1024 * 1024

        // 1) 分块下载
        var result = Data()
        if expectedSize > 0 {
            result.reserveCapacity(Int(min(expectedSize, 512 * 1024 * 1024)))
        }
        var offset: UInt32 = 0
        while true {
            if isCancelled?() == true { throw SonyError.busy("已取消") }
            let want: UInt32
            if expectedSize > 0 {
                if offset >= expectedSize { break }
                want = min(chunkSize, expectedSize - offset)
            } else {
                want = chunkSize
            }
            guard let c = try? getPartialObject(handle: handle, offset: offset, count: want, timeout: 30),
                  !c.isEmpty else { break }
            result.append(c)
            offset &+= UInt32(c.count)
            if expectedSize > 0 {
                progress?(min(1.0, Double(offset) / Double(expectedSize)))
            } else {
                progress?(-1)
            }
            if expectedSize == 0 && c.count < Int(want) { break }
        }
        if expectedSize > 0 && result.count >= Int(expectedSize) {
            progress?(1.0)
            return result
        }
        if expectedSize == 0 && !result.isEmpty {
            return result
        }

        // 2) 回退：整对象下载
        if result.isEmpty {
            progress?(-1)
            if let whole = try getObject(handle: handle, timeout: 90), !whole.isEmpty {
                progress?(1.0)
                return whole
            }
            throw SonyError.invalidResponse("下载失败：相机未返回数据")
        }
        return result
    }

    // MARK: 底层发送

    private static let fallbackResponseCodes: Set<UInt16> = [
        PTPResponse.parameterNotSupported.rawValue,
        PTPResponse.invalidParameter.rawValue,
        PTPResponse.generalError.rawValue,
        PTPResponse.operationNotSupported.rawValue,
        PTPResponse.invalidDevicePropFormat.rawValue,
    ]

    /// 0x9205 / 0x9207 的参数形式在不同固件上有 [code, 1] 与 [code] 两种，自动探测并记忆。
    private func sendStyled(_ op: PTPOp, code: UInt16, outData: Data, style: inout ParamStyle) throws {
        func attempt(_ two: Bool) throws -> PTPIPResult {
            let params: [UInt32] = two ? [UInt32(code), 1] : [UInt32(code)]
            return try rawSend(op, params: params, outData: outData, timeout: 6)
        }
        let name = opName(op) + "(0x\(hex16(code)))"
        switch style {
        case .twoParams:
            let r = try attempt(true)
            guard r.isOK else { throw SonyError.commandFailed(op: name, code: r.responseCode) }
        case .oneParam:
            let r = try attempt(false)
            guard r.isOK else { throw SonyError.commandFailed(op: name, code: r.responseCode) }
        case .auto:
            let r = try attempt(true)
            if r.isOK { style = .twoParams; return }
            if SonyCameraSession.fallbackResponseCodes.contains(r.responseCode) {
                let r2 = try attempt(false)
                if r2.isOK {
                    style = .oneParam
                    log("\(opName(op)) 切换为单参数形式")
                    return
                }
                throw SonyError.commandFailed(op: name, code: r2.responseCode)
            }
            throw SonyError.commandFailed(op: name, code: r.responseCode)
        }
    }

    private func rawSend(_ op: PTPOp, params: [UInt32] = [], outData: Data? = nil, timeout: TimeInterval = 6) throws -> PTPIPResult {
        final class Box { var value: Result<PTPIPResult, PTPIPError>? }
        let box = Box()
        let semaphore = DispatchSemaphore(value: 0)
        conn.send(opCode: op.rawValue, params: params, outData: outData, timeout: timeout) { result in
            box.value = result
            semaphore.signal()
        }
        if semaphore.wait(timeout: .now() + timeout + 6) == .timedOut {
            throw SonyError.ptp(.timeout)
        }
        guard let value = box.value else { throw SonyError.ptp(.timeout) }
        switch value {
        case .success(let r): return r
        case .failure(let e): throw SonyError.ptp(e)
        }
    }

    @discardableResult
    private func sendOK(_ op: PTPOp, params: [UInt32] = [], timeout: TimeInterval = 6, label: String? = nil) throws -> PTPIPResult {
        let r = try rawSend(op, params: params, timeout: timeout)
        guard r.isOK else {
            throw SonyError.commandFailed(op: label ?? opName(op), code: r.responseCode)
        }
        return r
    }

    private func opName(_ op: PTPOp) -> String {
        switch op {
        case .getDeviceInfo: return "GetDeviceInfo"
        case .openSession: return "OpenSession"
        case .closeSession: return "CloseSession"
        case .getStorageIDs: return "GetStorageIDs"
        case .getStorageInfo: return "GetStorageInfo"
        case .getNumObjects: return "GetNumObjects"
        case .getObjectHandles: return "GetObjectHandles"
        case .getObjectInfo: return "GetObjectInfo"
        case .getObject: return "GetObject"
        case .getThumb: return "GetThumb"
        case .getPartialObject: return "GetPartialObject"
        case .sdioConnect: return "SDIO_Connect"
        case .sdioGetExtDeviceInfo: return "SDIO_GetExtDeviceInfo"
        case .sdioSetExtDevicePropValue: return "SDIO_SetExtDevicePropValue"
        case .sdioControlDevice: return "SDIO_ControlDevice"
        case .sdioGetAllExtDevicePropInfo: return "SDIO_GetAllExtDevicePropInfo"
        }
    }

    private func log(_ message: String) {
        onLog?(message)
    }
}