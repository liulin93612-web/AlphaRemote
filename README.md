# Alpha Remote —— 索尼相机 Wi‑Fi 遥控拍摄 & 照片传输（iOS）

一个用纯 Swift / SwiftUI 写的 iOS App，通过 **Wi‑Fi（PTP/IP，TCP 15740）** 直连索尼相机，目标是在 iPhone 上替代 Sony Creators' App 的两个最常用功能：

- **遥控拍摄**：实时取景（Live View）、半按 AF、快门、录像开关、光圈 / 快门 / ISO / 曝光补偿 / 白平衡 快捷调节，以及更多相机属性的读取与修改；
- **照片传输**：浏览相机存储卡里的照片/视频列表与缩略图，单张或批量下载——JPEG/HEIF 存入系统相册，RAW（ARW）与视频存入「文件」App。

> 本工程**尚未在真实相机上验证**，协议层只在自带的模拟相机上跑通了自动化测试（见「验证情况」）。真机上可能因机型、固件、相机当前模式不同而出现差异，细节见「已知限制」。

---

## 1. 目录结构

```
AlphaRemote/
├── AlphaRemote.xcodeproj/          # 由 Tools/gen_xcodeproj.rb 生成的 Xcode 工程（共享 Scheme：AlphaRemote）
├── AlphaRemote/                    # App 源码（添加到 Target 的全部 .swift 与资源）
│   ├── AlphaRemoteApp.swift        # @main 入口，5 个标签页
│   ├── CameraStore.swift           # 状态中心（ObservableObject）：连接、取景、拍摄、相册、传输、日志
│   ├── PhotoLibrarySaver.swift     # 写入系统相册（PHPhotoLibrary，addOnly）
│   ├── Core/                       # 协议层（不依赖 SwiftUI / UIKit，可独立测试）
│   │   ├── PTPTypes.swift          # 常量、错误码、字节读写、JPEG 提取
│   │   ├── PTPIPConnection.swift   # PTP/IP 双通道（命令通道 + 事件通道）NWConnection 客户端
│   │   ├── PTPDeviceInfo.swift     # GetDeviceInfo(0x1001) 解析
│   │   ├── SonyProperty.swift      # 扩展属性解析 / 显示格式化 / 控制能力解析
│   │   ├── SonyObjectInfo.swift    # 对象信息解析（格式、大小、分辨率、拍摄时间）
│   │   └── SonyCameraSession.swift # 相机会话：握手认证、属性读写、拍摄流程、实时取景、相册下载
│   ├── UI/
│   │   ├── Theme.swift             # 暗色 + 橙色主题、通用组件与按钮样式
│   │   ├── ConnectView.swift       # 连接页：状态、IP 输入、自动探测、连接三步引导
│   │   ├── RemoteView.swift        # 遥控拍摄页：实时取景、快捷参数、AF、快门、录像、最近一张
│   │   ├── PropertyPickerSheet.swift # 属性选择弹窗（枚举列表 / 区间步进）
│   │   ├── GalleryView.swift       # 相册传输页：网格缩略图、多选、进度、详情预览
│   │   ├── PropertiesView.swift    # 相机参数页：全部属性，可写属性置顶
│   │   └── LogView.swift           # 诊断日志页：复制 / 清空
│   └── Assets.xcassets/            # AppIcon（1024×1024）、AccentColor
├── .github/workflows/build-ipa.yml # GitHub Actions：云端编译未签名 IPA（无需本地 Xcode）
├── .gitignore                      # 忽略 build/、dist/、*.ipa、xcuserdata 等
└── Tools/                          # 开发/测试工具，不参与 App 构建
    ├── build_ipa.sh                # 本机（装有 Xcode 的 Mac）一键编译 IPA：未签名 / --signed 签名
    ├── mock_camera.py              # PTP/IP 模拟相机（可选参数风格）
    ├── ProtocolTest/main.swift     # 协议层单元/集成测试（38 项断言）
    ├── run_protocol_test.sh        # 编译 + 3 种模拟相机场景
    ├── StoreTest/main.swift        # CameraStore 端到端测试（32 项断言）
    ├── run_store_test.sh
    └── gen_xcodeproj.rb            # 重新生成 AlphaRemote.xcodeproj
```

