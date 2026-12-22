//
//  Tools/StoreTest/main.swift
//  AlphaRemote
//
//  CameraStore 端到端自测（macOS CLI，对接 Tools/mock_camera.py）：
//  连接 → 属性读写 → 实时取景 → 半按 AF → 拍摄 → 录像开关 → 读取相册 → 缩略图 → 下载保存 → 断开。
//  不涉及 SwiftUI，只验证状态中心与协议层的胶水逻辑。
//

import Foundation
import CoreGraphics

var passed = 0
var failed = 0

func check(_ name: String, _ cond: Bool, _ detail: String = "") {
    if cond {
        passed += 1
        print("  ✅ \(name)")
    } else {
        failed += 1
        print("  ❌ \(name)\(detail.isEmpty ? "" : " — \(detail)")")
    }
}

func pump(_ seconds: Double) {
    RunLoop.main.run(until: Date().addingTimeInterval(seconds))
}

@discardableResult
func waitUntil(_ timeout: Double, _ what: String, _ cond: @escaping () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if cond() { return true }
        pump(0.05)
    }
    let ok = cond()
    if !ok { print("  ⏱ 等待超时（\(timeout)s）：\(what)") }
    return ok
}

let args = CommandLine.arguments
let port = args.count > 1 ? args[1] : "15740"
let host = "127.0.0.1"

let store = CameraStore()
store.autoSaveCaptured = true

print("== 1. 连接 127.0.0.1:\(port) ==")
store.connect(host: host)
let connected = waitUntil(10, "phase == .connected") { store.phase.isConnected }
check("连接成功", connected, "phase = \(store.phase)")
if !connected {
    print("日志：\n" + store.logs.joined(separator: "\n"))
    exit(1)
}
check("相机型号非空", !store.cameraModel.isEmpty, store.cameraModel)
check("相机地址记录正确", store.cameraHost == host, store.cameraHost)
check("固件版本非空", !store.deviceVersion.isEmpty, store.deviceVersion)
check("已读取属性 >= 8", store.properties.count >= 8, "count=\(store.properties.count)")
check("快捷参数已生成", !store.quickSettings.isEmpty, "count=\(store.quickSettings.count)")

print("== 2. 属性读写 ==")
if let qs = store.quickSettings.first(where: { $0.property.isWritable && $0.property.options.count > 1 }) {
    let code = qs.property.code
    let oldValue = qs.property.current.intValue ?? 0
    let newValue = qs.property.options.first(where: { $0 != oldValue }) ?? oldValue
    store.setProperty(code: code, value: newValue)
    let changed = waitUntil(6, "属性 0x\(hex16(code)) 变为 \(newValue)") {
        store.properties[code]?.current.intValue == newValue
    }
    check("修改 \(SonyPropertyFormat.name(for: code))：\(oldValue) → \(newValue)", changed,
          "当前=\(store.properties[code]?.current.intValue.map(String.init) ?? "nil")")
    // 改回去
    store.setProperty(code: code, value: oldValue)
    _ = waitUntil(6, "属性恢复 \(oldValue)") { store.properties[code]?.current.intValue == oldValue }
} else {
    check("找到可修改的枚举型快捷参数", false, "quickSettings 中没有可写且含多选项的属性")
}

if let ro = store.properties.values.first(where: { !$0.isWritable }) {
    let before = ro.current.intValue
    let toastBefore = store.toast
    store.setProperty(code: ro.code, value: (before ?? 0) + 1)
    pump(0.6)
    check("只读属性被本地拒绝（值未变）", store.properties[ro.code]?.current.intValue == before)
    _ = toastBefore
} else {
    check("存在只读属性", false)
}

print("== 3. 实时取景 ==")
store.setLiveView(true)
let lv = waitUntil(10, "liveViewImage 出现") { store.liveViewImage != nil }
check("实时取景画面到达", lv, "isLiveViewOn=\(store.isLiveViewOn)")
if lv, let img = store.liveViewImage {
    check("取景画面已解码", img.width > 0 && img.height > 0, "\(img.width)x\(img.height)")
    pump(0.6)
    check("帧率统计 > 0", store.liveViewFPS > 0, String(format: "%.1f fps", store.liveViewFPS))
}

