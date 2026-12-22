//
//  PTPDeviceInfo.swift
//  AlphaRemote
//
//  解析 GetDeviceInfo (0x1001) 返回的标准 PTP DeviceInfo 数据集，
//  用于显示相机型号、固件版本、序列号与相机声明的操作/事件/属性能力。
//

import Foundation

struct PTPDeviceInfo {
    var standardVersion: UInt16 = 0
    var vendorExtensionID: UInt32 = 0
    var vendorExtensionVersion: UInt16 = 0
    var vendorExtensionDesc: String = ""
    var functionalMode: UInt16 = 0
    var operationsSupported: Set<UInt16> = []
    var eventsSupported: Set<UInt16> = []
    var propertiesSupported: Set<UInt16> = []
    var imageFormats: Set<UInt16> = []
    var manufacturer: String = ""
    var model: String = ""
    var deviceVersion: String = ""
    var serialNumber: String = ""

    var displayName: String {
        let m = model.trimmingCharacters(in: .whitespacesAndNewlines)
        if !m.isEmpty { return m }
        let d = vendorExtensionDesc.trimmingCharacters(in: .whitespacesAndNewlines)
        return d.isEmpty ? "Sony Camera" : d
    }

    static func parse(_ data: Data) -> PTPDeviceInfo? {
        var r = ByteReader(data)
        var info = PTPDeviceInfo()
        guard let std = r.readU16() else { return nil }
        info.standardVersion = std
        info.vendorExtensionID = r.readU32() ?? 0
        info.vendorExtensionVersion = r.readU16() ?? 0
        info.vendorExtensionDesc = r.readPTPString()
        info.functionalMode = r.readU16() ?? 0

        func readU16Set() -> Set<UInt16> {
            var set = Set<UInt16>()
            guard let count = r.readU32(), count < 100_000 else { return set }
            for _ in 0..<count {
                guard let v = r.readU16() else { break }
                set.insert(v)
            }
            return set
        }

        info.operationsSupported = readU16Set()
        info.eventsSupported = readU16Set()
        info.propertiesSupported = readU16Set()
        _ = readU16Set() // CaptureFormats
        info.imageFormats = readU16Set()

        // 若截断则保留已有字段
        guard r.remaining > 0 else { return info }
        info.manufacturer = r.readPTPString()
        info.model = r.readPTPString()
        info.deviceVersion = r.readPTPString()
        info.serialNumber = r.readPTPString()
        return info
    }
}