---

## 2. 编译 IPA 并安装到 iPhone

> **为什么没有现成的 `.ipa`**：编译 iOS App 必须用到 Apple 的 iOS SDK，而它只随完整版 Xcode 提供。写这个工程的那台 Mac 只装了 Command Line Tools（没有 Xcode、没有 iOS SDK，`xcodebuild` 与 `iphoneos` SDK 均不可用），云主机是 Linux，因此这里无法产出 IPA。下面两条路都已把脚本写好，任选其一即可得到 IPA。

### 2.1 方式 A：GitHub Actions 云端编译（不用装 Xcode，推荐）

1. 在 GitHub 新建一个空仓库（私有即可），把 `AlphaRemote` 文件夹里的**全部内容**（包括隐藏目录 `.github`、`.gitignore`）推到仓库根目录：

   ```bash
   cd AlphaRemote
   git init && git add -A && git commit -m "AlphaRemote"
   git branch -M main
   git remote add origin https://github.com/<你的用户名>/<仓库名>.git
   git push -u origin main
   ```

2. 推送后仓库 **Actions** 页会自动运行 `Build unsigned IPA`（也可以点进工作流 → **Run workflow** 手动触发）。流程：GitHub 提供的 macOS 云端机器（自带 Xcode 和 iOS SDK）→ `xcodebuild archive`（`CODE_SIGNING_ALLOWED=NO`，不签名）→ 把 `Payload/AlphaRemote.app` 打成 `AlphaRemote-unsigned.ipa`。
3. 等 5–15 分钟（见下方运行器说明，免费账号的 macOS 队列可能需要等待），在运行记录页面最下方 **Artifacts** 下载 `AlphaRemote-unsigned-ipa.zip`，解压得到 `AlphaRemote-unsigned.ipa`。
4. 用现成工具自签安装：**SideStore / AltStore**（导入 IPA，用你的 Apple ID 签名，7 天自动续签），或 **爱思助手 / iLoader**（工具箱 → IPA 签名 / 安装）。不需要付费开发者账号。

> **运行器说明（2026-12 实测）**
> - GitHub Free 的**私有**仓库**不能**用 arm64 的 macOS 运行器：`macos-15` / `macos-14` 会报 `The configuration 'macos-14-arm64-us-default' is not supported`，排队 15 分钟后被自动取消。所以工作流默认用的是 x64 的 `runs-on: macos-15-intel`（`macos-13` 也可以），缺点是免费队列有时要等较久。
> - 如果仓库是**公开**的，可以把 `runs-on` 改回 `macos-15`（arm64，通常几分钟内就编完）。代码公开前请自行确认没有不想公开的内容（本工程不含任何密钥）。
> - 无论哪个运行器，都自带 Xcode 16.x 与 iOS SDK，满足本工程 iOS 16.0 部署目标。

### 2.2 方式 B：本地 Mac + Xcode

1. App Store 安装 **Xcode**（约 12GB，装完打开一次等组件就绪），终端执行 `sudo xcode-select -s /Applications/Xcode.app`。
2. 进入 `AlphaRemote` 目录，二选一：

   ```bash
   # ① 未签名 IPA（给 SideStore / AltStore / 爱思助手 / iLoader 自签）→ dist/AlphaRemote-unsigned.ipa
   bash Tools/build_ipa.sh

   # ② 用本机 Xcode 已登录的 Apple ID 直接签名导出（可直装，免费账号 7 天）→ dist/AlphaRemote-signed.ipa
   bash Tools/build_ipa.sh --signed <10位Team_ID>
   ```

   Team ID 在 Xcode → Settings → Accounts → 选中 Apple ID → 右侧 Teams 列表里。② 失败时先在 Xcode 里打开工程选好 Team、连手机运行一次，再重跑脚本。
