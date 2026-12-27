# iPad / iPhone 激光雷达三维扫描仪（Ipad3DScanner）

<p align="center">
  <img src="docs/app-icon.png" alt="LiDAR Scanner 应用图标" width="160">
</p>

<p align="center">
  <strong>简体中文</strong> | <a href="README.en.md">English</a>
</p>

<p align="center">
  <a href="https://github.com/XywooZ/Ipad3DScanner/actions/workflows/ios-build.yml"><img src="https://github.com/XywooZ/Ipad3DScanner/actions/workflows/ios-build.yml/badge.svg" alt="Build iPadOS Unsigned IPA"></a>
  <img src="https://img.shields.io/badge/version-1.4.0%20(Build%206)-blue" alt="Version 1.4.0 (Build 6)">
  <img src="https://img.shields.io/badge/iPadOS%20%2F%20iOS-18%2B-lightgrey" alt="iPadOS / iOS 18+">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-green" alt="MIT License"></a>
</p>

面向 **iPad Pro / iPhone Pro（配备 LiDAR 激光雷达）** 的免费、开源、**纯端侧离线**三维扫描应用。基于 MIT 开源项目 [`Dominik-Hagmann/lidar-scanner-ios`](https://github.com/Dominik-Hagmann/lidar-scanner-ios) 深度定制，主打**室内房间扫描、全简体中文界面、一次录制多路复用、以及 3D Scanner App 历史数据导入**，全程无需账号、无需服务器、零订阅收费。

---

## 核心特性

- **全中文界面（支持多语言切换）**：默认启动即为简体中文，可在「设置 → 语言」中即时切换 `中文 / 跟随系统 / English / Deutsch`。
- **一次录制，多路复用（点云 / Mesh / 3DGS）**：
  - 在主力 **点云 / 网格** 模式下扫描一次房间，应用会自动同步保存：**彩色 LiDAR 体素点云（`points.ply`）**、**ARKit 实时表面网格（`mesh.obj`）**、**高清关键帧图片（`images/`）** 以及 **精确相机位姿与内参（`keyframes.json`）**。
  - 录制完成后，在「我的扫描」归档中可以自由导出各种点云/网格格式，也可以直接点击 **「复用数据 → 重建 3DGS 高斯」**，复用同一份录制数据离线训练 3D Gaussian Splatting，无需重复扫描。
- **3D Scanner App 历史数据导入与带贴图预览**：
  - 支持直接导入从 **3D Scanner App (Laan Labs)** 导出的 `All Data` `.zip` 压缩包、解压文件夹，以及单个 `.obj` / `.ply` / `.xyz` / `.csv` 文件。
  - 自动保留并渲染原版 **带高清贴图的 `textured_output.obj + .mtl + 贴图`**（基于 `ModelIO + SceneKit`，支持在贴图表面直接点击精确测距）。
  - 自动在端侧解析原始 16-bit LiDAR 深度图、置信度图、RGB 关键帧与 `cameraPoseARFrame` 反投影重建彩色点云，并支持一键复用训练端侧 3DGS。
- **三大纯端侧三维重建管线**：
  1. **点云 / 网格**：C++ 64 分片体素哈希融合 + 内存保护自动保存 + 实时拍摄覆盖度引导；支持导出 `PLY`（二进制/文本）、`XYZ`、`CSV`、`LAS`、`LAZ`、`ASTM E57` 以及 `OBJ / STL / PLY / GLB` 网格。
  2. **3DGS 高斯泼溅**：内置 `msplat-ios` Metal GPU 端侧训练引擎（带 100 步断点续训、防过热与低内存保护）与 `MetalSplatter` 60fps 实时渲染预览，支持直接导出标准 `scene.ply`。
  3. **Apple 摄影测量（Object Capture）**：调用原生 `RealityKit` `ObjectCaptureSession` + `PhotogrammetrySession`，同时支持 **独立物体（Object）** 和 iOS/iPadOS 18+ **区域模式（Area）**，端侧直接生成带高清贴图的 `.usdz` 模型。
- **归档管理与实用工具**：
  - 所有归档列表实时异步显示每条扫描记录的 **真实磁盘占用体积（KB / MB / GB）**。
  - 内置 3D 两点真实米级测距、3D 点/多边形标注（面积/周长计算，支持 GeoJSON / CSV+WKT / DXF 导出）、标签与分组管理，所有文件均可通过系统 **「文件」App → 我的 iPad / 我的 iPhone → 激光雷达三维扫描** 直接访问。

---

## 安装方式

### 方式一：无需 Mac 与付费开发者账号（推荐 — Windows + GitHub Actions + USB 侧载）

本项目已配置 [`.github/workflows/ios-build.yml`](.github/workflows/ios-build.yml)，每次推送到 `main`（或手动触发 Actions）都会在 GitHub 云端 macOS 环境自动编译并打包 **`LiDARScanner-unsigned.ipa`**。

1. 在仓库的 **Actions → Build iPadOS Unsigned IPA** 下载最新构建产物 `LiDARScanner-unsigned-ipa` 并解压。
2. 在 Windows 上安装网页版 iTunes、网页版 iCloud 与 [Sideloadly](https://sideloadly.io/)，使用免费个人 Apple ID 通过 USB 线签名安装到 iPad Pro / iPhone Pro。
3. 完整图文避坑教程与 7 天无损续签说明，请参阅：**[`GUIDE_BUILD_AND_INSTALL.md`](GUIDE_BUILD_AND_INSTALL.md)**。

> [!NOTE]
> 使用免费个人 Apple ID 签名安装的 App 每 7 天需续签一次。到期时**切勿卸载应用**，直接用同一 Apple ID 在 Sideloadly 覆盖安装即可保留全部本地扫描数据。

### 方式二：使用 Mac + Xcode 从源码编译安装

需要配备 LiDAR 的 iPhone / iPad（iOS / iPadOS 18+）以及装有 Xcode 16.4+ 的 Mac：

```sh
brew install xcodegen cmake
bash scripts/setup.sh
```

随后打开生成的 `LiDARScanner.xcodeproj`，在 **Signing & Capabilities** 选择你的 Apple 账号 Team，连接真机按 `⌘R` 运行即可。

---

## 使用说明

### 1. 导入 3D Scanner App 历史数据
1. 将 3D Scanner App 导出的 `All Data` `.zip`（或解压文件夹 / `.obj`）放入 iPad 的「文件」App。
2. 打开本应用 → 点击右上角文件夹图标进入 **「我的扫描」** → 点击左上角 **「导入」** 选中压缩包或文件夹。
3. 导入完成后：
   - 点击 **3D 查看** 即可直接浏览带高清贴图的 3D 房间模型，并可在右上角一键切换彩色点云视图、开启顶部标尺进行两点精确测距；
   - 点击右侧分享/操作菜单中的 **「复用数据 → 重建 3DGS 高斯」**，即可直接将老数据送入端侧 3DGS 引擎训练。
4. 也可以在 **「3DGS 高斯」** 归档中直接点击 **「导入」**，一步生成 3DGS 训练项目。

### 2. 一次录制、多路复用扫描新房间
1. 在顶部选择 **「点云 / 网格」** 模式（确认设置中已开启「保存相机关键帧照片」，默认已开启）。
2. 等待状态栏提示 **「追踪稳定」** 后点击 **「开始扫描」**，缓慢平稳移动 iPad 覆盖室内墙面与地面。
3. 点击 **「暂停」** 自动保存，进入 **「我的扫描」** 即可看到该项目的磁盘体积大小，并可按需：
   - 导出各种格式的点云或表面网格；
   - 点击 **「复用数据 → 重建 3DGS 高斯」** 离线训练 3DGS 场景。

---

## 输出数据与坐标系说明

| 文件 | 内容说明 |
| :--- | :--- |
| `points.ply` / `points-ascii.ply` | 二进制 / 文本彩色点云（含 XYZ、RGB 与置信度） |
| `points.las` / `points.laz` / `points.e57` | ASPRS LAS/LAZ 与 ASTM E57 工业标准点云 |
| `points.xyz` / `points.csv` | 文本坐标与表格数据 |
| `mesh.obj` | 实时 ARKit 表面网格（另支持导出 `.stl` / `.ply` / `.glb`） |
| `textured_output.obj` + `.mtl` + 贴图 | 导入的带高清贴图三维模型（支持打包 ZIP 导出） |
| `images/` + `keyframes.json` | 关键帧高清照片与相机内外参，用于 3DGS 复用重建 |
| `scene.ply` | 端侧训练生成的 3D Gaussian Splatting 场景文件 |
| `metadata.json` | 完整采集参数、时间戳、坐标系与标签元数据 |

- **坐标系约定**：点云导出采用局部右手米制坐标系（**+Z 向上**，由 ARKit 世界系经 `(X, Y, Z) = (x, -z, y)` 转换）；3DGS 数据集与带贴图 OBJ 保持 ARKit 世界系（**+Y 向上**，米制）。

---

## 项目结构

| 路径 | 职责 |
| :--- | :--- |
| `LiDARScanner/ScanModel.swift` | 主力 LiDAR 采集会话、点云/网格/关键帧同步录制与归档管理 |
| `LiDARScanner/ThreeDScannerAppImporter.swift` | 3D Scanner App 历史数据导入器、端侧反投影、3DGS 复用转换与磁盘体积统计 |
| `LiDARScanner/DepthProcessor.swift` & `Core/` | LiDAR 深度图处理、C++ 体素哈希去重与多格式点云导出（PLY/LAS/LAZ/E57） |
| `LiDARScanner/Gaussian/` | 3DGS 关键帧采集、断点管理与 `msplat-ios` 原生桥接 |
| `LiDARScanner/Photogrammetry/` | Apple `ObjectCaptureSession` 与 `PhotogrammetrySession` 封装 |
| `LiDARScanner/Views/` | SwiftUI 界面、带贴图 ModelIO/SceneKit 3D 预览、测距与标注工具 |
| `LiDARScanner/zh-Hans.lproj/` | 完整简体中文本地化资源 |
| `.github/workflows/ios-build.yml` | GitHub Actions 自动编译与未签名 `.ipa` 打包流水线 |

---

## 开源协议与致谢

本项目基于 **[MIT 许可证](LICENSE)** 开源，衍生并定制自以下优秀开源项目（详细第三方声明见 [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md)）：

- **[Dominik-Hagmann/lidar-scanner-ios](https://github.com/Dominik-Hagmann/lidar-scanner-ios)**（MIT）— 原生 iOS/iPadOS LiDAR 扫描底座（由维也纳大学 / 萨格勒布考古研究所 IARH 的 Dominik Hagmann 在 HRZZ / RIM 项目下开源）。
- **[scier/MetalSplatter](https://github.com/scier/MetalSplatter)** — Apple Metal 加速 3DGS 渲染器。
- **[frs0n/msplat-ios](https://github.com/frs0n/msplat-ios)** — 端侧 Metal 3DGS 训练引擎。
- 原始学术引用信息与文献见 [`CITATION.cff`](CITATION.cff) 与 [`README.en.md`](README.en.md)。

> [!IMPORTANT]
> 本软件按“现状（AS IS）”提供，不保证工程测绘级绝对精度，请结合实际参考尺核验并做好重要扫描数据备份。
