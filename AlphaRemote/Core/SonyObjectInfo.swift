//
//  SonyObjectInfo.swift
//  AlphaRemote
//
//  解析 GetObjectInfo (0x1008) 返回的标准 PTP ObjectInfo 数据集。
//

import Foundation

struct PTPObjectInfo: Identifiable, Equatable {
    let handle: UInt32
    let storageID: UInt32
    let format: UInt16
    let protectionStatus: UInt16
    let compressedSize: UInt32
    let thumbFormat: UInt16
    let thumbCompressedSize: UInt32
    let thumbWidth: UInt32
    let thumbHeight: UInt32
    let width: UInt32
    let height: UInt32
    let parentObject: UInt32
    let associationType: UInt16
    let filename: String
    let captureDate: String
    let modificationDate: String

    var id: UInt32 { handle }

    var formatLabel: String {
        switch format {
        case 0x3801: return "JPEG"
        case 0xB101: return "ARW"
        case 0xB110: return "HEIF"
        case 0xB301: return "MPO"
        case 0xB982, 0x300B: return "MP4"
        case 0x3000: return "RAW"
        default: return "0x\(hex16(format))"
        }
    }

    var isRAW: Bool { format == 0xB101 || format == 0x3000 }
    var isVideo: Bool { format == 0xB982 || format == 0x300B }
    var isJPEG: Bool { format == 0x3801 }

    var sizeText: String {
        let bytes = Double(compressedSize)
        if compressedSize == 0 { return "—" }
        if bytes >= 1024 * 1024 { return String(format: "%.1f MB", bytes / 1024.0 / 1024.0) }
        if bytes >= 1024 { return String(format: "%.0f KB", bytes / 1024.0) }
        return "\(compressedSize) B"
    }

    var dimensionsText: String {
        if width > 0 && height > 0 { return "\(width) × \(height)" }
        return ""
    }

    var captureDateValue: Date? {
        PTPObjectInfo.parseDate(captureDate) ?? PTPObjectInfo.parseDate(modificationDate)
    }

    static func parseDate(_ raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        // 去掉小数秒（如 20261222T101530.0）
        let base: String
        if let dot = trimmed.firstIndex(of: ".") {
            base = String(trimmed[..<dot])
        } else {
            base = trimmed
        }
        let f1 = DateFormatter()
        f1.locale = Locale(identifier: "en_US_POSIX")
        f1.dateFormat = "yyyyMMdd'T'HHmmss"
        if let d = f1.date(from: base) { return d }
        let f2 = DateFormatter()
        f2.locale = Locale(identifier: "en_US_POSIX")
        f2.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return f2.date(from: trimmed)
    }

    static func parse(handle: UInt32, data: Data) -> PTPObjectInfo? {
        var r = ByteReader(data)
        guard let storageID = r.readU32(),
              let format = r.readU16(),
              let protection = r.readU16(),
              let size = r.readU32(),
              let thumbFormat = r.readU16(),
              let thumbSize = r.readU32(),
              let thumbW = r.readU32(),
              let thumbH = r.readU32(),
              let width = r.readU32(),
              let height = r.readU32(),
              let parent = r.readU32(),
              let associationType = r.readU16(),
              let _ = r.readU32(),          // AssociationDesc
              let _ = r.readU32() else {    // SequenceNumber
            return nil
        }
        let filename = r.readPTPString()
        let captureDate = r.readPTPString()
        let modificationDate = r.readPTPString()
        _ = r.readPTPString() // Keywords
        return PTPObjectInfo(handle: handle, storageID: storageID, format: format,
                             protectionStatus: protection, compressedSize: size,
                             thumbFormat: thumbFormat, thumbCompressedSize: thumbSize,
                             thumbWidth: thumbW, thumbHeight: thumbH,
                             width: width, height: height, parentObject: parent,
                             associationType: associationType,
                             filename: filename, captureDate: captureDate,
                             modificationDate: modificationDate)
    }
}