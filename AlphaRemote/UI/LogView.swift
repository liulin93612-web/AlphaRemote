//
//  LogView.swift
//  AlphaRemote
//
//  “日志”页：诊断日志（连接握手、属性读写、拍摄步骤等），支持复制与清空。
//

import SwiftUI
#if os(iOS)
import UIKit
#endif

struct LogView: View {
    @EnvironmentObject var store: CameraStore

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.bg.ignoresSafeArea()
                if store.logs.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "text.alignleft")
                            .font(.system(size: 44, weight: .light))
                            .foregroundColor(Theme.textDim)
                        Text("暂无日志").font(.system(size: 16, weight: .semibold)).foregroundColor(.white)
                        Text("连接相机、调节参数、拍摄或传输时，这里会记录每一步的协议交互。")
                            .font(.system(size: 13))
                            .foregroundColor(Theme.textDim)
                            .multilineTextAlignment(.center)
                    }
                    .padding(30)
                } else {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 3) {
                                ForEach(Array(store.logs.enumerated()), id: \.offset) { index, line in
                                    Text(line)
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundColor(Color(white: 0.86))
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .textSelection(.enabled)
                                        .id(index)
                                }
                            }
                            .padding(12)
                        }
                        .onChange(of: store.logs.count) { count in
                            guard count > 0 else { return }
                            withAnimation(.easeOut(duration: 0.15)) {
                                proxy.scrollTo(count - 1, anchor: .bottom)
                            }
                        }
                    }
                }
            }
            .navigationTitle("诊断日志")
            .toolbar {
                ToolbarItem(placement: .automatic) {
                    HStack(spacing: 14) {
                        Button("复制") { copyLogs() }
                            .foregroundColor(Theme.orange)
                            .disabled(store.logs.isEmpty)
                        Button("清空") { store.clearLogs() }
                            .foregroundColor(Theme.textDim)
                            .disabled(store.logs.isEmpty)
                    }
                }
            }
        }
    }

    private func copyLogs() {
        #if os(iOS)
        UIPasteboard.general.string = store.logs.joined(separator: "\n")
        #endif
    }
}