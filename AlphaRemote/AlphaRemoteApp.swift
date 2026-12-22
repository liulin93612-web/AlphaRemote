//
//  AlphaRemoteApp.swift
//  AlphaRemote
//
//  App 入口：创建全局 CameraStore，五个标签页共用同一个连接。
//

import SwiftUI

@main
struct AlphaRemoteApp: App {
    @StateObject private var store = CameraStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .preferredColorScheme(.dark)
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var store: CameraStore
    @State private var selectedTab: Int = 0

    var body: some View {
        TabView(selection: $selectedTab) {
            ConnectView()
                .tabItem { Label("连接", systemImage: "wifi") }
                .tag(0)
            RemoteView()
                .tabItem { Label("遥控拍摄", systemImage: "camera.aperture") }
                .tag(1)
            GalleryView()
                .tabItem { Label("相册传输", systemImage: "photo.on.rectangle.angled") }
                .tag(2)
            PropertiesView()
                .tabItem { Label("相机参数", systemImage: "slider.horizontal.3") }
                .tag(3)
            LogView()
                .tabItem { Label("日志", systemImage: "text.alignleft") }
                .tag(4)
        }
        .tint(Theme.orange)
        .overlay(alignment: .top) {
            ToastOverlay(text: store.toast)
        }
    }
}

/// 顶部短暂提示（来自 store.toast）。
struct ToastOverlay: View {
    @EnvironmentObject private var store: CameraStore
    let text: String

    var body: some View {
        if !text.isEmpty {
            Text(text)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Color.black.opacity(0.85), in: Capsule())
                .overlay(Capsule().stroke(Theme.orange.opacity(0.5), lineWidth: 1))
                .padding(.top, 8)
                .transition(.opacity)
                .onAppear {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.4) {
                        store.clearToastIfNeeded(text)
                    }
                }
        }
    }
}