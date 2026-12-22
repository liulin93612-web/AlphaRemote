#!/usr/bin/env ruby
# frozen_string_literal: true
#
# gen_xcodeproj.rb
# 生成 AlphaRemote.xcodeproj（经典 PBXGroup + PBXSourcesBuildPhase 结构）。
# 用法： ruby Tools/gen_xcodeproj.rb
# 依赖： xcodeproj gem（gem install --user-install xcodeproj）

require 'xcodeproj'
require 'fileutils'

ROOT = File.expand_path('..', __dir__)
PROJECT_NAME = 'AlphaRemote'
SRC_DIR = File.join(ROOT, PROJECT_NAME)
PROJECT_PATH = File.join(ROOT, "#{PROJECT_NAME}.xcodeproj")

BUNDLE_ID = 'com.liuweilin.AlphaRemote'
DISPLAY_NAME = 'Alpha Remote'
DEPLOYMENT_TARGET = '16.0'
SWIFT_VERSION = '5.0'

# 路径相对工程根目录（main_group 的 path 是 AlphaRemote）
SWIFT_FILES = {
  'AlphaRemote' => [
    'AlphaRemoteApp.swift',
    'CameraStore.swift',
    'PhotoLibrarySaver.swift'
  ],
  'AlphaRemote/Core' => [
    'PTPTypes.swift',
    'PTPIPConnection.swift',
    'PTPDeviceInfo.swift',
    'SonyProperty.swift',
    'SonyObjectInfo.swift',
    'SonyCameraSession.swift'
  ],
  'AlphaRemote/UI' => [
    'Theme.swift',
    'ConnectView.swift',
    'RemoteView.swift',
    'PropertyPickerSheet.swift',
    'GalleryView.swift',
    'PropertiesView.swift',
    'LogView.swift'
  ]
}.freeze
ASSETS_PATH = 'AlphaRemote/Assets.xcassets'

# 校验源文件都存在，避免生成一个“空”工程
missing = SWIFT_FILES.flat_map { |group_path, files| files.map { |f| File.join(ROOT, group_path, f) } }
missing << File.join(ROOT, ASSETS_PATH)
missing = missing.reject { |p| File.exist?(p) }
unless missing.empty?
  abort "缺少文件：\n  #{missing.join("\n  ")}"
end

FileUtils.rm_rf(PROJECT_PATH)
project = Xcodeproj::Project.new(PROJECT_PATH)

project.root_object.attributes['LastUpgradeCheck'] = '1600'
project.root_object.attributes['TargetAttributes'] = {}
project.root_object.known_regions = ['en', 'Base', 'zh-Hans']

target = project.new_target(:application, PROJECT_NAME, :ios, DEPLOYMENT_TARGET)

# 不显式链接系统框架（Swift 会自动链接 Foundation / SwiftUI / Network / Photos 等）。
# 去掉 gem 默认加入的 Foundation.framework 引用：它写死了 iPhoneOS26.0.sdk 的路径，换 Xcode 版本会失效。
target.frameworks_build_phase.clear
project.frameworks_group.clear

# ---------- 文件与分组 ----------
main_group = project.main_group
app_group = main_group.new_group('AlphaRemote', 'AlphaRemote')

source_refs = []
SWIFT_FILES.each do |group_path, files|
  if group_path == 'AlphaRemote'
    group = app_group
  else
    sub = group_path.split('/').last
    group = app_group.new_group(sub, sub)
  end
  files.each do |name|
    ref = group.new_reference(name)
    ref.last_known_file_type = 'sourcecode.swift'
    source_refs << ref
  end
end

assets_ref = app_group.new_reference('Assets.xcassets')
assets_ref.last_known_file_type = 'folder.assetcatalog'

target.add_file_references(source_refs)
target.resources_build_phase.add_file_reference(assets_ref)

# ---------- 工程级构建设置 ----------
project.build_configurations.each do |config|
  bs = config.build_settings
  bs['SDKROOT'] = 'iphoneos'
  bs['IPHONEOS_DEPLOYMENT_TARGET'] = DEPLOYMENT_TARGET
  bs['TARGETED_DEVICE_FAMILY'] = '1,2'
  bs['SWIFT_VERSION'] = SWIFT_VERSION
  bs['CLANG_ENABLE_MODULES'] = 'YES'
  bs['CLANG_ENABLE_OBJC_ARC'] = 'YES'
  bs['ENABLE_STRICT_OBJC_MSGSEND'] = 'YES'
  bs['GCC_C_LANGUAGE_STANDARD'] = 'gnu17'
  bs['ALWAYS_SEARCH_USER_PATHS'] = 'NO'
  bs['ENABLE_USER_SCRIPT_SANDBOXING'] = 'YES'
  bs['LOCALIZATION_PREFERS_STRING_CATALOGS'] = 'YES'
  bs['ASSETCATALOG_COMPILER_GENERATE_SWIFT_ASSET_SYMBOL_EXTENSIONS'] = 'YES'
  if config.name == 'Debug'
    bs['SWIFT_OPTIMIZATION_LEVEL'] = '-Onone'
    bs['SWIFT_ACTIVE_COMPILATION_CONDITIONS'] = 'DEBUG $(inherited)'
    bs['GCC_OPTIMIZATION_LEVEL'] = '0'
    bs['DEBUG_INFORMATION_FORMAT'] = 'dwarf'
    bs['ENABLE_TESTABILITY'] = 'YES'
    bs['ONLY_ACTIVE_ARCH'] = 'YES'
    bs['GCC_PREPROCESSOR_DEFINITIONS'] = ['DEBUG=1', '$(inherited)']
    bs['MTL_ENABLE_DEBUG_INFO'] = 'INCLUDE_SOURCE'
  else
    bs['SWIFT_COMPILATION_MODE'] = 'wholemodule'
    bs['SWIFT_OPTIMIZATION_LEVEL'] = '-O'
    bs['DEBUG_INFORMATION_FORMAT'] = 'dwarf-with-dsym'
    bs['VALIDATE_PRODUCT'] = 'YES'
    bs['ENABLE_NS_ASSERTIONS'] = 'NO'
    bs['MTL_ENABLE_DEBUG_INFO'] = 'NO'
  end