3. 或者不用脚本，直接在 Xcode 里操作：双击 `AlphaRemote.xcodeproj` → TARGETS 里的 **AlphaRemote** → **Signing & Capabilities**：勾选 **Automatically manage signing**，**Team** 选你的 Apple ID（免费个人账号即可），Bundle Identifier 冲突就把 `com.liuweilin.AlphaRemote` 改成唯一值 → 数据线连 iPhone 并在弹窗点「信任」→ 顶部工具栏把设备切到你的 iPhone → 点 ▶ 运行（首次编译 1–2 分钟）。
4. 如果 iPhone 提示「不受信任的开发者」：手机「设置 → 通用 → VPN 与设备管理 → 开发者 App」里点信任，再回桌面打开 Alpha Remote。免费个人账号签名的 App **7 天后过期**，重跑一次或交给 SideStore / AltStore 自动续签。

> 工程文件 `project.pbxproj` 是 `Tools/gen_xcodeproj.rb` 用 `xcodeproj` gem 生成的经典结构（`PBXGroup` + `PBXSourcesBuildPhase`），已做过 `plutil -lint` 与 `Xcodeproj::Project.open` 读回校验。如果以后新增了源文件，可以手动在 Xcode 里拖入，或编辑脚本里的 `SWIFT_FILES` 后重新执行 `ruby Tools/gen_xcodeproj.rb`（会覆盖整个 `.xcodeproj`，签名设置需在 Xcode 里重新选一次 Team，或直接在 Xcode 里加文件）。

### 首次运行需要允许的权限

| 弹窗 | 用途 | 拒绝后的影响 |
| --- | --- | --- |
| **本地网络** | 允许 App 在 Wi‑Fi 内直连相机的 192.168.x.x 地址 | 无法连接相机（在 设置 → 隐私与安全性 → 本地网络 中重新打开） |
| **添加照片** | 把下载/拍摄的 JPEG、HEIF 写入系统相册 | 仍然可以下载，但只能保存 RAW/视频到「文件」；JPEG 会提示保存失败 |
| **无线数据 → 无线局域网** | 允许 App 使用 Wi‑Fi | 若曾点过「不允许」，需到 设置 → Alpha Remote → 无线局域网 打开 |

---

## 3. 相机端设置与连接步骤

不同机型/固件的菜单文字略有差异，下面是 Sony 常见的两条路径：

### A. 遥控拍摄（要用「遥控拍摄」页）

1. 相机 **MENU → 网络（网络/Network）→ [智能手机连接] 或 [连接/遥控拍摄]**；
2. 选择 **遥控拍摄 / Remote Shooting**（部分国行叫「拍摄」）并确认；
3. 相机屏幕会显示 **SSID**（例如 `DIRECT-xxxx:ILCE-7M4`）和 **密码**；
4. iPhone「设置 → 无线局域网」加入该 SSID，输入相机屏幕上的密码（区分大小写）。iOS 提示「无互联网接入」时选 **仍要使用无线局域网**；
5. 回到 Alpha Remote →「连接」页 → 点 **连接**（默认 IP `192.168.122.1`）或 **自动探测**（会依次试 `192.168.122.1`、`192.168.0.1`、`10.0.0.1`）。

### B. 发送到智能手机（要用「相册传输」页）

1. 相机 **MENU → 网络 → [智能手机连接] → 发送到智能手机 / Send to Smartphone**；
2. 屏幕上出现同样格式的 SSID 与密码，按上面第 4、5 步加入并连接；
3. 到「相册传输」页点 **读取相机中的照片**。

> **两个模式二选一**：相机同一时刻只能处于一种 Wi‑Fi 模式。想换功能时，在相机上重新切换模式后再点「连接」页的“连接”。
>
> **重要**：遥控模式下，相机需要停在**拍摄界面**（能看到实时画面的界面），不要停在显示 SSID/密码的信息页，否则实时取景会一直等待画面（属性 `0xD221` 未就绪）。
>
> 相机端也可以用机身自身的「智能手机遥控」和本 App 各拍各的——连上之后，相机上的按键同样有效。

### 连接成功后会做什么

