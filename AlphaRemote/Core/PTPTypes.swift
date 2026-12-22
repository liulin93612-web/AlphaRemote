//
//  PTPTypes.swift
//  AlphaRemote
//
//  PTP / PTP-IP 基础常量与字节工具。
//  协议依据：ISO 15740 (PTP) + PTP-IP 以及 Sony Camera Remote Command（PTP 扩展）。
//

import Foundation

// MARK: - PTP 操作码

enum PTPOp: UInt16 {
    case getDeviceInfo = 0x1001
    case openSession = 0x1002
    case closeSession = 0x1003
    case getStorageIDs = 0x1004
    case getStorageInfo = 0x1005
    case getNumObjects = 0x1006
    case getObjectHandles = 0x1007
    case getObjectInfo = 0x1008
    case getObject = 0x1009
    case getThumb = 0x100A
    case getPartialObject = 0x101B

    // Sony SDIO 扩展
    case sdioConnect = 0x9201
    case sdioGetExtDeviceInfo = 0x9202
    case sdioSetExtDevicePropValue = 0x9205
    case sdioControlDevice = 0x9207
    case sdioGetAllExtDevicePropInfo = 0x9209
}

// MARK: - PTP 响应码

enum PTPResponse: UInt16 {
    case ok = 0x2001
    case generalError = 0x2002
    case sessionNotOpen = 0x2003
    case invalidTransactionID = 0x2004
    case operationNotSupported = 0x2005
    case parameterNotSupported = 0x2006
    case incompleteTransfer = 0x2007
    case invalidStorageID = 0x2008
    case invalidObjectHandle = 0x2009
    case devicePropNotSupported = 0x200A
    case invalidObjectFormatCode = 0x200B
    case storeNotAvailable = 0x200C
    case objectWriteProtected = 0x200D
    case storeReadOnly = 0x200E
    case accessDenied = 0x200F
    case noThumbnailPresent = 0x2010
    case selfTestFailed = 0x2011
    case storeNotOpened = 0x2013
    case deviceBusy = 0x2019
    case invalidParentObject = 0x201A
    case invalidDevicePropFormat = 0x201C
    case invalidParameter = 0x201D
    case sessionAlreadyOpened = 0x201E
    case transactionCancelled = 0x201F
    case specOfDestinationUnsupported = 0x2020

    var label: String {
        switch self {
        case .ok: return "OK"
        case .generalError: return "GeneralError"
        case .sessionNotOpen: return "SessionNotOpen"
        case .invalidTransactionID: return "InvalidTransactionID"
        case .operationNotSupported: return "OperationNotSupported"
        case .parameterNotSupported: return "ParameterNotSupported"
        case .incompleteTransfer: return "IncompleteTransfer"
        case .invalidStorageID: return "InvalidStorageID"
        case .invalidObjectHandle: return "InvalidObjectHandle"
        case .devicePropNotSupported: return "DevicePropNotSupported"
        case .invalidObjectFormatCode: return "InvalidObjectFormatCode"
        case .storeNotAvailable: return "StoreNotAvailable"
        case .objectWriteProtected: return "ObjectWriteProtected"
        case .storeReadOnly: return "StoreReadOnly"
        case .accessDenied: return "AccessDenied"
        case .noThumbnailPresent: return "NoThumbnailPresent"
        case .selfTestFailed: return "SelfTestFailed"
        case .storeNotOpened: return "StoreNotOpened"
        case .deviceBusy: return "DeviceBusy"
        case .invalidParentObject: return "InvalidParentObject"
        case .invalidDevicePropFormat: return "InvalidDevicePropFormat"
        case .invalidParameter: return "InvalidParameter/InvalidDevicePropValue"
        case .sessionAlreadyOpened: return "SessionAlreadyOpened"
        case .transactionCancelled: return "TransactionCancelled"
        case .specOfDestinationUnsupported: return "SpecOfDestinationUnsupported"
        }
    }

    static func describe(_ code: UInt16) -> String {
        if let r = PTPResponse(rawValue: code) {
            return "0x\(hex16(code)) \(r.label)"
        }
        return "0x\(hex16(code))"
    }
}

// MARK: - 事件码

