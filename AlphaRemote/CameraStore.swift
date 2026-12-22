//
//  CameraStore.swift
//  AlphaRemote
//
//  应用状态中心：持有 SonyCameraSession，把后台串行队列上的协议操作结果
//  发布到主线程供 SwiftUI 使用。
//

import Foundation
import Combine
import CoreGraphics
import ImageIO

// MARK: - 状态模型

enum ConnectionPhase: Equatable {
    case disconnected
    case connecting(String)
    case connected
    case failed(String)

    var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }

    var isBusy: Bool {
        if case .connecting = self { return true }
        return false
    }
}

struct TransferStatus: Equatable {
    enum State: Equatable {
        case running
        case done
        case failed(String)
    }
    var progress: Double   // 0…1；-1 表示大小未知
    var state: State
}

// MARK: - CameraStore

final class CameraStore: ObservableObject {

    // 连接
    @Published var phase: ConnectionPhase = .disconnected
    @Published var cameraModel: String = ""
    @Published var cameraHost: String = ""
    @Published var deviceVersion: String = ""

    // 属性
    @Published var properties: [UInt16: SonyProperty] = [:]

    // 实时取景
    @Published var isLiveViewOn: Bool = false
    @Published var liveViewImage: CGImage?
    @Published var liveViewFPS: Double = 0

    // 拍摄
    @Published var isCapturing: Bool = false
    @Published var captureStep: String = ""
    @Published var lastCapturedPreview: CGImage?
    @Published var lastCapturedDate: Date?
    @Published var autoSaveCaptured: Bool = true
    @Published var supportsMovie: Bool = false
    @Published var isRecordingMovie: Bool = false

    // 相册（相机存储卡）
    @Published var galleryItems: [PTPObjectInfo] = []
    @Published var galleryLoading: Bool = false
    @Published var galleryStatus: String = ""
    @Published var thumbnails: [UInt32: CGImage] = [:]
    @Published var thumbLoading: Set<UInt32> = []
    @Published var transfers: [UInt32: TransferStatus] = [:]

    // 日志 / 提示
    @Published var logs: [String] = []
    @Published var toast: String = ""

    static let candidateHosts = ["192.168.122.1", "192.168.0.1", "10.0.0.1"]

    private let sessionLock = NSLock()
    private var _session: SonyCameraSession?
    private let workQueue = DispatchQueue(label: "com.alpharemote.store.work", qos: .userInitiated)
    private let liveQueue = DispatchQueue(label: "com.alpharemote.store.live", qos: .userInteractive)
    private let ctrlQueue = DispatchQueue(label: "com.alpharemote.store.ctrl", qos: .userInitiated)
    private let thumbQueue = DispatchQueue(label: "com.alpharemote.store.thumb", qos: .utility)

    private var lvTimer: DispatchSourceTimer?
    private var frameCounter = FrameCounter()
    private let refreshLock = NSLock()
    private var refreshScheduled = false
    private var probeGeneration = 0

    // MARK: 线程安全访问

    private func currentSession() -> SonyCameraSession? {
        sessionLock.lock(); defer { sessionLock.unlock() }
        return _session
    }

    private func setSession(_ s: SonyCameraSession?) {
        sessionLock.lock(); _session = s; sessionLock.unlock()
    }

    private func onMain(_ block: @escaping () -> Void) {
        if Thread.isMainThread {
            block()
        } else {
            DispatchQueue.main.async(execute: block)
        }
    }

    func log(_ message: String) {
        let stamp = Date().formatted(date: .omitted, time: .standard)
        let line = "[\(stamp)] \(message)"
        onMain {
            self.logs.append(line)
            if self.logs.count > 500 {
                self.logs.removeFirst(self.logs.count - 500)
            }
        }
    }

    func clearLogs() {
        onMain { self.logs.removeAll() }
    }

    /// 顶部提示自动消失（只清除仍然相同的那条，避免误清后来的提示）。
    func clearToastIfNeeded(_ text: String) {
        onMain { [weak self] in
            guard let self, self.toast == text else { return }
            self.toast = ""
        }
    }

    // MARK: 连接

