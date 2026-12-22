//
//  Theme.swift
//  AlphaRemote
//
//  视觉主题与通用小组件。
//

import SwiftUI

enum Theme {
    static let orange = Color(red: 1.00, green: 0.42, blue: 0.00)
    static let bg = Color(red: 0.055, green: 0.055, blue: 0.062)
    static let card = Color(red: 0.115, green: 0.115, blue: 0.125)
    static let card2 = Color(red: 0.17, green: 0.17, blue: 0.19)
    static let textDim = Color(white: 0.62)
    static let green = Color(red: 0.20, green: 0.82, blue: 0.45)
    static let red = Color(red: 0.95, green: 0.28, blue: 0.25)
    static let yellow = Color(red: 0.98, green: 0.78, blue: 0.22)
}

extension View {
    func cardStyle(padding: CGFloat = 14) -> some View {
        self
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// 让 CGImage 在 SwiftUI 中显示（跨 iOS / macOS，不依赖 UIImage）。
struct CGImageView: View {
    let image: CGImage

    var body: some View {
        Image(decorative: image, scale: 1, orientation: .up)
            .resizable()
            .scaledToFit()
    }
}

struct StatusPill: View {
    let text: String
    let color: Color

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(text)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.white)
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Theme.card2, in: Capsule())
    }
}

struct TagChip: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold, design: .monospaced))
            .foregroundColor(.white.opacity(0.9))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

struct PrimaryButtonStyle: ButtonStyle {
    var color: Color = Theme.orange
    var paddingVertical: CGFloat = 14
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 16, weight: .semibold))
            .foregroundColor(.black)
            .frame(maxWidth: .infinity)
            .padding(.vertical, paddingVertical)
            .background(
                color.opacity(isEnabled ? (configuration.isPressed ? 0.72 : 1.0) : 0.35),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .medium))
            .foregroundColor(.white.opacity(isEnabled ? 1 : 0.4))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 13)
            .background(
                Theme.card2.opacity(configuration.isPressed ? 0.55 : 1.0),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
    }
}

/// 引导步骤行。
struct GuideStep: View {
    let index: Int
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(index)")
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .foregroundColor(.black)
                .frame(width: 22, height: 22)
                .background(Theme.orange, in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 14, weight: .semibold)).foregroundColor(.white)
                Text(detail).font(.system(size: 13)).foregroundColor(Theme.textDim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }
}