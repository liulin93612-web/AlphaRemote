//
//  PhotoLibrarySaver.swift
//  AlphaRemote
//
//  把下载到的照片写入系统相册（iOS）。其他平台（仅用于 macOS 编译检查）为占位实现。
//

import Foundation
#if os(iOS)
import Photos
import UIKit
#endif

enum PhotoLibraryError: LocalizedError {
    case denied
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .denied:
            return "没有相册写入权限（设置 → Alpha Remote → 照片 → 允许添加照片）"
        case .failed(let message):
            return message
        }
    }
}

enum PhotoLibrarySaver {
    /// 保存图片数据到相册；完成回调在主线程调用。
    static func saveImageData(_ data: Data, completion: @escaping (Result<Void, Error>) -> Void) {
        #if os(iOS)
        let finish: (Result<Void, Error>) -> Void = { result in
            if Thread.isMainThread {
                completion(result)
            } else {
                DispatchQueue.main.async { completion(result) }
            }
        }
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                finish(.failure(PhotoLibraryError.denied))
                return
            }
            PHPhotoLibrary.shared().performChanges({
                let request = PHAssetCreationRequest.forAsset()
                request.addResource(with: .photo, data: data, options: nil)
            }, completionHandler: { success, error in
                if success {
                    finish(.success(()))
                } else {
                    finish(.failure(PhotoLibraryError.failed(error?.localizedDescription ?? "相册写入失败")))
                }
            })
        }
        #else
        DispatchQueue.main.async { completion(.success(())) }
        #endif
    }
}