    func connect(host: String) {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        teardownSession()
        probeGeneration += 1
        onMain {
            self.phase = .connecting("正在连接 \(trimmed):15740 …")
            self.resetSessionScopedState()
        }
        let s = makeSession(host: trimmed)
        setSession(s)
        workQueue.async { [weak self] in
            guard let self else { return }
            let sem = DispatchSemaphore(value: 0)
            var result: Result<SonyCameraInfo, Error>?
            s.connect(timeout: 8) { r in
                result = r
                sem.signal()
            }
            if sem.wait(timeout: .now() + 17) != .success {
                result = .failure(SonyError.ptp(.connectTimeout))
            }
            let final = result ?? .failure(SonyError.ptp(.connectTimeout))
            self.handleConnectResult(final, session: s)
        }
    }

    /// 依次探测常见相机 IP（首选 preferred）并连接第一个成功的。
    func probeAndConnect(preferred: String) {
        let trimmed = preferred.trimmingCharacters(in: .whitespacesAndNewlines)
        var candidates = CameraStore.candidateHosts
        if !trimmed.isEmpty {
            candidates.removeAll { $0 == trimmed }
            candidates.insert(trimmed, at: 0)
        }
        teardownSession()
        probeGeneration += 1
        let generation = probeGeneration
        onMain {
            self.phase = .connecting("正在探测相机…")
            self.resetSessionScopedState()
        }
        workQueue.async { [weak self] in
            guard let self else { return }
            for host in candidates {
                if self.probeGeneration != generation { return }
                self.onMain {
                    if self.probeGeneration == generation, case .connecting = self.phase {
                        self.phase = .connecting("尝试 \(host):15740 …")
                    }
                }
                let s = self.makeSession(host: host)
                let sem = DispatchSemaphore(value: 0)
                var result: Result<SonyCameraInfo, Error>?
                s.connect(timeout: 2.5) { r in
                    result = r
                    sem.signal()
                }
                if sem.wait(timeout: .now() + 7) == .success, let r = result, case .success(let info) = r {
                    if self.probeGeneration != generation {
                        s.disconnect()
                        return
                    }
                    self.setSession(s)
                    self.handleConnectResult(.success(info), session: s)
                    return
                }
                s.disconnect()
            }
            self.onMain {
                if self.probeGeneration == generation, case .connecting = self.phase {
                    self.phase = .failed("未找到相机。请确认 iPhone 已连接相机的 Wi‑Fi，并且相机处于“遥控拍摄”或“发送到智能手机”模式。")
                }
            }
        }
    }

    func disconnect() {
        probeGeneration += 1
        let old = currentSession()
        setSession(nil)
        stopLiveViewTimer()
        onMain {
            self.phase = .disconnected
            self.resetSessionScopedState()
            self.isLiveViewOn = false
            self.liveViewImage = nil
            self.liveViewFPS = 0
        }
        workQueue.async { old?.disconnect() }
    }

    private func resetSessionScopedState() {
        cameraModel = ""
        cameraHost = ""
        deviceVersion = ""
        properties = [:]
        galleryItems = []
        thumbnails = [:]
        thumbLoading = []
        transfers = [:]
        galleryStatus = ""
        lastCapturedPreview = nil
        lastCapturedDate = nil
        captureStep = ""
        isRecordingMovie = false
    }

    private func makeSession(host: String) -> SonyCameraSession {
        let s = SonyCameraSession(host: host)
        s.onLog = { [weak self] line in self?.log(line) }
        s.onEvent = { [weak self] event in self?.handleEvent(event) }
        s.onDisconnect = { [weak self] reason in self?.handleDisconnect(reason) }
        return s
    }

    private func handleConnectResult(_ result: Result<SonyCameraInfo, Error>, session s: SonyCameraSession) {
        switch result {
        case .success(let info):
            let props = s.snapshotProperties()
            onMain {
                guard self.currentSession() === s else { return }
                self.cameraModel = info.model
                self.cameraHost = info.host
                self.deviceVersion = info.deviceVersion
                self.properties = props
                self.phase = .connected
                self.refreshDerivedState()
                self.log("已连接：\(info.model) @ \(info.host)")
            }
            if let fresh = try? s.refreshProperties() {
                onMain {
                    if self.currentSession() === s {
                        self.properties = fresh
                        self.refreshDerivedState()
                    }
                }
            }

        case .failure(let error):
            log("连接失败：\(error.localizedDescription)")
            onMain {
                guard self.currentSession() === s else { return }
                self.setSession(nil)
                self.phase = .failed(error.localizedDescription)
            }
        }
    }

