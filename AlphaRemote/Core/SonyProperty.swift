//
//  SonyProperty.swift
//  AlphaRemote
//
//  Sony 扩展设备属性（SDIO_GetAllExtDevicePropInfo 0x9209）的数据集解析与展示。
//  数据集布局（小端）：
//    UInt64 元素个数
//    每条记录：
//      UInt16 属性码 | UInt16 数据类型 | UInt8 GetSet(0=只读,1=可写) | UInt8 IsEnabled(0=禁用,1=可用,2=仅显示)
//      默认值(按类型) | 当前值(按类型) | UInt8 表单类型(0=无,1=范围,2=枚举)
//        范围: 最小值, 最大值, 步长（均按类型）
//        枚举: UInt16 个数 + 值列表（可设置）; UInt16 个数 + 值列表（支持列表）
//

import Foundation

// MARK: - 数据类型

enum PTPDataType: UInt16 {
    case int8 = 0x0001
    case uint8 = 0x0002
    case int16 = 0x0003
    case uint16 = 0x0004
    case int32 = 0x0005
    case uint32 = 0x0006
    case int64 = 0x0007
    case uint64 = 0x0008
    case int128 = 0x0009
    case uint128 = 0x000A
    case string = 0xFFFF

    /// 兼容数组类型（0x4000 | 基础类型）等变体。
    init?(loose raw: UInt16) {
        if raw == 0xFFFF {
            self = .string
            return
        }
        let base = raw & 0x0FFF
        guard let t = PTPDataType(rawValue: base) else { return nil }
        self = t
    }

    var isInteger: Bool { self != .string && self != .int128 && self != .uint128 }

    var byteWidth: Int {
        switch self {
        case .int8, .uint8: return 1
        case .int16, .uint16: return 2
        case .int32, .uint32: return 4
        case .int64, .uint64: return 8
        case .int128, .uint128: return 16
        case .string: return 0
        }
    }
}

// MARK: - 值

enum PTPValue: Equatable, CustomStringConvertible {
    case int(Int64)
    case text(String)

    var intValue: Int64? {
        if case .int(let v) = self { return v }
        return nil
    }

    var description: String {
        switch self {
        case .int(let v): return String(v)
        case .text(let s): return s
        }
    }

    static func read(_ type: PTPDataType, from r: inout ByteReader) -> PTPValue? {
        switch type {
        case .int8:
            guard let v = r.readU8() else { return nil }
            return .int(Int64(Int8(bitPattern: v)))
        case .uint8:
            guard let v = r.readU8() else { return nil }
            return .int(Int64(v))
        case .int16:
            guard let v = r.readU16() else { return nil }
            return .int(Int64(Int16(bitPattern: v)))
        case .uint16:
            guard let v = r.readU16() else { return nil }
            return .int(Int64(v))
        case .int32:
            guard let v = r.readU32() else { return nil }
            return .int(Int64(Int32(bitPattern: v)))
        case .uint32:
            guard let v = r.readU32() else { return nil }
            return .int(Int64(v))
        case .int64, .uint64:
            guard let v = r.readU64() else { return nil }
            return .int(Int64(bitPattern: v))
        case .int128, .uint128:
            guard r.remaining >= 16, let lo = r.readU64(), let _ = r.readU64() else { return nil }
            return .int(Int64(bitPattern: lo))
        case .string:
            return .text(r.readPTPString())
        }
    }

    /// 将整数值按数据类型编码为写入用的负载。
    static func encode(_ value: Int64, type: PTPDataType) -> Data {
        var d = Data()
        switch type {
        case .int8, .uint8:
            d.append(UInt8(truncatingIfNeeded: value))
        case .int16, .uint16:
            d.appendLE(UInt16(truncatingIfNeeded: value))
        case .int32, .uint32:
            d.appendLE(UInt32(truncatingIfNeeded: value))
        case .int64, .uint64:
            d.appendLE(UInt64(bitPattern: value))
        default:
            d.appendLE(UInt32(truncatingIfNeeded: value))
        }
        return d
    }
}

// MARK: - 属性描述

struct SonyProperty: Equatable, Identifiable {
    let code: UInt16
    let dataType: PTPDataType
    let rawDataType: UInt16
    let getSet: UInt8
    let isEnabled: UInt8
    let defaultValue: PTPValue
    var current: PTPValue
    let formFlag: UInt8
    let rangeMin: Int64?
    let rangeMax: Int64?
    let rangeStep: Int64?
    let settableValues: [Int64]
    let supportedValues: [Int64]

    var id: UInt16 { code }

    var isWritable: Bool { isEnabled == 1 && getSet == 1 && dataType.isInteger }
    var isAvailable: Bool { isEnabled != 0 }

    var name: String { SonyPropertyFormat.name(for: code) }

    var displayValue: String { SonyPropertyFormat.display(code: code, value: current, property: self) }

