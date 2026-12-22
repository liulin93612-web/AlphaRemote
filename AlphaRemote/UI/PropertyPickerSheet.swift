//
//  PropertyPickerSheet.swift
//  AlphaRemote
//
//  属性选择弹窗：枚举属性显示为选项列表，区间属性显示为步进调节。
//

import SwiftUI

struct PropertyPickerSheet: View {
    @EnvironmentObject var store: CameraStore
    @Environment(\.dismiss) private var dismiss
    let property: SonyProperty

    private var options: [Int64] { property.options }

    private var liveProperty: SonyProperty {
        store.properties[property.code] ?? property
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.bg.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        header
                        if !liveProperty.isWritable {
                            Text("此属性当前不可写（只读，或相机当前模式不允许修改）。")
                                .font(.system(size: 13))
                                .foregroundColor(Theme.yellow)
                        } else if options.isEmpty {
                            stepperPanel
                        } else {
                            optionList
                        }
                    }
                    .padding(16)
                }
            }
            .navigationTitle(property.name)
            .toolbar {
                ToolbarItem(placement: .automatic) {
                    Button("完成") { dismiss() }
                        .foregroundColor(Theme.orange)
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(liveProperty.displayValue)
                .font(.system(size: 34, weight: .bold, design: .rounded))
                .foregroundColor(Theme.orange)
            Text("属性 0x\(hex16(property.code)) · \(property.name)")
                .font(.system(size: 12, design: .monospaced))
                .foregroundColor(Theme.textDim)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }

    // MARK: 枚举选项

    private var optionList: some View {
        let columns = [GridItem(.adaptive(minimum: 108), spacing: 8)]
        return LazyVGrid(columns: columns, spacing: 8) {
            ForEach(options, id: \.self) { value in
                let isCurrent = liveProperty.current.intValue == value
                Button {
                    store.setProperty(code: property.code, value: value)
                    dismiss()
                } label: {
                    Text(label(for: value))
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .foregroundColor(isCurrent ? .black : .white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .padding(.horizontal, 8)
                        .background(
                            isCurrent ? Theme.orange : Theme.card2,
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                        )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func label(for value: Int64) -> String {
        SonyPropertyFormat.display(code: property.code, value: .int(value), property: property)
    }

    // MARK: 区间步进

    private var stepperPanel: some View {
        let lo = property.rangeMin ?? liveProperty.current.intValue ?? 0
        let hi = property.rangeMax ?? lo
        let step = max(property.rangeStep ?? 1, 1)
        let current = liveProperty.current.intValue ?? lo
        return VStack(spacing: 16) {
            HStack(spacing: 24) {
                Button {
                    adjust(current: current, delta: -step, lo: lo, hi: hi)
                } label: {
                    Image(systemName: "minus.circle.fill")
                        .font(.system(size: 44))
                        .foregroundColor(current > lo ? Theme.orange : Theme.card2)
                }
                .buttonStyle(.plain)
                .disabled(current <= lo)

                Spacer()

                VStack(spacing: 4) {
                    Text(liveProperty.displayValue)
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                        .foregroundColor(.white)
                    Text("范围 \(label(for: lo)) … \(label(for: hi)) · 步进 \(step)")
                        .font(.system(size: 11))
                        .foregroundColor(Theme.textDim)
                }

                Spacer()

                Button {
                    adjust(current: current, delta: step, lo: lo, hi: hi)
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 44))
                        .foregroundColor(current < hi ? Theme.orange : Theme.card2)
                }
                .buttonStyle(.plain)
                .disabled(current >= hi)
            }
            .cardStyle()
        }
    }

    private func adjust(current: Int64, delta: Int64, lo: Int64, hi: Int64) {
        let next = min(max(current + delta, lo), hi)
        guard next != current else { return }
        store.setProperty(code: property.code, value: next)
    }
}