    private func handleDisconnect(_ reason: String) {
        log("连接已断开：\(reason)")
        stopLiveViewTimer()
        onMain {
            if case .connected = self.phase {
                self.phase = .failed("连接已断开：\(reason)")
            }
            self.isLiveViewOn = false
            self.liveViewImage = nil
            self.liveViewFPS = 0
            self.isCapturing = false
        }
    }

    private func teardownSession() {
        let old = currentSession()
        setSession(nil)
        stopLiveViewTimer()
        old?.disconnect()
    }

    // MARK: 事件

    private func handleEvent(_ event: PTPEvent) {
        switch event.code {
        case PTPEventCode.devicePropChanged.rawValue:
            schedulePropertyRefresh()
        case PTPEventCode.objectAdded.rawValue:
            log("事件：相机新增文件 \(event.params.map { hex32($0) }.joined(separator: ","))")
        case PTPEventCode.capturedEvent.rawValue:
            log("事件：相机完成拍摄")
        default:
            log("事件：\(PTPEventCode.describe(event.code)) \(event.params.map { hex32($0) })")
        }
    }

    private func schedulePropertyRefresh() {
        refreshLock.lock()
        if refreshScheduled {
            refreshLock.unlock()
            return
        }
        refreshScheduled = true
        refreshLock.unlock()

        workQueue.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            guard let self else { return }
            defer {
                self.refreshLock.lock()
                self.refreshScheduled = false
                self.refreshLock.unlock()
            }
            guard let s = self.currentSession(), let props = try? s.refreshProperties() else { return }
            self.onMain {
                if self.currentSession() === s {
                    self.properties = props
                    self.refreshDerivedState()
                }
            }
        }
    }

    /// 在主线程调用。
    private func refreshDerivedState() {
        if let caps = currentSession()?.capabilities {
            supportsMovie = caps.supportsControl(PTPControlCode.movieRecToggle.rawValue)
                || caps.supportsControl(PTPControlCode.movieHold.rawValue)
        } else {
            supportsMovie = properties[PTPPropCode.movieRecordingState] != nil
        }
        if let v = properties[PTPPropCode.movieRecordingState]?.current.intValue {
            isRecordingMovie = v != 0
        }
    }

    // MARK: 属性读写

    /// 手动刷新全部相机属性（“相机参数”页的刷新按钮）。
    func requestPropertyRefresh() {
        workQueue.async { [weak self] in
            guard let self, let s = self.currentSession() else { return }
            do {
                let props = try s.refreshProperties()
                self.onMain {
                    if self.currentSession() === s {
                        self.properties = props
                        self.refreshDerivedState()
                        self.toast = "已刷新 \(props.count) 个属性"
                    }
                }
            } catch {
                self.log("刷新属性失败：\(error.localizedDescription)")
                self.onMain { self.toast = "刷新失败：\(error.localizedDescription)" }
            }
        }
    }

    func setProperty(code: UInt16, value: Int64) {
        workQueue.async { [weak self] in
            guard let self, let s = self.currentSession() else { return }
            do {
                try s.setProperty(code: code, value: value)
                self.log("设置 \(SonyPropertyFormat.name(for: code)) = \(value)")
                if let props = try? s.refreshProperties() {
                    self.onMain {
                        if self.currentSession() === s {
                            self.properties = props
                            self.refreshDerivedState()
                        }
                    }
                }
            } catch {
                self.log("设置失败：\(error.localizedDescription)")
                self.onMain { self.toast = "设置失败：\(error.localizedDescription)" }
            }
        }
    }

    // MARK: 实时取景

    func setLiveView(_ on: Bool) {
        onMain {
            self.isLiveViewOn = on
            if !on {
                self.liveViewImage = nil
                self.liveViewFPS = 0
            }
        }
        if on {
            startLiveViewTimer()
        } else {
            stopLiveViewTimer()
        }
    }

    private func startLiveViewTimer() {
        stopLiveViewTimer()
        frameCounter = FrameCounter()
        let timer = DispatchSource.makeTimerSource(queue: liveQueue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(66), leeway: .milliseconds(8))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            guard let s = self.currentSession() else { return }
            guard let data = try? s.getLiveViewFrame() else { return }
            guard let image = CGImage.decode(data) else { return }
            let fps = self.frameCounter.tick()
            self.onMain {
                guard self.isLiveViewOn else { return }
                self.liveViewImage = image
                self.liveViewFPS = fps
            }
        }
        lvTimer = timer
        timer.resume()
    }

    private func stopLiveViewTimer() {
        lvTimer?.setEventHandler {}
        lvTimer?.cancel()
        lvTimer = nil
    }

    // MARK: 对焦 / 拍摄 / 录像

    func halfPress(_ down: Bool) {
        ctrlQueue.async { [weak self] in
            guard let self, let s = self.currentSession() else { return }
            do {
                try s.halfPress(down)
            } catch {
                self.log("对焦控制失败：\(error.localizedDescription)")
            }
        }
    }

    func capture() {
        guard !isCapturing else { return }
        guard currentSession() != nil else { return }
        onMain {
            self.isCapturing = true
            self.captureStep = "准备拍摄…"
        }
        workQueue.async { [weak self] in
            guard let self else { return }
            guard let s = self.currentSession() else {
                self.onMain { self.isCapturing = false; self.captureStep = "" }
                return
            }
            do {
                let outcome = try s.captureStill { step in
                    self.onMain { self.captureStep = step }
                }
                if let jpeg = outcome.imageData {
                    if let img = CGImage.decode(jpeg, maxPixel: 1600) {
                        self.onMain {
                            self.lastCapturedPreview = img
                            self.lastCapturedDate = Date()
                        }
                    }
                    if self.autoSaveCaptured {
                        self.onMain { self.captureStep = "正在保存到相册…" }
                        let sem = DispatchSemaphore(value: 0)
                        var saveError: Error?
                        PhotoLibrarySaver.saveImageData(jpeg) { r in
                            if case .failure(let e) = r { saveError = e }
                            sem.signal()
                        }
                        if sem.wait(timeout: .now() + 30) == .success, saveError == nil {
                            self.onMain { self.captureStep = "已拍摄并保存到相册 ✓" }
                            self.log("拍摄成功并保存到相册（\(jpeg.count) 字节）")
                        } else {
                            let msg = saveError?.localizedDescription ?? "保存超时"
                            self.onMain { self.captureStep = "已拍摄，但保存失败：\(msg)" }
                            self.log("保存刚拍摄的照片失败：\(msg)")
                        }
                    } else {
                        self.onMain { self.captureStep = "已取回照片（未开启自动保存）" }
                        self.log("拍摄成功（\(jpeg.count) 字节），未自动保存")
                    }
                } else {
                    self.onMain { self.captureStep = "拍摄完成，但相机未通过 0xFFFFC001 返回照片" }
                    self.log("拍摄完成但未取回照片（虚拟句柄无数据）")
                }
            } catch {
                self.log("拍摄失败：\(error.localizedDescription)")
                self.onMain { self.captureStep = "拍摄失败：\(error.localizedDescription)" }
            }
            self.onMain { self.isCapturing = false }
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self] in
                guard let self, !self.isCapturing else { return }
                self.captureStep = ""
            }
        }
    }

    func toggleMovie() {
        workQueue.async { [weak self] in
            guard let self, let s = self.currentSession() else { return }
            do {
                try s.toggleMovieRecording()
                self.log("已发送录像切换指令")
                if let props = try? s.refreshProperties() {
                    self.onMain {
                        if self.currentSession() === s {
                            self.properties = props
                            self.refreshDerivedState()
                        }
                    }
                }
            } catch {
                self.log("录像控制失败：\(error.localizedDescription)")
                self.onMain { self.toast = error.localizedDescription }
            }
        }
    }

    func saveLastCapturedToPhotos() {
        // 最近一张只保留了预览图；如需原图，重新通过虚拟句柄取回。
        workQueue.async { [weak self] in
            guard let self, let s = self.currentSession() else { return }
            if let d = try? s.fetchCapturedImage() {
                let sem = DispatchSemaphore(value: 0)
                PhotoLibrarySaver.saveImageData(d) { _ in sem.signal() }
                _ = sem.wait(timeout: .now() + 30)
                self.onMain { self.toast = "已保存到相册" }
            }
        }
    }

    // MARK: 相册（相机存储卡）

    func loadGallery() {
        guard !galleryLoading else { return }
        guard currentSession() != nil else { return }
        onMain {
            self.galleryLoading = true
            self.galleryStatus = "正在读取相机存储卡…"
        }
        workQueue.async { [weak self] in
            guard let self else { return }
            guard let s = self.currentSession() else {
                self.onMain { self.galleryLoading = false }
                return
            }
            do {
                var ids = try s.getStorageIDs()
                if ids.isEmpty { ids = [0x00010001] }
                var handles: [UInt32] = []
                for id in ids {
                    if let hs = try? s.getObjectHandles(storageID: id) {
                        handles.append(contentsOf: hs)
                    }
                }
                var seen = Set<UInt32>()
                let unique = handles.filter { seen.insert($0).inserted }
                var infos: [PTPObjectInfo] = []
                for h in unique.reversed() {
                    if let i = try? s.getObjectInfo(handle: h),
                       !i.filename.isEmpty, i.associationType == 0 {
                        infos.append(i)
                    }
                }
                self.onMain {
                    if self.currentSession() === s {
                        self.galleryItems = infos
                        self.galleryStatus = infos.isEmpty
                            ? "未发现文件。请确认相机处于“发送到智能手机”模式，或该模式允许浏览存储卡。"
                            : "共 \(infos.count) 个文件（新 → 旧）"
                        self.galleryLoading = false
                    }
                }
            } catch {
                self.log("读取存储卡失败：\(error.localizedDescription)")
                self.onMain {
                    self.galleryStatus = "读取失败：\(error.localizedDescription)"
                    self.galleryLoading = false
                }
            }
        }
    }

    /// 下载 JPEG 并生成放大的预览图（详情页使用）。
    func loadPreviewImage(for item: PTPObjectInfo, maxPixel: Int = 1400, completion: @escaping (CGImage?) -> Void) {
        thumbQueue.async { [weak self] in
            guard let self else { return }
            guard let s = self.currentSession() else {
                self.onMain { completion(nil) }
                return
            }
            var image: CGImage?
            if item.isJPEG, item.compressedSize > 0, item.compressedSize <= 24 * 1024 * 1024,
               let d = try? s.getObject(handle: item.handle, timeout: 30) {
                image = CGImage.decode(d, maxPixel: maxPixel)
            }
            self.onMain { completion(image) }
        }
    }

    func loadThumbnail(for item: PTPObjectInfo) {
        if thumbnails[item.handle] != nil || thumbLoading.contains(item.handle) { return }
        onMain { _ = self.thumbLoading.insert(item.handle) }
        thumbQueue.async { [weak self] in
            guard let self else { return }
            var image: CGImage?
            if let s = self.currentSession(), let d = try? s.getThumb(handle: item.handle) {
                image = CGImage.decode(d, maxPixel: 480)
            }
            self.onMain {
                _ = self.thumbLoading.remove(item.handle)
                if let image { self.thumbnails[item.handle] = image }
            }
        }
    }

    func downloadAndSave(_ items: [PTPObjectInfo]) {
        guard !items.isEmpty else { return }
        guard currentSession() != nil else { return }
        for it in items {
            onMain { self.transfers[it.handle] = TransferStatus(progress: 0, state: .running) }
        }
        workQueue.async { [weak self] in
            guard let self else { return }
            for item in items {
                guard let s = self.currentSession() else { break }
                do {
                    let data = try s.downloadObject(handle: item.handle, expectedSize: item.compressedSize) { p in
                        self.onMain {
                            self.transfers[item.handle] = TransferStatus(progress: p, state: .running)
                        }
                    }
                    if item.isJPEG || item.formatLabel == "HEIF" {
                        let sem = DispatchSemaphore(value: 0)
                        var saveError: Error?
                        PhotoLibrarySaver.saveImageData(data) { r in
                            if case .failure(let e) = r { saveError = e }
                            sem.signal()
                        }
                        if sem.wait(timeout: .now() + 30) == .success, saveError == nil {
                            self.onMain { self.transfers[item.handle] = TransferStatus(progress: 1, state: .done) }
                            self.log("已下载并保存到相册：\(item.filename)（\(data.count) 字节）")
                        } else {
                            let msg = saveError?.localizedDescription ?? "保存超时"
                            self.onMain { self.transfers[item.handle] = TransferStatus(progress: 1, state: .failed(msg)) }
                            self.log("保存失败：\(item.filename) \(msg)")
                        }
                    } else {
                        // RAW / 视频等：写入 App 的“文稿”目录（可在“文件”App 中查看）
                        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                        let url = dir.appendingPathComponent(item.filename)
                        try data.write(to: url, options: .atomic)
                        self.onMain { self.transfers[item.handle] = TransferStatus(progress: 1, state: .done) }
                        self.log("已下载 \(item.filename) 到「文件」App → 我的 iPhone → Alpha Remote（\(data.count) 字节）")
                    }
                } catch {
                    self.log("下载失败：\(item.filename) \(error.localizedDescription)")
                    self.onMain {
                        self.transfers[item.handle] = TransferStatus(progress: 0, state: .failed(error.localizedDescription))
                    }
                }
            }
        }
    }

    // MARK: 便捷读取

    /// 常用快捷设置键：按优先级返回相机实际提供的属性码。
    func primaryPropertyCode(for kind: QuickSettingKind) -> UInt16? {
        for code in kind.candidateCodes where properties[code] != nil {
            return code
        }
        return nil
    }

    var quickSettings: [QuickSetting] {
        var out: [QuickSetting] = []
        for kind in QuickSettingKind.allCases {
            if let code = primaryPropertyCode(for: kind), let prop = properties[code] {
                out.append(QuickSetting(kind: kind, property: prop))
            }
        }
        return out
    }
}

