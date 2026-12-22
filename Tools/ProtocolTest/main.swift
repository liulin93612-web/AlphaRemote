//
//  main.swift — AlphaRemote 协议层自测（针对 mock_camera.py 模拟相机）
//
//  由 Tools/run_protocol_test.sh 编译运行：
//    swiftc Core/*.swift Tools/ProtocolTest/main.swift -o /tmp/ptp_test && /tmp/ptp_test <port> <assets_dir>
//

import Foundation

// MARK: - 断言工具

var passCount = 0
var failCount = 0

func check(_ condition: Bool, _ message: String) {
    if condition {
        passCount += 1
        print("  ✅ PASS  \(message)")
    } else {
        failCount += 1
        print("  ❌ FAIL  \(message)")
    }
}

func fail(_ message: String) -> Never {
    print("  ❌ FATAL \(message)")
    exit(2)
}

// MARK: - 参数

let args = CommandLine.arguments
let port = UInt16(args.count > 1 ? args[1] : "15740") ?? 15740
let assetsDir = args.count > 2 ? args[2] : "./mock_assets"
func asset(_ name: String) -> Data {
    guard let d = FileManager.default.contents(atPath: assetsDir + "/" + name) else {
        fail("无法读取素材 \(assetsDir)/\(name)")
    }
    return d
}

let liveViewJPEG = asset("liveview.jpg")
let photo1 = asset("photo1.jpg")
let rawFile = asset("raw.bin")
print("== 协议自测开始：127.0.0.1:\(port)，素材目录 \(assetsDir)")

// MARK: - 建立会话

let session = SonyCameraSession(host: "127.0.0.1", port: port)
var events: [PTPEvent] = []
let eventLock = NSLock()
var disconnectedReason: String?

session.onLog = { print("  [log] \($0)") }
session.onEvent = { event in
    eventLock.lock(); events.append(event); eventLock.unlock()
    print("  [event] \(PTPEventCode.describe(event.code)) params=\(event.params.map { hex32($0) })")
}
session.onDisconnect = { reason in
    disconnectedReason = reason
    print("  [disconnect] \(reason)")
}

print("\n[1] 连接与握手")
var connectResult: Result<SonyCameraInfo, Error>?
let connectSem = DispatchSemaphore(value: 0)
session.connect(timeout: 6) { result in
    connectResult = result
    connectSem.signal()
}
if connectSem.wait(timeout: .now() + 15) != .success { fail("connect 回调超时") }
guard let connectResult else { fail("无连接结果") }
var cameraInfo: SonyCameraInfo?
switch connectResult {
case .success(let info): cameraInfo = info
case .failure(let error): fail("连接失败：\(error.localizedDescription)")
}
guard let info = cameraInfo else { fail("无相机信息") }
check(info.model.contains("ILCE-7M4"), "解析到型号：\(info.model)")
check(info.deviceVersion == "2.00", "解析到固件版本：\(info.deviceVersion)")
check(info.serialNumber == "MOCK00000001", "解析到序列号：\(info.serialNumber)")

let caps = session.capabilities
if let caps {
    check(caps.controlCodes.contains(0xD2C1), "解析能力列表：控制码 \(caps.controlCodes.count) 个，属性码 \(caps.propertyCodes.count) 个")
} else {
    print("  ℹ️ INFO  相机未返回能力列表（--no-caps 模式，走协议版本协商路径）")
    passCount += 1
}

print("\n[2] 设备属性")
var snap: [UInt16: SonyProperty] = [:]
do { snap = try session.refreshProperties() } catch { fail("refreshProperties 失败：\(error.localizedDescription)") }
check(snap.count >= 10, "读取到 \(snap.count) 个属性")
check(snap[0x5007]?.current.intValue == 400, "光圈当前值 400")
check(snap[0x5007]?.displayValue == "f/4.0", "光圈显示 \(snap[0x5007]?.displayValue ?? "nil")")
check(snap[0xD20D]?.displayValue == "1/250", "快门显示 \(snap[0xD20D]?.displayValue ?? "nil")")
check(snap[0xD21E]?.displayValue == "ISO 400", "ISO 显示 \(snap[0xD21E]?.displayValue ?? "nil")")
check(snap[0x5010]?.displayValue == "+0.0 EV", "曝光补偿显示 \(snap[0x5010]?.displayValue ?? "nil")")
check(snap[0xD25A]?.current.intValue == 1, "连接后自动把 Position Key Setting 设为 1（PC 遥控）")
check(snap[0x5007]?.options == [280, 350, 400, 450, 560, 630, 710, 800], "光圈可选项 \(snap[0x5007]?.options ?? [])")
check(snap[0x5010]?.options.count == 7, "曝光补偿范围选项 \(snap[0x5010]?.options ?? [])")
check(snap[0x500A]?.isWritable == false, "只读属性不可写")

print("\n[3] 修改属性")
do {
    try session.setProperty(code: 0x5007, value: 560)
    snap = try session.refreshProperties()
    check(snap[0x5007]?.current.intValue == 560, "光圈写入 560 生效")
    check(snap[0x5007]?.displayValue == "f/5.6", "光圈显示变为 \(snap[0x5007]?.displayValue ?? "nil")")
} catch { fail("setProperty 失败：\(error.localizedDescription)") }

do {
    try session.setProperty(code: 0xD21E, value: 3200)
    snap = try session.refreshProperties()
    check(snap[0xD21E]?.displayValue == "ISO 3200", "ISO 改为 3200")
} catch { fail("setProperty(ISO) 失败：\(error.localizedDescription)") }