end

# ---------- Target 级构建设置 ----------
target.build_configurations.each do |config|
  bs = config.build_settings
  bs['PRODUCT_BUNDLE_IDENTIFIER'] = BUNDLE_ID
  bs['PRODUCT_NAME'] = '$(TARGET_NAME)'
  bs['GENERATE_INFOPLIST_FILE'] = 'YES'
  bs['CURRENT_PROJECT_VERSION'] = '1'
  bs['MARKETING_VERSION'] = '1.0'
  bs['CODE_SIGN_STYLE'] = 'Automatic'
  bs['SWIFT_VERSION'] = SWIFT_VERSION
  bs['IPHONEOS_DEPLOYMENT_TARGET'] = DEPLOYMENT_TARGET
  bs['TARGETED_DEVICE_FAMILY'] = '1,2'
  bs['ENABLE_PREVIEWS'] = 'YES'
  bs['SWIFT_EMIT_LOC_STRINGS'] = 'YES'
  bs['LD_RUNPATH_SEARCH_PATHS'] = ['$(inherited)', '@executable_path/Frameworks']
  bs['ASSETCATALOG_COMPILER_APPICON_NAME'] = 'AppIcon'
  bs['ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME'] = 'AccentColor'

  # Info.plist（由 Xcode 自动生成）
  bs['INFOPLIST_KEY_CFBundleDisplayName'] = DISPLAY_NAME
  bs['INFOPLIST_KEY_UIApplicationSceneManifest_Generation'] = 'YES'
  bs['INFOPLIST_KEY_UILaunchScreen_Generation'] = 'YES'
  bs['INFOPLIST_KEY_UIUserInterfaceStyle'] = 'Dark'
  bs['INFOPLIST_KEY_UISupportedInterfaceOrientations'] = 'UIInterfaceOrientationPortrait UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight'
  bs['INFOPLIST_KEY_UISupportedInterfaceOrientations_iPad'] = 'UIInterfaceOrientationPortrait UIInterfaceOrientationPortraitUpsideDown UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight'
  bs['INFOPLIST_KEY_UIFileSharingEnabled'] = 'YES'
  bs['INFOPLIST_KEY_LSSupportsOpeningDocumentsInPlace'] = 'YES'
  bs['INFOPLIST_KEY_NSLocalNetworkUsageDescription'] = 'Alpha Remote 需要访问本地网络，以便通过 Wi‑Fi 直连索尼相机，进行遥控拍摄和照片传输。'
  bs['INFOPLIST_KEY_NSPhotoLibraryAddUsageDescription'] = 'Alpha Remote 需要把从相机传输过来的照片保存到你的相册。'
  bs['INFOPLIST_KEY_NSPhotoLibraryUsageDescription'] = 'Alpha Remote 需要访问相册，以便把从相机传输的照片保存到你的相册。'
end

# 需要隐藏的文件夹/文件不加入工程（Tools 目录只留在仓库里，不进 App）
project.save

# ---------- 共享 Scheme ----------
scheme = Xcodeproj::XCScheme.new
scheme.add_build_target(target)
scheme.set_launch_target(target)
scheme.save_as(PROJECT_PATH, PROJECT_NAME, true)

# ---------- 读回校验 ----------
check = Xcodeproj::Project.open(PROJECT_PATH)
raise '目标数量异常' unless check.targets.size == 1
raise '源文件数量异常' unless check.targets.first.source_build_phase.files.count == SWIFT_FILES.values.flatten.size

puts "已生成 #{PROJECT_PATH}"
puts "  目标：#{check.targets.first.name} (#{check.targets.first.product_type})"
puts "  源文件：#{check.targets.first.source_build_phase.files.count} 个"
puts "  资源：#{check.targets.first.resources_build_phase.files.map { |f| f.file_ref.path }.join(', ')}"
check.targets.first.build_configurations.each do |c|
  puts "  #{c.name}: bundle=#{c.build_settings['PRODUCT_BUNDLE_IDENTIFIER']} deploy=#{c.build_settings['IPHONEOS_DEPLOYMENT_TARGET']} family=#{c.build_settings['TARGETED_DEVICE_FAMILY']}"
end