print("== 4. 半按 AF + 拍摄（保持实时取景开启）==")
store.halfPress(true)
pump(0.4)
store.halfPress(false)
pump(0.2)
check("半按 AF 未报错", store.phase.isConnected)

store.capture()
let captured = waitUntil(20, "lastCapturedPreview 出现") { store.lastCapturedPreview != nil }
check("拍摄并取回预览", captured, "captureStep=\(store.captureStep)")
let captureDone = waitUntil(8, "isCapturing == false") { !store.isCapturing }
check("拍摄流程结束", captureDone)
check("拍摄提示为已保存", store.captureStep.contains("已拍摄"), store.captureStep)
if let img = store.lastCapturedPreview {
    check("拍摄预览已解码", img.width > 0 && img.height > 0, "\(img.width)x\(img.height)")
}
check("记录拍摄时间", store.lastCapturedDate != nil)

store.setLiveView(false)

print("== 5. 录像开关 ==")
if store.supportsMovie {
    let wasRec = store.isRecordingMovie
    store.toggleMovie()
    let rec = waitUntil(6, "isRecordingMovie == \(!wasRec)") { store.isRecordingMovie != wasRec }
    check("切换录像状态", rec, "isRecordingMovie=\(store.isRecordingMovie)")
    store.toggleMovie()
    let back = waitUntil(6, "isRecordingMovie == \(wasRec)") { store.isRecordingMovie == wasRec }
    check("再次切换恢复原状态", back, "isRecordingMovie=\(store.isRecordingMovie)")
} else {
    print("  （相机未声明录像控制，跳过）")
}

print("== 6. 相册：读取列表 / 缩略图 / 下载 ==")
store.loadGallery()
let galleryLoaded = waitUntil(25, "galleryItems 非空") { !store.galleryLoading && !store.galleryItems.isEmpty }
check("读取到文件列表", galleryLoaded, "status=\(store.galleryStatus) count=\(store.galleryItems.count)")
if galleryLoaded {
    check("无重复句柄", Set(store.galleryItems.map { $0.handle }).count == store.galleryItems.count)
    check("文件名均已填充", store.galleryItems.allSatisfy { !$0.filename.isEmpty })

    if let item = store.galleryItems.first(where: { $0.isJPEG }) ?? store.galleryItems.first {
        store.loadThumbnail(for: item)
        let thumb = waitUntil(15, "缩略图 \(item.filename)") { store.thumbnails[item.handle] != nil }
        check("缩略图到达（\(item.filename)）", thumb)
        check("缩略图加载标记已清除", !store.thumbLoading.contains(item.handle))

        if item.isJPEG {
            store.downloadAndSave([item])
            let done = waitUntil(40, "下载转存完成 \(item.filename)") {
                if case .done? = store.transfers[item.handle]?.state { return true }
                return false
            }
            let stateText: String
            switch store.transfers[item.handle]?.state {
            case .done?: stateText = "done"
            case .failed(let m)?: stateText = "failed: \(m)"
            case .running?: stateText = "running"
            case nil: stateText = "nil"
            }
            check("JPEG 下载并保存成功", done, stateText)
        }
    } else {
        check("列表中有可下载项", false)
    }
}

print("== 7. 断开 ==")
store.disconnect()
let disconnected = waitUntil(10, "phase == .disconnected") { store.phase == .disconnected }
check("断开后回到未连接", disconnected, "phase=\(store.phase)")
check("实时取景已关闭", !store.isLiveViewOn, "isLiveViewOn=\(store.isLiveViewOn)")
check("会话状态已清空", store.properties.isEmpty && store.galleryItems.isEmpty)
check("诊断日志在断开后仍保留", !store.logs.isEmpty, "count=\(store.logs.count)")
check("日志包含连接成功记录", store.logs.contains(where: { $0.contains("已连接") }))
check("日志包含拍摄成功记录", store.logs.contains(where: { $0.contains("拍摄成功") }))
check("日志包含下载保存记录", store.logs.contains(where: { $0.contains("已下载") }))

print("")
print("结果：通过 \(passed) 项，失败 \(failed) 项")
if failed > 0 {
    print("---- 最后 25 条日志 ----")
    print(store.logs.suffix(25).joined(separator: "\n"))
    exit(1)
}
print("STORE TEST PASSED")
exit(0)