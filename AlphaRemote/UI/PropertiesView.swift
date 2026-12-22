//
//  PropertiesView.swift
//  AlphaRemote
//
//  “相机参数”页：列出从相机读取到的全部属性；可写属性点击后弹窗修改，只读属性仅展示。
//

import SwiftUI

struct PropertiesView: View {
    @EnvironmentObject var store: CameraStore
    @State private var picker: SonyProperty?

    private var allProperties: [SonyProperty] {
        store.properties.values.sorted { $0.code < $1.code }
    }

    private var writable: [SonyProperty] {
        allProperties.filter { $0.isWritable }
    }

    private var readonly: [SonyProperty] {
        allProperties.filter { !$0.isWritable && $0.isAvailable }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.bg.ignoresSafeArea()
                if !store.phase.isConnected {
                    placeholder("slider.horizontal.3", "尚未连接相机", "连接后这里会列出相机上报的全部参数。")
                } else if allProperties.isEmpty {
                    placeholder("slider.horizontal.3", "暂无参数", "点右上角“刷新”重新读取相机属性。")
                } else {
                    List {
                        Section {
                            ForEach(writable) { prop in
                                PropRow(property: prop, showsChevron: true)
                                    .contentShape(Rectangle())
                                    .onTapGesture { picker = prop }
                            }
                        } header: {
                            sectionHeader("可调整", count: writable.count)
                        }

                        Section {
                            ForEach(readonly) { prop in
                                PropRow(property: prop, showsChevron: false)
                            }
                        } header: {
                            sectionHeader("只读 / 状态", count: readonly.count)
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .environment(\.defaultMinListRowHeight, 40)
                }
            }
            .navigationTitle("相机参数")
            .toolbar {
                ToolbarItem(placement: .automatic) {
                    Button {
                        store.requestPropertyRefresh()
                    } label: {
                        Label("刷新", systemImage: "arrow.clockwise")
                    }
                    .foregroundColor(Theme.orange)
                    .disabled(!store.phase.isConnected)
                }
            }
        }
        .sheet(item: $picker) { prop in
            PropertyPickerSheet(property: prop)
                .environmentObject(store)
        }
    }

    private func sectionHeader(_ title: String, count: Int) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text("\(count) 项").foregroundColor(Theme.textDim)
        }
        .font(.system(size: 12, weight: .semibold))
        .foregroundColor(.white)
        .textCase(nil)
    }

    private func placeholder(_ icon: String, _ title: String, _ detail: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 46, weight: .light))
                .foregroundColor(Theme.textDim)
            Text(title).font(.system(size: 17, weight: .semibold)).foregroundColor(.white)
            Text(detail).font(.system(size: 13)).foregroundColor(Theme.textDim).multilineTextAlignment(.center)
        }
        .padding(30)
    }
}

struct PropRow: View {
    let property: SonyProperty
    let showsChevron: Bool

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(property.name)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(.white)
                Text("0x\(hex16(property.code))")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(Theme.textDim)
            }
            Spacer()
            Text(property.displayValue)
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .foregroundColor(showsChevron ? Theme.orange : Color.white.opacity(0.85))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(maxWidth: 190, alignment: .trailing)
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(Theme.textDim)
            }
        }
        .listRowBackground(Theme.card)
        .listRowSeparatorTint(Color.white.opacity(0.06))
    }
}