do {
    try session.setProperty(code: 0x5010, value: 3)
    snap = try session.refreshProperties()
    check(snap[0x5010]?.displayValue == "+1.0 EV", "曝光补偿 +3 → \(snap[0x5010]?.displayValue ?? "nil")")
} catch { fail("setProperty(EV) 失败：\(error.localizedDescription)") }

var rejected = false
do { try session.setProperty(code: 0x5007, value: 123) } catch { rejected = true }
check(rejected, "非法枚举值被相机拒绝并抛出错误")

var readOnlyRejected = false
do { try session.setProperty(code: 0x500A, value: 1) } catch { readOnlyRejected = true }
check(readOnlyRejected, "只读属性写入在本地被拒绝")

print("\n[4] 实时取景")
do {
    var frame: Data?
    for _ in 0..<5 {
        frame = try session.getLiveViewFrame()
        if frame != nil { break }
        usleep(100_000)
    }
    if let f = frame {
        check(f == liveViewJPEG, "实时取景帧与相机输出一致（\(f.count) 字节）")
    } else {
        check(false, "未取到实时取景帧")
    }
} catch { fail("getLiveViewFrame 失败：\(error.localizedDescription)") }

print("\n[5] 事件通道")
usleep(200_000)
eventLock.lock()
let propChangedEvents = events.filter { $0.code == 0xC203 }.count
eventLock.unlock()
check(propChangedEvents >= 3, "收到 DevicePropChanged 事件 \(propChangedEvents) 条")

print("\n[6] 遥控拍摄（半按对焦 → 全按释放 → 取回）")
do {
    let outcome = try session.captureStill { step in print("  [step] \(step)") }
    if let img = outcome.imageData {
        check(img == photo1, "取回刚拍摄的 JPEG（\(img.count) 字节）与相机输出一致")
    } else {
        check(false, "未取回刚拍摄的照片")
    }
} catch { fail("captureStill 失败：\(error.localizedDescription)") }

do {
    try session.toggleMovieRecording()
    snap = try session.refreshProperties()
    check(snap[0xD21D]?.current.intValue == 1, "录像切换 → 录制中")
    try session.toggleMovieRecording()
    snap = try session.refreshProperties()
    check(snap[0xD21D]?.current.intValue == 0, "再次切换 → 停止录制")
} catch { fail("录像切换失败：\(error.localizedDescription)") }

print("\n[7] 相机存储卡浏览与下载")
do {
    let ids = try session.getStorageIDs()
    check(ids == [0x00010001], "存储卡 ID：\(ids.map { hex32($0) })")
    let handles = try session.getObjectHandles(storageID: ids[0])
    check(handles.count == 4, "对象句柄 \(handles.count) 个：\(handles.map { hex32($0) })")

    var infos: [PTPObjectInfo] = []
    for h in handles {
        if let i = try session.getObjectInfo(handle: h) { infos.append(i) }
    }
    let names = infos.map { $0.filename }
    check(names.contains("DSC00001.JPG") && names.contains("DSC00002.ARW"), "文件名解析：\(names)")

    if let jpg = infos.first(where: { $0.filename == "DSC00001.JPG" }) {
        check(jpg.formatLabel == "JPEG", "格式 \(jpg.formatLabel)")
        check(jpg.dimensionsText == "48 × 32", "尺寸 \(jpg.dimensionsText)")
        check(jpg.captureDateValue != nil, "拍摄时间解析：\(jpg.captureDate)")

        if let thumb = try session.getThumb(handle: jpg.handle) {
            check(thumb.count > 100 && thumb.prefix(2) == Data([0xFF, 0xD8]), "缩略图 \(thumb.count) 字节（JPEG）")
        } else {
            check(false, "未取到缩略图")
        }

        var lastProgress: Double = 0
        let downloaded = try session.downloadObject(handle: jpg.handle, expectedSize: jpg.compressedSize) { p in lastProgress = p }
        check(downloaded == photo1, "GetPartialObject 分块下载内容一致（\(downloaded.count) 字节）")
        check(lastProgress == 1.0, "下载进度到达 1.0")

        let whole = try session.getObject(handle: jpg.handle)
        check(whole == photo1, "GetObject 整对象下载内容一致")
    } else {
        check(false, "未找到 DSC00001.JPG")
    }

    if let raw = infos.first(where: { $0.filename == "DSC00002.ARW" }) {
        check(raw.formatLabel == "ARW" && raw.isRAW, "RAW 文件识别：\(raw.formatLabel)")
        var progressTicks = 0
        let rawData = try session.downloadObject(handle: raw.handle, expectedSize: raw.compressedSize) { p in
            if p >= 0 && p < 1 { progressTicks += 1 }
        }
        check(rawData == rawFile, "5MB+ RAW 文件分 4MB 块下载完整（\(rawData.count) 字节，\(progressTicks) 次进度回调）")
    } else {
        check(false, "未找到 DSC00002.ARW")
    }
} catch { fail("存储卡浏览失败：\(error.localizedDescription)") }

print("\n[8] 断开")
session.disconnect()
usleep(400_000)
eventLock.lock()
let objectAdded = events.filter { $0.code == 0xC201 }.count
eventLock.unlock()
check(objectAdded >= 1, "收到 ObjectAdded 事件 \(objectAdded) 条")

print("\n========================================")
print("通过 \(passCount) 项，失败 \(failCount) 项")
if failCount > 0 { exit(1) }
print("ALL TESTS PASSED")
exit(0)