    /// 可在界面上选择的候选值。
    var options: [Int64] {
        if formFlag == 2 {
            if !settableValues.isEmpty { return settableValues }
            return supportedValues
        }
        if formFlag == 1, let lo = rangeMin, let hi = rangeMax {
            let step = max(rangeStep ?? 1, 1)
            guard hi >= lo, (hi - lo) / step <= 400 else { return [] }
            var out: [Int64] = []
            var v = lo
            while v <= hi {
                out.append(v)
                if v > Int64.max - step { break }
                v += step
            }
            return out
        }
        return []
    }

    /// 用新数据合并（仅更新当前值与可写状态，保留选项）。
    func merged(with new: SonyProperty) -> SonyProperty {
        SonyProperty(code: new.code, dataType: new.dataType, rawDataType: new.rawDataType,
                     getSet: new.getSet, isEnabled: new.isEnabled,
                     defaultValue: new.defaultValue, current: new.current,
                     formFlag: new.formFlag,
                     rangeMin: new.rangeMin ?? rangeMin,
                     rangeMax: new.rangeMax ?? rangeMax,
                     rangeStep: new.rangeStep ?? rangeStep,
                     settableValues: new.settableValues.isEmpty ? settableValues : new.settableValues,
                     supportedValues: new.supportedValues.isEmpty ? supportedValues : new.supportedValues)
    }
}

// MARK: - 解析

enum SonyPropertyParser {

    static func parseAll(_ data: Data) -> [SonyProperty] {
        var r = ByteReader(data)
        guard let count64 = r.readU64() else { return [] }
        let count = Int(min(count64, 4096))
        var out: [SonyProperty] = []
        for _ in 0..<count {
            if r.remaining <= 0 { break }
            guard let p = parseRecord(&r) else { break }
            out.append(p)
        }
        return out
    }

    private static func parseRecord(_ r: inout ByteReader) -> SonyProperty? {
        guard let code = r.readU16(),
              let rawType = r.readU16(),
              let dt = PTPDataType(loose: rawType),
              let getSet = r.readU8(),
              let enabled = r.readU8() else { return nil }
        guard let factory = PTPValue.read(dt, from: &r),
              let current = PTPValue.read(dt, from: &r),
              let formFlag = r.readU8() else { return nil }

        var minV: Int64?
        var maxV: Int64?
        var stepV: Int64?
        var settable: [Int64] = []
        var supported: [Int64] = []

        switch formFlag {
        case 1: // Range
            guard let a = PTPValue.read(dt, from: &r),
                  let b = PTPValue.read(dt, from: &r),
                  let c = PTPValue.read(dt, from: &r) else { return nil }
            minV = a.intValue
            maxV = b.intValue
            stepV = c.intValue

        case 2: // Enum
            if let n1 = r.readU16(), n1 < 4096 {
                for _ in 0..<Int(n1) {
                    guard let v = PTPValue.read(dt, from: &r) else { return nil }
                    if let i = v.intValue { settable.append(i) }
                }
            } else { return nil }
            if let n2 = r.readU16(), n2 < 4096 {
                for _ in 0..<Int(n2) {
                    guard let v = PTPValue.read(dt, from: &r) else { return nil }
                    if let i = v.intValue { supported.append(i) }
                }
            } else { return nil }

        default:
            break
        }

        return SonyProperty(code: code, dataType: dt, rawDataType: rawType,
                            getSet: getSet, isEnabled: enabled,
                            defaultValue: factory, current: current,
                            formFlag: formFlag,
                            rangeMin: minV, rangeMax: maxV, rangeStep: stepV,
                            settableValues: settable, supportedValues: supported)
    }
}

// MARK: - SDIO_GetExtDeviceInfo 能力列表

struct SonyCapabilities: Equatable {
    var propertyCodes: Set<UInt16> = []
    var controlCodes: Set<UInt16> = []

    /// 布局：UInt16(保留) + UInt32 属性码个数 + 属性码(UInt16×n) + UInt32 控制码字节数 + 控制码(UInt16×m)
    static func parse(_ data: Data) -> SonyCapabilities? {
        guard data.count >= 10 else { return nil }
        let dpCount = Int(data.leU32(2))
        guard dpCount >= 0, dpCount <= 4096 else { return nil }
        let dpEnd = 6 + dpCount * 2
        guard data.count >= dpEnd else { return nil }
        let ccBytes = Int(data.leU32(dpEnd))
        guard ccBytes >= 0, ccBytes <= 8192 else { return nil }
        let ccStart = dpEnd + 4
        var caps = SonyCapabilities()
        for i in 0..<dpCount {
            caps.propertyCodes.insert(data.leU16(6 + i * 2))
        }
        var entries = ccBytes / 2
        if ccStart + ccBytes > data.count {
            entries = max(0, (data.count - ccStart) / 2)
        }
        for i in 0..<entries {
            caps.controlCodes.insert(data.leU16(ccStart + i * 2))
        }
        return caps
    }