enum PTPEventCode: UInt16 {
    case objectAdded = 0xC201
    case objectRemoved = 0xC202
    case devicePropChanged = 0xC203
    case dateTimeSettingResult = 0xC205
    case capturedEvent = 0xC206
    case contentsTransferEvent = 0xC20D
    case displayListChanged = 0xC20F
    case storeAdded = 0xC211
    case afStatus = 0xC223

    var label: String {
        switch self {
        case .objectAdded: return "ObjectAdded"
        case .objectRemoved: return "ObjectRemoved"
        case .devicePropChanged: return "DevicePropChanged"
        case .dateTimeSettingResult: return "DateTimeSettingResult"
        case .capturedEvent: return "CapturedEvent"
        case .contentsTransferEvent: return "ContentsTransferEvent"
        case .displayListChanged: return "DisplayListChangedEvent"
        case .storeAdded: return "StoreAdded"
        case .afStatus: return "AFStatus"
        }
    }

    static func describe(_ code: UInt16) -> String {
        if let e = PTPEventCode(rawValue: code) {
            return "\(e.label)(0x\(hex16(code)))"
        }
        return "Event(0x\(hex16(code)))"
    }
}

/// PTP/IP 事件通道上收到的一条事件。
struct PTPEvent {
    let code: UInt16
    let transactionID: UInt32
    let params: [UInt32]
}

// MARK: - Sony 相机控制码（SDIO_ControlDevice 0x9207 的 param1）

enum PTPControlCode: UInt16 {
    case s1Button = 0xD2C1          // 半按快门（对焦）
    case s2Button = 0xD2C2          // 全按快门（释放）
    case aelButton = 0xD2C3         // AE 锁定
    case movieHold = 0xD2C8         // 录像（按住式）
    case felButton = 0xD2C9
    case zoomOperation = 0xD2DD
    case focusOperation = 0xD2EF
    case nearFar = 0xD2D1           // 手动对焦 -7…+7
    case setLiveViewEnable = 0xD313 // 实时取景开关
    case movieRecToggle = 0xF001    // 录像（切换式）
    case powerOff = 0xD301
    case powerOn = 0xD316
}

// MARK: - Sony 设备属性码（Device Property Code）

enum PTPPropCode {
    static let whiteBalance: UInt16 = 0x5005
    static let fNumber: UInt16 = 0x5007
    static let focusMode: UInt16 = 0x500A
    static let exposureMeteringMode: UInt16 = 0x500B
    static let flashMode: UInt16 = 0x500C
    static let exposureProgramMode: UInt16 = 0x500E
    static let exposureBiasCompensation: UInt16 = 0x5010
    static let stillCaptureMode: UInt16 = 0x5013
    static let shutterSpeed: UInt16 = 0xD20D
    static let shutterSpeedValue: UInt16 = 0xD016
    static let shutterSpeedCurrentValue: UInt16 = 0xD017
    static let iso: UInt16 = 0xD21E
    static let isoCurrent: UInt16 = 0xD023
    static let focusIndication: UInt16 = 0xD213
    static let objectInMemory: UInt16 = 0xD215
    static let liveViewStatus: UInt16 = 0xD221
    static let stillSaveDestination: UInt16 = 0xD222
    static let positionKeySetting: UInt16 = 0xD25A
    static let movieRecordingState: UInt16 = 0xD21D
    static let batteryLevel: UInt16 = 0xD20E
    static let batteryRemain: UInt16 = 0xD218
    static let liveViewImageQuality: UInt16 = 0xD26A
    static let liveViewArea: UInt16 = 0xD267
    static let focusArea: UInt16 = 0xD22C
    static let manualFocusStep: UInt16 = 0xD2D7
    static let usbPowerSupply: UInt16 = 0xD150
}

// MARK: - 虚拟对象句柄

enum PTPVirtualHandle {
    static let liveView: UInt32 = 0xFFFFC002   // GetObject 返回实时取景 JPEG
    static let capturedImage: UInt32 = 0xFFFFC001 // 最近一次拍摄的照片
}

// MARK: - 字节读取工具

struct ByteReader {
    let data: Data
    private(set) var offset: Int = 0

    init(_ data: Data) { self.data = data }

    var remaining: Int { data.count - offset }
    var isAtEnd: Bool { offset >= data.count }

