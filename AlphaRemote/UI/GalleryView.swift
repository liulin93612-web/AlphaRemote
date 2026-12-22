//
//  GalleryView.swift
//  AlphaRemote
//
//  “相册传输”页：读取相机存储卡中的照片/视频列表，浏览缩略图，多选下载并保存。
//

import SwiftUI

struct GalleryView: View {
    @EnvironmentObject var store: CameraStore
    @State private var selectionMode = false
    @State private var selected: Set<UInt32> = []
    @State private var detailItem: PTPObjectInfo?

    private let columns = [
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8)
    ]

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.bg.ignoresSafeArea()
                if store.phase.isConnected {
                    content
                } else {
                    notConnectedView
                }
            }
            .navigationTitle("相册传输")
        }
        .sheet(item: $detailItem) { item in
            GalleryDetailSheet(item: item)
                .environmentObject(store)
        }
    }

    private var notConnectedView: some View {
        VStack(spacing: 14) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 50, weight: .light))
                .foregroundColor(Theme.textDim)
            Text("尚未连接相机").font(.system(size: 18, weight: .semibold)).foregroundColor(.white)
            Text("请先到「连接」页完成连接。\n建议相机切到“发送到智能手机 / Send to Smartphone”模式。")
                .font(.system(size: 13))
                .foregroundColor(Theme.textDim)
                .multilineTextAlignment(.center)
        }
        .padding(30)
    }

    private var content: some View {
        ScrollView {
            VStack(spacing: 12) {
                topBar

                if store.galleryLoading && store.galleryItems.isEmpty {
                    VStack(spacing: 10) {
                        ProgressView().tint(Theme.orange)
                        Text(store.galleryStatus.isEmpty ? "正在读取相机中的照片…" : store.galleryStatus)
                            .font(.system(size: 13))
                            .foregroundColor(Theme.textDim)
                    }
                    .padding(.top, 60)
                } else if store.galleryItems.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "tray")
                            .font(.system(size: 34, weight: .light))
                            .foregroundColor(Theme.textDim)
                        Text("还没有读取到照片").font(.system(size: 14, weight: .medium)).foregroundColor(.white)
                        Text("点上方“读取相机中的照片”。JPEG / HEIF 会保存到系统相册；RAW（ARW）与视频会保存到「文件」App → 我的 iPhone → Alpha Remote。")
                            .font(.system(size: 12))
                            .foregroundColor(Theme.textDim)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 20)
                    }
                    .padding(.top, 40)
                } else {
                    LazyVGrid(columns: columns, spacing: 10) {
                        ForEach(store.galleryItems) { item in
                            GalleryCell(
                                item: item,
                                thumbnail: store.thumbnails[item.handle],
                                isLoading: store.thumbLoading.contains(item.handle),
                                selectionMode: selectionMode,
                                isSelected: selected.contains(item.handle),
                                transfer: store.transfers[item.handle]
                            )
                            .contentShape(Rectangle())
                            .onTapGesture { handleTap(item) }
                            .onAppear { store.loadThumbnail(for: item) }
                        }
                    }
                }

                if !store.galleryStatus.isEmpty && !(store.galleryLoading && store.galleryItems.isEmpty) {
                    Text(store.galleryStatus)
                        .font(.system(size: 12))
                        .foregroundColor(Theme.textDim)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 4)
                }
            }
            .padding(12)
            .padding(.bottom, 16)
        }
        .safeAreaInset(edge: .bottom) {
            if selectionMode {
                HStack(spacing: 12) {
                    Button {
                        selectionMode = false
                        selected.removeAll()
                    } label: {
                        Text("取消").font(.system(size: 15, weight: .medium)).foregroundColor(.white)
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 12)

                    Button {
                        let items = store.galleryItems.filter { selected.contains($0.handle) }
                        store.downloadAndSave(items)
                        selectionMode = false
                        selected.removeAll()
                    } label: {
                        Text(selected.isEmpty ? "保存所选到相册（0）" : "保存所选到相册（\(selected.count)）")
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(selected.isEmpty)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(.ultraThinMaterial)
            }
        }
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            Button {
                store.loadGallery()
            } label: {
                HStack(spacing: 6) {
                    if store.galleryLoading {
                        ProgressView().tint(.black).scaleEffect(0.75)
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                    Text(store.galleryItems.isEmpty ? "读取相机中的照片" : "重新读取")
                }
            }
            .buttonStyle(PrimaryButtonStyle(paddingVertical: 11))

            if !store.galleryItems.isEmpty {
                Button {
                    selectionMode.toggle()
                    if !selectionMode { selected.removeAll() }
                } label: {
                    Text(selectionMode ? "完成" : "多选")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(selectionMode ? .black : .white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 11)
                        .background(selectionMode ? Theme.orange : Theme.card2,
                                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func handleTap(_ item: PTPObjectInfo) {
        if selectionMode {
            if selected.contains(item.handle) {
                selected.remove(item.handle)
            } else {
                selected.insert(item.handle)
            }
        } else {
            detailItem = item
        }
    }
}

// MARK: - 网格单元

struct GalleryCell: View {
    let item: PTPObjectInfo
    let thumbnail: CGImage?
    let isLoading: Bool
    let selectionMode: Bool
    let isSelected: Bool
    let transfer: TransferStatus?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ZStack {
                Color.clear
                    .aspectRatio(1, contentMode: .fit)
                    .overlay(
                        ZStack {
                            Theme.card
                            if let thumbnail {
                                Image(decorative: thumbnail, scale: 1, orientation: .up)
                                    .resizable()
                                    .scaledToFill()
                            } else if isLoading {
                                ProgressView().tint(Theme.orange).scaleEffect(0.8)
                            } else {
                                Image(systemName: item.isVideo ? "video" : (item.isRAW ? "raw" : "photo"))
                                    .font(.system(size: 22, weight: .light))
                                    .foregroundColor(Theme.textDim)
                            }
                        }
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .overlay(alignment: .topLeading) {
                Text(item.formatLabel)
                    .font(.system(size: 8, weight: .bold, design: .monospaced))
                    .foregroundColor(.white)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 2)
                    .background(Color.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .padding(4)
            }
            .overlay(alignment: .topTrailing) {
                if selectionMode {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundColor(isSelected ? Theme.orange : .white)
                        .shadow(radius: 2)
                        .padding(4)
                }
            }
            .overlay(alignment: .bottom) {
                transferOverlay
            }
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(isSelected ? Theme.orange : Color.white.opacity(0.06),
                            lineWidth: isSelected ? 2 : 1)
            )

            Text(item.filename.isEmpty ? "(无文件名)" : item.filename)
                .font(.system(size: 9, design: .monospaced))
                .foregroundColor(Theme.textDim)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }

    @ViewBuilder
    private var transferOverlay: some View {
        if let transfer {
            switch transfer.state {
            case .running:
                ZStack {
                    Color.black.opacity(0.55)
                    ProgressView(value: transfer.progress < 0 ? nil : min(max(transfer.progress, 0), 1))
                        .tint(Theme.orange)
                        .padding(.horizontal, 10)
                }
            case .done:
                HStack(spacing: 3) {
                    Image(systemName: "checkmark.circle.fill")
                    Text("已保存").font(.system(size: 9, weight: .semibold))
                }
                .foregroundColor(Theme.green)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 3)
                .background(Color.black.opacity(0.6))
            case .failed:
                HStack(spacing: 3) {
                    Image(systemName: "exclamationmark.triangle.fill")
                    Text("失败").font(.system(size: 9, weight: .semibold))
                }
                .foregroundColor(Theme.red)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 3)
                .background(Color.black.opacity(0.6))
            }
        }
    }
}

// MARK: - 照片详情弹窗

struct GalleryDetailSheet: View {
    @EnvironmentObject var store: CameraStore
    @Environment(\.dismiss) private var dismiss
    let item: PTPObjectInfo

    @State private var preview: CGImage?
    @State private var previewLoading = false

    private var transfer: TransferStatus? { store.transfers[item.handle] }

    private var isTransferRunning: Bool {
        if case .running? = transfer?.state { return true }
        return false
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.bg.ignoresSafeArea()
                ScrollView {
                    VStack(spacing: 14) {
                        previewArea
                        infoArea
                        transferArea
                        actionButton
                    }
                    .padding(16)
                }
            }
            .navigationTitle("照片详情")
            .toolbar {
                ToolbarItem(placement: .automatic) {
                    Button("关闭") { dismiss() }.foregroundColor(Theme.orange)
                }
            }
        }
        .preferredColorScheme(.dark)
        .task { loadPreview() }
    }

    private var previewArea: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.black)
            if let preview {
                CGImageView(image: preview)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            } else if let thumb = store.thumbnails[item.handle] {
                CGImageView(image: thumb)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            } else if previewLoading || store.thumbLoading.contains(item.handle) {
                ProgressView().tint(Theme.orange)
            } else {
                VStack(spacing: 8) {
                    Image(systemName: item.isVideo ? "video" : "photo")
                        .font(.system(size: 34, weight: .light))
                        .foregroundColor(Theme.textDim)
                    Text(item.isJPEG ? "暂无预览" : "此格式无法在 App 内预览，可直接下载").font(.system(size: 12)).foregroundColor(Theme.textDim)
                }
            }
        }
        .aspectRatio(3.0 / 2.0, contentMode: .fit)
    }

    private var infoArea: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(item.filename.isEmpty ? "(无文件名)" : item.filename)
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(.white)
                .lineLimit(2)

            HStack(spacing: 6) {
                TagChip(text: item.formatLabel)
                TagChip(text: item.sizeText)
                if !item.dimensionsText.isEmpty {
                    TagChip(text: item.dimensionsText)
                }
            }

            if let date = item.captureDateValue {
                Text(date.formatted(date: .abbreviated, time: .standard))
                    .font(.system(size: 12))
                    .foregroundColor(Theme.textDim)
            }

            Text(saveDestinationText)
                .font(.system(size: 12))
                .foregroundColor(Theme.textDim)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }

    private var saveDestinationText: String {
        if item.isJPEG || item.format == 0xB110 {
            return "保存位置：系统相册"
        } else if item.isVideo {
            return "保存位置：「文件」App → 我的 iPhone → Alpha Remote（视频文件）"
        } else {
            return "保存位置：「文件」App → 我的 iPhone → Alpha Remote（RAW 原文件）"
        }
    }

    @ViewBuilder
    private var transferArea: some View {
        if let transfer {
            switch transfer.state {
            case .running:
                VStack(spacing: 8) {
                    ProgressView(value: transfer.progress < 0 ? nil : min(max(transfer.progress, 0), 1))
                        .tint(Theme.orange)
                    Text(transfer.progress < 0 ? "正在下载…" : "正在下载 \(Int(transfer.progress * 100))%")
                        .font(.system(size: 12))
                        .foregroundColor(Theme.textDim)
                }
                .cardStyle()
            case .done:
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill").foregroundColor(Theme.green)
                    Text(item.isJPEG || item.format == 0xB110 ? "已保存到相册" : "已保存到“文件”App")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(.white)
                    Spacer()
                }
                .cardStyle()
            case .failed(let message):
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundColor(Theme.red)
                    Text(message).font(.system(size: 13)).foregroundColor(.white)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                }
                .cardStyle()
            }
        }
    }

    private var actionButton: some View {
        Button {
            store.downloadAndSave([item])
        } label: {
            HStack(spacing: 8) {
                if isTransferRunning {
                    ProgressView().tint(.black).scaleEffect(0.8)
                } else {
                    Image(systemName: "arrow.down.circle.fill")
                }
                Text(isTransferRunning ? "下载中…" : "下载并保存")
            }
        }
        .buttonStyle(PrimaryButtonStyle())
        .disabled(isTransferRunning)
    }

    private func loadPreview() {
        guard item.isJPEG, preview == nil, !previewLoading else { return }
        previewLoading = true
        store.loadPreviewImage(for: item) { image in
            previewLoading = false
            if let image { preview = image }
        }
    }
}