- 握手：`Init_Command` + `Init_Event` 双通道 → `OpenSession` → `SDIO_Connect(1)` → `SDIO_Connect(2)` → `SDIO_GetExtDeviceInfo(0x012C, 1)` 取得协议能力长度 → `SDIO_Connect(3)` → `GetAllExtDevicePropInfo(0x9209)` 读取全部属性 → 尝试把 `0xD25A`（Position Key）设为 1（PC 遥控）；
- 兼容性处理：`0x9205 / 0x9207`（写属性/控制设备）先试两参数形态 `[code, 1]`，被拒（0x201D）则自动回退为单参数 `[code]` 并记住；`0x9209` 依次探测 `[0]`、`[]`、`[1]`；`0x9202` 先试 `[0x012C, 1]`，失败则退化为 `[0x00C8]` 重试。选择依据是 Sony 官方示例作者 sohtamei 的 `CrCmd.DPCC.ios` 与 `expo-sony-camera` 的协议笔记。

---

## 4. App 内各页面

### 连接

- 状态卡片：未连接 / 连接中（显示当前步骤）/ 已连接 / 连接失败（原因）；
- 相机 IP 输入框（记住上次输入）+ 「连接」+ 「自动探测」；
- iOS 上还有「打开系统设置（无线局域网）」快捷入口（受 iOS 限制，只能打开系统设置 / 本 App 的设置页，相机热点仍需在「设置 → 无线局域网」里手动选择并输入相机屏幕上的密码）；
- 「连接相机三步」图文引导；
- 连接后显示相机型号、地址、固件版本、已读取属性数量、是否支持录像控制。

### 遥控拍摄

| 控件 | 说明 |
| --- | --- |
| 实时取景 | 连接后点画面右下角「开启取景」。以约 15fps（66ms 定时器）轮询 `GetObject(0xFFFFC002)`，解析 16 字节头后的 JPEG 解码显示；左上角 LIVE 标记，顶栏显示实测 fps |
| 快捷参数 | 横向磁贴：光圈（`0x5007`，值 = f×100 显示为 f/2.8）、快门（`0xD20D`，高 16 位分子 / 低 16 位分母，如 `0x000100FA` = 1/250）、ISO（`0xD21E`/`0xD023`）、曝光补偿（`0x5010`）、白平衡（`0x5005`）。点击弹出选择面板：枚举型显示为按钮网格，区间型显示为 ± 步进器；只读属性显示锁定标记并拒绝在本地写入 |
| 按住对焦 | 按住 ⇒ `S1(0xD2C1)=2`，松开 ⇒ `S1=1`（在 AF 模式下触发半按对焦） |
| 快门 | 标准索尼拍摄流程：`S1=2` → 等对焦指示 `0xD213 ∈ {2, 6}`（最多 3.5 秒，超时也继续）→ `S2(0xD2C2)=2` → 60ms → `S2=1` → `S1=1` → 等 `0xD215 ≥ 0x8000`（最多 7 秒）→ `GetObjectInfo(0xFFFFC001)` + `GetObject(0xFFFFC001)` 取回刚拍的照片并提取 JPEG。过程中画面左下角与下方实时显示步骤（如「已合焦，释放快门…」） |
| 最近一张 | 快门右侧显示刚拍照片缩略图，点击可放大查看并手动保存到相册 |
| 开始/停止录像 | 相机声明了录像控制时出现。发送 `0xF001`（Movie_Rec_Button_Toggle）或 `0xD2C8`，先下 2 再下 1 的切换指令，然后重读 `0xD21D` 刷新「录像中」状态 |
| 拍完自动保存到相册 | 默认开启：JPEG 直接写入相册；关闭后可用“最近一张”里的「保存到相册」手动保存 |

### 相册传输

