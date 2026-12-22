//
//  ConnectView.swift
//  AlphaRemote
//
//  “连接”页：连接引导、相机 IP 输入、连接状态与相机信息。
//

import SwiftUI
#if os(iOS)
import UIKit
#endif

struct ConnectView: View {
    @EnvironmentObject var store: CameraStore
    @AppStorage("cameraHost") private var cameraHost: String = "192.168.122.1"

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.bg.ignoresSafeArea()
                ScrollView {
                    VStack(spacing: 14) {
                        header
                        statusCard
                        if store.phase.isConnected {
                            connectedCard
                            disconnectButton
                        } else {
                            inputCard
                            guideCard
                        }
                    }
                    .padding(16)
                    .padding(.bottom, 28)
                }
            }
            .navigationTitle("Alpha Remote")
        }
    }

    // MARK: 头部

    private var header: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(
                        LinearGradient(colors: [Theme.orange, Color(red: 0.85, green: 0.20, blue: 0.05)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
                    )
                    .frame(width: 58, height: 58)
                Image(systemName: "camera.aperture")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundColor(.black)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("Alpha Remote").font(.system(size: 24, weight: .bold)).foregroundColor(.white)
                Text("索尼相机 Wi‑Fi 遥控拍摄与照片传输")
                    .font(.system(size: 13))
                    .foregroundColor(Theme.textDim)
            }
            Spacer()
        }
        .padding(.top, 4)
    }

    // MARK: 状态卡片

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch store.phase {
            case .disconnected:
                HStack(spacing: 8) {
                    Circle().fill(Theme.textDim).frame(width: 9, height: 9)
                    Text("未连接").font(.system(size: 16, weight: .semibold))
                }
                Text("按下方步骤把 iPhone 加入相机的 Wi‑Fi，然后点“连接”。")
                    .font(.system(size: 13)).foregroundColor(Theme.textDim)

            case .connecting(let message):
                HStack(spacing: 10) {
                    ProgressView().tint(Theme.orange)
                    Text(message).font(.system(size: 15, weight: .medium))
                }
                Text("若一直停在这里：确认已连接相机 Wi‑Fi，且相机停留在拍摄界面（不要停在 Wi‑Fi 信息页）。")
                    .font(.system(size: 12)).foregroundColor(Theme.textDim)

            case .connected:
                HStack(spacing: 8) {
                    Circle().fill(Theme.green).frame(width: 9, height: 9)
                    Text("已连接").font(.system(size: 16, weight: .semibold))
                    Spacer()
                    StatusPill(text: "PTP/IP · 15740", color: Theme.green)
                }
                Text("现在可以到「遥控拍摄」开启实时取景并拍照，或到「相册传输」读取相机里的照片。")
                    .font(.system(size: 13)).foregroundColor(Theme.textDim)

            case .failed(let message):
                HStack(spacing: 8) {
                    Circle().fill(Theme.red).frame(width: 9, height: 9)
                    Text("连接失败").font(.system(size: 16, weight: .semibold))
                }
                Text(message).font(.system(size: 13)).foregroundColor(Theme.textDim)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .cardStyle()
    }

    // MARK: 输入卡片

    private var inputCard: some View {
        VStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text("相机 IP 地址").font(.system(size: 13, weight: .medium)).foregroundColor(Theme.textDim)
                TextField("192.168.122.1", text: $cameraHost)
                    .font(.system(size: 18, weight: .semibold, design: .monospaced))
                    .foregroundColor(.white)
                    .disableAutocorrection(true)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 11)
                    .background(Theme.card2, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                Text("大多数机型为 192.168.122.1；部分老机型为 192.168.0.1。不确定时直接点“自动探测”。")
                    .font(.system(size: 11)).foregroundColor(Theme.textDim)
            }

            HStack(spacing: 10) {
                Button {
                    store.connect(host: cameraHost)
                } label: {
                    Text("连接")
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(store.phase.isBusy)

                Button {
                    store.probeAndConnect(preferred: cameraHost)
                } label: {
                    Text("自动探测")
                }
                .buttonStyle(SecondaryButtonStyle())
                .frame(width: 108)
                .disabled(store.phase.isBusy)
            }

            #if os(iOS)
            Button {
                openWiFiSettings()
            } label: {
                Label("打开系统设置（无线局域网）", systemImage: "wifi")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(Theme.orange)
            }
            .padding(.top, 2)
            #endif
        }
        .cardStyle()
    }

    // MARK: 已连接信息卡片

    private var connectedCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            infoRow("相机型号", store.cameraModel.isEmpty ? "—" : store.cameraModel)
            infoRow("相机地址", "\(store.cameraHost):15740")
            infoRow("固件版本", store.deviceVersion.isEmpty ? "—" : store.deviceVersion)
            infoRow("已读取属性", "\(store.properties.count) 项")
            infoRow("录像控制", store.supportsMovie ? "支持" : "相机未声明")
            Divider().background(Color.white.opacity(0.08))
            Text("提示：相机屏幕上的照片浏览/传输也可以直接在本 App 的「相册传输」页完成（需相机切到“发送到智能手机”模式）。")
                .font(.system(size: 12)).foregroundColor(Theme.textDim)
                .fixedSize(horizontal: false, vertical: true)
        }
        .cardStyle()
    }

    private func infoRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).font(.system(size: 13)).foregroundColor(Theme.textDim)
            Spacer()
            Text(value).font(.system(size: 14, weight: .semibold, design: .monospaced)).foregroundColor(.white)
        }
    }

    private var disconnectButton: some View {
        Button {
            store.disconnect()
        } label: {
            Text("断开连接")
        }
        .buttonStyle(SecondaryButtonStyle())
    }

    // MARK: 引导卡片

    private var guideCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("连接相机三步").font(.system(size: 16, weight: .bold)).foregroundColor(.white)

            GuideStep(index: 1, title: "在相机上开启无线功能",
                      detail: "遥控拍摄：MENU → 网络 → [智能手机连接] 或 [连接/遥控拍摄] → 选择“遥控拍摄 / Remote Shooting”并开启。\n只传照片：选择“发送到智能手机 / Send to Smartphone”。\n相机屏幕会显示 SSID（如 DIRECT-xxxx:ILCE-7M4）与密码。")

            GuideStep(index: 2, title: "把 iPhone 加入相机 Wi‑Fi",
                      detail: "打开 iPhone「设置 → 无线局域网」，加入相机显示的 SSID，输入相机屏幕上的密码。系统提示“无互联网”时选择“仍要使用无线局域网”。")

            GuideStep(index: 3, title: "回到本 App 连接",
                      detail: "点上方“连接”（或“自动探测”）。首次连接会弹出“本地网络”权限，请选择允许。")

            Divider().background(Color.white.opacity(0.08))

            Text("说明：本 App 通过 PTP/IP（TCP 15740）与相机通信，支持 Sony 相机“遥控拍摄”和“发送到智能手机”两种 Wi‑Fi 模式。能否使用某项功能取决于机型、固件与当前相机模式。")
                .font(.system(size: 12)).foregroundColor(Theme.textDim)
                .fixedSize(horizontal: false, vertical: true)
        }
        .cardStyle()
    }

    #if os(iOS)
    private func openWiFiSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }
    #endif
}