enum QuickSettingKind: String, CaseIterable, Identifiable {
    case aperture
    case shutter
    case iso
    case exposureComp
    case whiteBalance

    var id: String { rawValue }

    var title: String {
        switch self {
        case .aperture: return "光圈"
        case .shutter: return "快门"
        case .iso: return "ISO"
        case .exposureComp: return "曝光补偿"
        case .whiteBalance: return "白平衡"
        }
    }

    var candidateCodes: [UInt16] {
        switch self {
        case .aperture: return [PTPPropCode.fNumber]
        case .shutter: return [PTPPropCode.shutterSpeed, PTPPropCode.shutterSpeedValue]
        case .iso: return [PTPPropCode.iso, PTPPropCode.isoCurrent]
        case .exposureComp: return [PTPPropCode.exposureBiasCompensation]
        case .whiteBalance: return [PTPPropCode.whiteBalance]
        }
    }
}

struct QuickSetting: Identifiable {
    let kind: QuickSettingKind
    let property: SonyProperty
    var id: UInt16 { property.code }
}

// MARK: - 帧率统计

final class FrameCounter {
    private var times: [TimeInterval] = []

    func tick() -> Double {
        let now = Date().timeIntervalSinceReferenceDate
        times.append(now)
        while let first = times.first, now - first > 2.0 {
            times.removeFirst()
        }
        guard times.count > 1, let first = times.first, let last = times.last, last > first else { return 0 }
        return Double(times.count - 1) / (last - first)
    }
}

// MARK: - CGImage 解码

extension CGImage {
    static func decode(_ data: Data, maxPixel: Int? = nil) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        var options: [CFString: Any] = [kCGImageSourceShouldCacheImmediately: true]
        if let maxPixel {
            options[kCGImageSourceCreateThumbnailFromImageAlways] = true
            options[kCGImageSourceThumbnailMaxPixelSize] = maxPixel
            options[kCGImageSourceCreateThumbnailWithTransform] = true
            return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        }
        return CGImageSourceCreateImageAtIndex(source, 0, options as CFDictionary)
    }
}