- 「读取相机中的照片」：`GetStorageIDs(0x1004)` → 对每个存储卡 `GetObjectHandles(0x1007, [sid, 0, 0])` → 逐个 `GetObjectInfo(0x1008)`，过滤掉非文件对象和空文件名，按句柄倒序（新 → 旧）显示；
- 网格：3 列缩略图（`GetThumb(0x100A)`，失败则用占位图），角标显示格式（JPG / ARW / HEIF / MP4 / MOV …）；
- 点开详情：JPEG 会额外下载整张图并在 App 内放大预览；显示文件名、格式、大小、分辨率、拍摄时间、保存位置；
- 下载：`GetPartialObject(0x101B)` 按 4MB 分块下载并回调进度，相机不支持时回退 `GetObject(0x1009)`；网格单元与详情页都显示进度条；
- 多选：右上角「多选」→ 勾选 → 底部「保存所选到相册（N）」；
- 保存规则：**JPEG（`0x3801`）与 HEIF（`0xB110`）→ 系统相册**；**RAW（ARW）、MP4/MOV 等 → App 的 Documents 目录**，因为开启了 `UIFileSharingEnabled` 与 `LSSupportsOpeningDocumentsInPlace`，可以在「文件」App → 我的 iPhone → **Alpha Remote** 里看到并导出（方便给 Lightroom Mobile、剪映等使用）。

### 相机参数

- 列出相机上报的全部属性：**可调整**（`getSet=1` 且 `isEnabled=1`）置顶，点击弹出选择面板修改；**只读 / 状态** 分组只展示（0x 属性码 + 名称 + 当前值）；
- 右上角「刷新」重新执行 `GetAllExtDevicePropInfo`；
- 属性被相机事件（`0xC203 DevicePropChanged`）触发时，后台会自动重读并刷新界面。

### 日志

- 每次连接握手、属性写入、拍摄步骤、取景异常、下载保存、断开原因都会记录时间戳，最多保留 500 行；支持「复制」与「清空」。出问题时把这里的内容复制出来最有助于定位。

---

## 5. 已知限制与免责声明（请先读）

