//
//  RemoteView.swift
//  AlphaRemote
//
//  “遥控拍摄”页：实时取景、快捷参数、半按 AF、快门、录像、最近一张照片。
//

import SwiftUI

struct RemoteView: View {
    @EnvironmentObject var store: CameraStore
    @State private var picker: SonyProperty?
    @State private var afPressed = false
    @State private var showLastShot = false

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.bg.ignoresSafeArea()
                if store.phase.isConnected {
                    ScrollView {
                        VStack(spacing: 14) {
                            topBar
                            liveViewArea
                            captureStatus
                            quickSettingsRow
                            controlBar
                            movieRow
                            autoSaveRow
                        }
                        .padding(14)
                        .padding(.bottom, 26)
                    }
                } else {
                    notConnectedView
                }
            }
            .navigationTitle("遥控拍摄")
        }
        .sheet(item: $picker) { prop in
            PropertyPickerSheet(property: prop)
                .environmentObject(store)
        }
        .sheet(isPresented: $showLastShot) {
            LastShotSheet()
                .environmentObject(store)
        }
    }

    // MARK: 未连接占位

    private var notConnectedView: some View {
        VStack(spacing: 14) {
            Image(systemName: "camera.aperture")
                .font(.system(size: 54, weight: .light))
                .foregroundColor(Theme.textDim)
            Text("尚未连接相机").font(.system(size: 18, weight: .semibold)).foregroundColor(.white)
            Text("请先到「连接」页加入相机 Wi‑Fi 并完成连接。")
                .font(.system(size: 13))
                .foregroundColor(Theme.textDim)
                .multilineTextAlignment(.center)
        }
        .padding(30)
    }

    // MARK: 顶栏

    private var topBar: some View {
        HStack(spacing: 8) {
            StatusPill(text: store.cameraModel.isEmpty ? "相机" : store.cameraModel, color: Theme.green)
            if store.isLiveViewOn && store.liveViewImage != nil {
                StatusPill(text: String(format: "%.1f fps", store.liveViewFPS), color: Theme.orange)
            }
            if store.isRecordingMovie {
                StatusPill(text: "录像中", color: Theme.red)
            }
            Spacer()
            if let date = store.lastCapturedDate {
                Text(date, style: .time)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundColor(Theme.textDim)
            }
        }
    }

    // MARK: 实时取景

    private var liveViewArea: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.black)

            if let image = store.liveViewImage {
                CGImageView(image: image)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            } else {
                VStack(spacing: 10) {
                    Image(systemName: store.isLiveViewOn ? "hourglass" : "video.slash")
                        .font(.system(size: 36, weight: .light))
                        .foregroundColor(Theme.textDim)
                    Text(store.isLiveViewOn
                         ? (store.isCapturing ? "拍摄中…" : "等待实时取景画面…")
                         : "实时取景已关闭")
                        .font(.system(size: 14))
                        .foregroundColor(Theme.textDim)
                    if !store.isLiveViewOn {
                        Text("点右下角“开启取景”。相机需停在拍摄界面。")
                            .font(.system(size: 11))
                            .foregroundColor(Theme.textDim.opacity(0.8))
                    }
                }
                .padding(20)
            }
        }
        .aspectRatio(3.0 / 2.0, contentMode: .fit)
        .frame(maxWidth: .infinity)
        .overlay(alignment: .topLeading) {
            if store.isLiveViewOn && store.liveViewImage != nil {
                HStack(spacing: 6) {
                    Circle().fill(Theme.red).frame(width: 8, height: 8)
                    Text("LIVE").font(.system(size: 11, weight: .bold, design: .monospaced)).foregroundColor(.white)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(Color.black.opacity(0.55), in: Capsule())
                .padding(10)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            Button {
                store.setLiveView(!store.isLiveViewOn)
            } label: {
                Label(store.isLiveViewOn ? "关闭取景" : "开启取景",
                      systemImage: store.isLiveViewOn ? "stop.fill" : "play.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color.black.opacity(0.62), in: Capsule())
            }
            .buttonStyle(.plain)
            .padding(10)
        }
        .overlay(alignment: .bottomLeading) {
            if store.isCapturing {
                HStack(spacing: 6) {
                    ProgressView().tint(Theme.orange).scaleEffect(0.7)
                    Text(store.captureStep.isEmpty ? "拍摄中…" : store.captureStep)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.white)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.black.opacity(0.62), in: Capsule())
                .padding(10)
            }
        }
    }

    // MARK: 拍摄状态提示

    @ViewBuilder
    private var captureStatus: some View {
        if store.isCapturing || !store.captureStep.isEmpty {
            HStack(spacing: 8) {
                Image(systemName: store.isCapturing ? "camera.fill" : "checkmark.circle.fill")
                    .foregroundColor(store.isCapturing ? Theme.orange : Theme.green)
                Text(store.captureStep.isEmpty ? "拍摄中…" : store.captureStep)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(.white)
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    // MARK: 快捷参数

    private var quickSettingsRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(store.quickSettings) { qs in
                    Button {
                        picker = qs.property
                    } label: {
                        QuickTile(title: qs.kind.title,
                                  value: qs.property.displayValue,
                                  writable: qs.property.isWritable)
                    }
                    .buttonStyle(.plain)
                }
                if store.quickSettings.isEmpty {
                    Text("相机未上报可调参数")
                        .font(.system(size: 13))
                        .foregroundColor(Theme.textDim)
                        .padding(.vertical, 12)
                }
            }
            .padding(.horizontal, 1)
        }
    }

    // MARK: 拍摄控制

    private var controlBar: some View {
        HStack(alignment: .center, spacing: 26) {
            // 半按 AF（按住生效，松开关闭）
            VStack(spacing: 6) {
                Text("AF")
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                    .foregroundColor(afPressed ? .black : .white)
                    .frame(width: 58, height: 58)
                    .background(
                        afPressed ? Theme.orange : Theme.card2,
                        in: Circle()
                    )
                    .overlay(
                        Circle().stroke(afPressed ? Theme.orange : Color.white.opacity(0.22), lineWidth: 2)
                    )
                    .scaleEffect(afPressed ? 0.94 : 1.0)
                Text("按住对焦").font(.system(size: 11)).foregroundColor(Theme.textDim)
            }
            .contentShape(Circle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        if !afPressed {
                            afPressed = true
                            store.halfPress(true)
                        }
                    }
                    .onEnded { _ in
                        afPressed = false
                        store.halfPress(false)
                    }
            )

            // 快门
            VStack(spacing: 6) {
                Button {
                    store.capture()
                } label: {
                    ZStack {
                        Circle()
                            .stroke(Color.white.opacity(store.isCapturing ? 0.3 : 0.9), lineWidth: 4)
                            .frame(width: 82, height: 82)
                        Circle()
                            .fill(store.isCapturing ? Theme.orange.opacity(0.5) : Color.white)
                            .frame(width: 66, height: 66)
                        if store.isCapturing {
                            ProgressView().tint(.black)
                        }
                    }
                }
                .buttonStyle(.plain)
                .disabled(store.isCapturing)
                Text("快门").font(.system(size: 11, weight: .medium)).foregroundColor(Theme.textDim)
            }

            // 最近一张
            VStack(spacing: 6) {
                Button {
                    if store.lastCapturedPreview != nil { showLastShot = true }
                } label: {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Theme.card2)
                            .frame(width: 58, height: 58)
                        if let preview = store.lastCapturedPreview {
                            CGImageView(image: preview)
                                .frame(width: 58, height: 58)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        } else {
                            Image(systemName: "photo")
                                .font(.system(size: 20))
                                .foregroundColor(Theme.textDim)
                        }
                    }
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(Color.white.opacity(0.12), lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
                Text("最近一张").font(.system(size: 11)).foregroundColor(Theme.textDim)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }

    // MARK: 录像

    @ViewBuilder
    private var movieRow: some View {
        if store.supportsMovie {
            Button {
                store.toggleMovie()
            } label: {
                HStack(spacing: 8) {
                    if store.isRecordingMovie {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(Theme.red)
                            .frame(width: 14, height: 14)
                    } else {
                        Circle()
                            .fill(Theme.red)
                            .frame(width: 14, height: 14)
                    }
                    Text(store.isRecordingMovie ? "停止录像" : "开始录像")
                }
            }
            .buttonStyle(SecondaryButtonStyle())
        }
    }

    // MARK: 自动保存

    private var autoSaveRow: some View {
        Toggle(isOn: $store.autoSaveCaptured) {
            VStack(alignment: .leading, spacing: 2) {
                Text("拍完自动保存到相册").font(.system(size: 14, weight: .medium)).foregroundColor(.white)
                Text("关闭后可用“最近一张”手动保存；RAW 与视频始终保存到“文件”App 的 Alpha Remote 文件夹。")
                    .font(.system(size: 11))
                    .foregroundColor(Theme.textDim)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .tint(Theme.orange)
        .cardStyle()
    }
}

// MARK: - 快捷参数磁贴

struct QuickTile: View {
    let title: String
    let value: String
    let writable: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                Text(title).font(.system(size: 11, weight: .medium)).foregroundColor(Theme.textDim)
                if !writable {
                    Image(systemName: "lock.fill").font(.system(size: 8)).foregroundColor(Theme.textDim)
                }
            }
            Text(value)
                .font(.system(size: 16, weight: .bold, design: .rounded))
                .foregroundColor(writable ? .white : Theme.textDim)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .frame(width: 92, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.white.opacity(0.07), lineWidth: 1)
        )
    }
}

// MARK: - 最近一张照片弹窗

struct LastShotSheet: View {
    @EnvironmentObject var store: CameraStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.bg.ignoresSafeArea()
                VStack(spacing: 16) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.black)
                        if let preview = store.lastCapturedPreview {
                            CGImageView(image: preview)
                                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        } else {
                            Text("暂无照片").foregroundColor(Theme.textDim)
                        }
                    }
                    .aspectRatio(3.0 / 2.0, contentMode: .fit)

                    if let date = store.lastCapturedDate {
                        Text(date.formatted(date: .abbreviated, time: .standard))
                            .font(.system(size: 13))
                            .foregroundColor(Theme.textDim)
                    }

                    Button("保存到相册") {
                        store.saveLastCapturedToPhotos()
                    }
                    .buttonStyle(PrimaryButtonStyle())

                    Spacer()
                }
                .padding(16)
            }
            .navigationTitle("最近一张")
            .toolbar {
                ToolbarItem(placement: .automatic) {
                    Button("关闭") { dismiss() }.foregroundColor(Theme.orange)
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}