    mutating func readU8() -> UInt8? {
        guard remaining >= 1 else { return nil }
        let v = data[data.startIndex + offset]
        offset += 1
        return v
    }

    mutating func readU16() -> UInt16? {
        guard remaining >= 2 else { return nil }
        let v = data.leU16(offset)
        offset += 2
        return v
    }

    mutating func readU32() -> UInt32? {
        guard remaining >= 4 else { return nil }
        let v = data.leU32(offset)
        offset += 4
        return v
    }

    mutating func readU64() -> UInt64? {
        guard remaining >= 8 else { return nil }
        let v = data.leU64(offset)
        offset += 8
        return v
    }

    mutating func skip(_ n: Int) {
        offset = min(offset + n, data.count)
    }

    /// 读取 PTP 字符串（首字节为 UTF-16 码元数，含结尾 NUL）。
    mutating func readPTPString() -> String {
        guard let count = readU8() else { return "" }
        if count == 0 { return "" }
        let byteCount = Int(count) * 2
        guard remaining >= byteCount else {
            let rest = Data(data[(data.startIndex + offset)...])
            offset = data.count
            return String(data: rest, encoding: .utf16LittleEndian)?.trimmingCharacters(in: CharacterSet(charactersIn: "\0")) ?? ""
        }
        let start = data.startIndex + offset
        let slice = data[start..<(start + byteCount)]
        offset += byteCount
        var units: [UInt16] = []
        units.reserveCapacity(Int(count))
        var i = slice.startIndex
        while i + 1 < slice.endIndex {
            let u = UInt16(slice[i]) | (UInt16(slice[i + 1]) << 8)
            if u != 0 { units.append(u) }
            i += 2
        }
        return String(decoding: units, as: UTF16.self)
    }
}

// MARK: - Data 小端读写

extension Data {
    func leU16(_ offset: Int) -> UInt16 {
        guard offset >= 0, offset + 2 <= count else { return 0 }
        let s = startIndex + offset
        return UInt16(self[s]) | (UInt16(self[s + 1]) << 8)
    }

    func leU32(_ offset: Int) -> UInt32 {
        guard offset >= 0, offset + 4 <= count else { return 0 }
        let s = startIndex + offset
        return UInt32(self[s])
            | (UInt32(self[s + 1]) << 8)
            | (UInt32(self[s + 2]) << 16)
            | (UInt32(self[s + 3]) << 24)
    }

    func leU64(_ offset: Int) -> UInt64 {
        guard offset >= 0, offset + 8 <= count else { return 0 }
        let lo = UInt64(leU32(offset))
        let hi = UInt64(leU32(offset + 4))
        return lo | (hi << 32)
    }

    mutating func appendLE(_ v: UInt16) {
        var x = v.littleEndian
        Swift.withUnsafeBytes(of: &x) { append(contentsOf: $0) }
    }

    mutating func appendLE(_ v: UInt32) {
        var x = v.littleEndian
        Swift.withUnsafeBytes(of: &x) { append(contentsOf: $0) }
    }

    mutating func appendLE(_ v: UInt64) {
        var x = v.littleEndian
        Swift.withUnsafeBytes(of: &x) { append(contentsOf: $0) }
    }

    /// 以 UTF-16LE 追加一个带结尾 NUL 的 PTP 字符串。
    mutating func appendPTPString(_ text: String) {
        let units = Array(text.utf16)
        guard units.count + 1 <= 255 else { return }
        append(UInt8(units.count + 1))
        for u in units { appendLE(u) }
        appendLE(UInt16(0))
    }

    /// 从原始负载中提取第一段完整 JPEG（SOI…EOI）；如果没有 EOI 则取到末尾。
    func extractJPEG() -> Data? {
        let soi: [UInt8] = [0xFF, 0xD8, 0xFF]
        guard let startRange = self.range(of: Data(soi)) else { return nil }
        let tail = self[startRange.lowerBound...]
        let eoi: [UInt8] = [0xFF, 0xD9]
        if let endRange = tail.range(of: Data(eoi), options: .backwards) {
            return Data(tail[tail.startIndex..<endRange.upperBound])
        }
        return Data(tail)
    }
}

// MARK: - 十六进制辅助

func hex16(_ v: UInt16) -> String { String(format: "%04X", v) }
func hex32(_ v: UInt32) -> String { String(format: "%08X", v) }