1. **未在真机验证**。协议层参照 Sony 官方示例作者 [sohtamei/CrCmd.DPCC.ios](https://github.com/sohtamei/CrCmd.DPCC.ios) 与 [jongan69/expo-sony-camera](https://github.com/jongan69/expo-sony-camera) 的公开协议笔记实现，只在仓库自带的 `Tools/mock_camera.py` 模拟相机上通过自动化测试。真实机型上可能出现：握手参数风格不同、属性码不同、部分指令返回 `0x200F`（设备忙）或 `0x201D`（参数不支持）等情况。
2. **机型/固件差异**。Sony 官方说明 PTP‑IP 自 2024 年起在 Camera Remote Command 中支持（Ver 2.02.00 起）；较老机型或部分新固件可能仍只走 PTP2 或使用不同的握手/认证（例如部分新机型需要 PTP3 扩展握手，本实现未包含）。根据官方说明，**自 2027 年起 PTP2 命令可能在部分机型上不可用**——届时本 App 的兼容范围可能缩小。
3. **实时取景是轮询 JPEG 而不是视频流**：画面更新约 10–15fps，取决于相机出图速度和 Wi‑Fi 信号。若相机没有开启实时取景或停在非拍摄界面，会一直显示「等待实时取景画面」。
4. **RAW 无法在 App 内预览**：ARW 没有可用的缩略图格式时会显示占位图标，但可以正常下载到「文件」App。视频同理（不内嵌播放器）。
5. **录像开关**依赖相机是否声明 `0xF001 / 0xD2C8` 控制码；没有声明时按钮不显示。
6. **相机同一时刻只能处于一种 Wi‑Fi 模式**：遥控拍摄模式与发送到智能手机模式需要切换；在“发送到智能手机”模式下，部分机型只允许读取相机上手动勾选/标记过的照片，或读取全部照片，以相机实际行为为准。
7. **免费签名 7 天过期**，请配合 SideStore / AltStore 续签，或用付费开发者账号签名。
8. 本项目与 Sony 公司无关；`Sony`、`Creators' App` 等名称仅用于说明兼容对象与用途。

---

## 6. 故障排查

| 现象 | 可能原因与处理 |
| --- | --- |
| 点「连接」后一直停在「正在连接 …」或「连接失败：连接超时」 | ① 手机没有连上相机的 DIRECT‑xxxx 热点（注意 iPhone 会自动跳回有网的 Wi‑Fi，去 设置 → 无线局域网 关闭「自动加入」或勾选该热点）；② IP 不对，改点「自动探测」；③ 相机停在显示 SSID 的信息页而不是拍摄界面；④ 系统没有给“本地网络”权限 |
| 提示「连接被拒绝 / Connection refused」 | IP 对了但 15740 端口没有服务：相机当前 Wi‑Fi 模式未开启、相机休眠，或机型不支持 PTP/IP；在相机上重新进入“遥控拍摄 / 发送到智能手机”界面 |
| 已连接但实时取景点「开启取景」一直转圈 | 相机不在拍摄界面；或 `0xD221`（实时取景状态）未就绪。先在相机上拨到拍照界面，关闭 App 的“开启取景”，稍等 2 秒再开；查看「日志」页里是否有 `GetObject 0xFFFFC002` 的错误码 |
| 快门后提示「拍摄完成，但相机未通过 0xFFFFC001 返回照片」 | 相机完成了拍摄但虚拟句柄没有数据（机型/模式差异或超过 7 秒）。照片通常已经写入存储卡，可到「相册传输」页读取；也可把 `自动保存` 关掉后重试一次 |
| 拍照提示「已拍摄，但保存失败：没有相册写入权限」 | 设置 → Alpha Remote → 照片 → 允许添加照片；然后到「遥控拍摄」→「最近一张」→「保存到相册」 |
| 「相册传输」读取不到文件 / 显示「未发现文件」 | 相机不在“发送到智能手机”模式；或该模式下没有可传输的照片；或机型在遥控模式下不允许浏览存储卡——切换到“发送到智能手机”模式后重新连接再读取 |
| 缩略图一直转圈 / 下载到一半失败 | Wi‑Fi 信号弱或相机进入休眠（相机默认 1–5 分钟自动关机/省电，请在相机「设置 → 电源设置 → 自动关机」改为关或关长一点）；重试单张即可 |
| 属性显示「此属性当前不可写」 | `getSet=0`（只读）或当前相机模式不允许（例如 AUTO / S&Q 模式下部分参数不可调），在相机上切到 M / A / S 模式再试 |
| 相册里找不到刚保存的照片 | 检查是否被存为 RAW/视频（在「文件」App → 我的 iPhone → Alpha Remote） |

---

## 7. 验证情况（在只有 macOS SDK 的机器上做的）

| 检查 | 命令 | 结果 |
| --- | --- | --- |
| 协议层逻辑（模拟相机 × 3 种参数风格：default / 只接受单参数 / 拒绝能力查询） | `bash Tools/run_protocol_test.sh` | 3 个场景各 38 项，共 114 项断言全部通过 |
| CameraStore 端到端（连接 → 属性读写 → 实时取景 → AF → 拍摄 → 录像开关 → 相册列表 → 缩略图 → 下载 → 断开） | `bash Tools/run_store_test.sh` | 32 项断言全部通过 |
| 全工程 Swift 类型检查（macOS SDK） | 见下方 | 0 error（仅 1 条 `onChange` iOS 16 兼容写法的弃用警告） |
| 全工程完整编译为 macOS 可执行（验证代码生成与链接，不运行） | 见下方 | 0 error |
| Xcode 工程文件 | `plutil -lint AlphaRemote.xcodeproj/project.pbxproj` + `Xcodeproj::Project.open` 读回 | OK；16 个源文件 + Assets.xcassets；iOS 16.0；设备族 1,2 |
| IPA 编译脚本 / 云端工作流 | `bash -n Tools/build_ipa.sh`、YAML 解析、用假的 `.xcarchive` 走一遍 Payload 打包命令 | 语法通过；打包产出 `Payload/AlphaRemote.app/...` 结构正确；在无 Xcode 的本机运行脚本会提示缺少 Xcode 并退出（真正的 `xcodebuild archive` 只能在有 Xcode 的机器 / GitHub Actions 上执行） |

```bash
# 全工程类型检查（macOS SDK）
SDK=$(xcrun --show-sdk-path --sdk macosx)
swiftc -typecheck -sdk "$SDK" -target arm64-apple-macos14.0 -swift-version 5 \
  AlphaRemote/Core/*.swift AlphaRemote/CameraStore.swift AlphaRemote/PhotoLibrarySaver.swift \
  AlphaRemote/UI/*.swift AlphaRemote/AlphaRemoteApp.swift

# 完整编译为 macOS 可执行（仅验证，不运行）
swiftc -Onone -swift-version 5 -parse-as-library -sdk "$SDK" -target arm64-apple-macos14.0 \
  AlphaRemote/Core/*.swift AlphaRemote/CameraStore.swift AlphaRemote/PhotoLibrarySaver.swift \
  AlphaRemote/UI/*.swift AlphaRemote/AlphaRemoteApp.swift -o /tmp/AlphaRemote_mac

# 重新生成 Xcode 工程（需要 xcodeproj gem）
ruby Tools/gen_xcodeproj.rb
```

> 说明：`#if os(iOS)` 分支里的代码（相册写入 `PHPhotoLibrary`、打开系统设置、复制日志到 `UIPasteboard`）无法在只有 macOS SDK 的机器上编译校验，是按公开 API 手写的，首次在 Xcode 中构建时若有个别签名差异请以编译器提示为准——它们都是独立的小函数，修改影响面很小。

---

## 8. 协议速查（实现中实际用到的部分）

| 类别 | 编码 |
| --- | --- |
| 传输 | PTP/IP，TCP 15740，命令通道 + 事件通道；包类型 1–12（1 InitCommandReq / 2 Ack / 3 InitEventReq / 4 Ack / 5 InitFail / 6 OperationReq / 7 Resp / 8 Event / 9 StartData / 10 Data / 11 Cancel / 12 EndData）；响应 OK = `0x2001` |
| 标准操作 | `0x1001` GetDeviceInfo、`0x1002` OpenSession、`0x1003` CloseSession、`0x1004` GetStorageIDs、`0x1007` GetObjectHandles、`0x1008` GetObjectInfo、`0x1009` GetObject、`0x100A` GetThumb、`0x101B` GetPartialObject |
| 扩展操作 | `0x9201` SDIO_Connect、`0x9202` GetExtDeviceInfo、`0x9205` SetExtDevicePropValue、`0x9207` ControlDevice、`0x9209` GetAllExtDevicePropInfo |
| 事件 | `0xC201` ObjectAdded、`0xC203` DevicePropChanged、`0xC206` CapturedEvent |
| 控制码 | `0xD2C1` S1（半按）、`0xD2C2` S2（全按）、`0xD2C3` AEL、`0xD2C8` Movie Hold、`0xF001` Movie Toggle、`0xD313` LiveView Enable |
| 常用属性 | `0x5005` 白平衡、`0x5007` 光圈（f×100）、`0x500A` 对焦模式（1 = MF）、`0x5010` 曝光补偿、`0xD20D` 快门（高 16 位分子 / 低 16 位分母）、`0xD21E`/`0xD023` ISO、`0xD213` 对焦指示、`0xD215` ObjectInMemory（≥ `0x8000` 表示新照片就绪）、`0xD21D` 录像状态、`0xD221` 实时取景状态、`0xD222` 保存目的地、`0xD25A` Position Key |
| 虚拟句柄 | `0xFFFFC001` 刚拍摄的照片、`0xFFFFC002` 实时取景（`GetObject` 返回 16 字节头：offset、size、propOffset、propSize + JPEG） |
| 相机 AP 候选 IP | `192.168.122.1`（默认）、`192.168.0.1`、`10.0.0.1` |

参考来源：

- sohtamei/CrCmd.DPCC.ios（Sony 官方示例作者）— <https://github.com/sohtamei/CrCmd.DPCC.ios>
- jongan69/expo-sony-camera 协议笔记 — <https://raw.githubusercontent.com/jongan69/expo-sony-camera/HEAD/docs/PROTOCOL_FINDINGS.md>
- Sony Camera Remote Command 支持页面 — <https://support.d-imaging.sony.co.jp/app/cameraremotecommand/en/index.html>