    func supportsControl(_ code: UInt16) -> Bool {
        controlCodes.contains(code)
    }
}

// MARK: - 属性名与值格式化

enum SonyPropertyFormat {

    private static let names: [UInt16: String] = [
        0x5005: "白平衡",
        0x5007: "光圈",
        0x500A: "对焦模式",
        0x500B: "测光模式",
        0x500C: "闪光模式",
        0x500E: "曝光模式",
        0x5010: "曝光补偿",
        0x5013: "拍摄模式",
        0xD007: "对焦模式设置",
        0xD00C: "白平衡模式设置",
        0xD016: "快门速度(设定)",
        0xD017: "快门速度(当前)",
        0xD020: "基础 ISO",
        0xD023: "ISO(当前)",
        0xD150: "USB 供电",
        0xD20D: "快门速度",
        0xD20E: "电池电量",
        0xD213: "对焦指示",
        0xD215: "照片写入状态",
        0xD218: "电池剩余",
        0xD21D: "录像状态",
        0xD21E: "ISO",
        0xD221: "实时取景状态",
        0xD222: "保存目的地",
        0xD22C: "对焦区域",
        0xD25A: "PC 遥控",
        0xD267: "实时取景区域",
        0xD26A: "实时取景画质",
        0xD313: "实时取景开关",
        0xD2D1: "手动对焦(近/远)",
        0xD2D7: "手动对焦步进",
    ]

    static func name(for code: UInt16) -> String {
        names[code] ?? "属性 0x\(hex16(code))"
    }

    static func display(code: UInt16, value: PTPValue, property: SonyProperty?) -> String {
        switch value {
        case .text(let s):
            return s.isEmpty ? "—" : s
        case .int(let v):
            switch code {
            case 0x5007:
                if v <= 0 { return "—" }
                return String(format: "f/%.1f", Double(v) / 100.0)
            case 0xD20D, 0xD016, 0xD017:
                return shutterText(v)
            case 0xD21E, 0xD023, 0xD020:
                return isoText(v)
            case 0x5010:
                let scale = evScale(property)
                return String(format: "%+.1f EV", Double(v) / Double(scale))
            case 0x500A:
                switch v {
                case 1: return "手动 (MF)"
                default: return "自动对焦 (AF)"
                }
            case 0xD213:
                switch v {
                case 2, 6: return "已合焦"
                case 1: return "对焦中…"
                default: return "未合焦 (\(v))"
                }
            case 0xD221:
                return v == 0 ? "关闭" : "就绪"
            case 0xD215:
                return v >= 0x8000 ? "可下载" : "写入中…"
            case 0xD25A:
                return v == 1 ? "PC 遥控" : "普通"
            case 0xD222:
                switch v {
                case 0x10: return "相机存储卡"
                case 0x11: return "相机 + 手机"
                default: return "0x\(hex16(UInt16(truncatingIfNeeded: v)))"
                }
            case 0xD21D:
                return v == 0 ? "未录制" : "录制中"
            case 0xD20E:
                switch v {
                case 1: return "极高"
                case 2: return "高"
                case 3: return "中"
                case 4: return "低"
                case 5: return "即将耗尽"
                default: return "\(v)"
                }
            case 0xD150:
                return v == 0 ? "开" : "关"
            default:
                if v > 0xFFFF { return "0x\(hex32(UInt32(truncatingIfNeeded: v)))" }
                return "\(v)"
            }
        }
    }

    /// Sony 快门速度编码：高 16 位为分子、低 16 位为分母；小数值直接表示秒。
    static func shutterText(_ v: Int64) -> String {
        guard v > 0 else { return "—" }
        let u = UInt32(truncatingIfNeeded: v)
        if u < 0x10000 { return "\(u)\"" }
        let hi = (u >> 16) & 0xFFFF
        let lo = u & 0xFFFF
        if lo == 0 { return "\(hi)\"" }
        if hi == 1 { return "1/\(lo)" }
        if hi == 0 { return "1/\(lo)" }
        let seconds = Double(hi) / Double(lo)
        if seconds >= 1 {
            return String(format: "%.1f\"", seconds)
        }
        return "\(hi)/\(lo)"
    }

    static func isoText(_ v: Int64) -> String {
        let u = UInt64(bitPattern: v)
        let base = u & 0xFFFFFF
        if base == 0 || base >= 0xFFFFF { return "AUTO" }
        return "ISO \(base)"
    }

    static func evScale(_ property: SonyProperty?) -> Int {
        guard let p = property else { return 3 }
        if let mx = p.rangeMax, abs(mx) > 50 { return 1000 }
        if let m = p.settableValues.map({ abs($0) }).max(), m > 50 { return 1000 }
        if let m = p.supportedValues.map({ abs($0) }).max(), m > 50 { return 1000 }
        return 3
    }
}