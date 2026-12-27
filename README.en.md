# LiDAR 3D Scanner for iPad & iPhone (Ipad3DScanner)

<p align="center">
  <img src="docs/app-icon.png" alt="LiDAR Scanner app icon" width="160">
</p>

<p align="center">
  <a href="README.md">简体中文</a> | <strong>English</strong>
</p>

<p align="center">
  <a href="https://github.com/XywooZ/Ipad3DScanner/actions/workflows/ios-build.yml"><img src="https://github.com/XywooZ/Ipad3DScanner/actions/workflows/ios-build.yml/badge.svg" alt="Build iPadOS Unsigned IPA"></a>
  <img src="https://img.shields.io/badge/version-1.4.0%20(Build%206)-blue" alt="Version 1.4.0 (Build 6)">
  <img src="https://img.shields.io/badge/iPadOS%20%2F%20iOS-18%2B-lightgrey" alt="iPadOS / iOS 18+">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-green" alt="MIT License"></a>
</p>

A native, free, open-source, **fully on-device** 3D LiDAR scanning application for **LiDAR-equipped iPad Pro and iPhone Pro**. Customized from [`Dominik-Hagmann/lidar-scanner-ios`](https://github.com/Dominik-Hagmann/lidar-scanner-ios) (MIT License), focusing on **indoor room scanning, full Simplified Chinese localization, single-capture multi-format reuse (Point Cloud / Mesh / 3DGS), and historical data import from 3D Scanner App** — with zero accounts, zero servers, and zero subscription fees.

---

## Key Features

- **Multilingual UI (Simplified Chinese default)**: Launches in Simplified Chinese by default and switches immediately between **Chinese / System / English / German** in **Settings → Language**.
- **Capture Once, Reconstruct Many (Point Cloud / Mesh / 3DGS)**:
  - Recording once in the primary **Point Cloud / Mesh** mode automatically saves the colored LiDAR point cloud (`points.ply`), ARKit surface mesh (`mesh.obj`), sharp RGB keyframes (`images/`), and exact camera poses & intrinsics (`keyframes.json`).
  - Inside **My Scans**, you can export multiple point-cloud and mesh formats or tap **Reconstruct as 3DGS** to reuse the exact same capture for on-device 3D Gaussian Splatting training without rescanning.
- **3D Scanner App Historical Data Import & Textured Mesh Viewer**:
  - Directly import `All Data` `.zip` archives or extracted folders exported from **3D Scanner App (Laan Labs)**, as well as standalone `.obj`, `.ply`, `.xyz`, and `.csv` files.
  - Preserves and renders **textured `textured_output.obj` (+ `.mtl` + texture atlas)** natively via `ModelIO + SceneKit`, including accurate surface hit-testing for 3D point-to-point distance measurement.
  - Back-projects 16-bit LiDAR depth maps, confidence maps, RGB keyframes, and `cameraPoseARFrame` on-device into colored point clouds, and supports one-tap conversion into an on-device 3DGS training project.
- **Three Fully On-Device Reconstruction Pipelines**:
  1. **Point Cloud & Mesh**: C++ 64-shard voxel-grid hashing, memory guard with automatic pause-save, live photo-coverage guidance, and open exports (`PLY` binary/ASCII, `XYZ`, `CSV`, `LAS`, `LAZ`, `ASTM E57`, `OBJ`, `STL`, `GLB`).
  2. **3D Gaussian Splatting (3DGS)**: On-device Metal GPU training (`msplat-ios`) with 100-step resumable checkpoints, thermal/memory throttling, and 60fps `MetalSplatter` preview (`scene.ply`).
  3. **Apple Photogrammetry (Object Capture)**: Native `RealityKit` `ObjectCaptureSession` + `PhotogrammetrySession` supporting both **Object** mode and iOS/iPadOS 18+ **Area** mode with on-device textured `.usdz` output.
- **Archive Management & Disk Size Visibility**:
  - Every archived scan across Point Cloud, 3DGS, and Photogrammetry lists displays its real on-disk storage footprint (`KB / MB / GB`) computed asynchronously.
  - Includes 3D point-to-point measurement, 3D point/polygon annotations (perimeter & area, GeoJSON / CSV+WKT / DXF export), tags & collections, and direct access via the iPadOS/iOS **Files** app.

---

## Installation

### Option 1: Without a Mac or Paid Developer Account (GitHub Actions + Sideloadly)

This repository includes [`.github/workflows/ios-build.yml`](.github/workflows/ios-build.yml), which automatically builds **`LiDARScanner-unsigned.ipa`** on GitHub's `macos-15` runner on every push to `main` (or manual dispatch).

1. Download the `LiDARScanner-unsigned-ipa` artifact from the **Actions** tab and extract `LiDARScanner-unsigned.ipa`.
2. Install the classic web installers of iTunes and iCloud together with [Sideloadly](https://sideloadly.io/) on Windows, and sign/install onto your iPad Pro / iPhone Pro via USB using a free personal Apple ID.
3. For detailed Windows setup and 7-day data-preserving refresh steps, see [`GUIDE_BUILD_AND_INSTALL.md`](GUIDE_BUILD_AND_INSTALL.md) (in Chinese).

> [!NOTE]
> Free personal Apple ID profiles expire every 7 days. **Do not delete the app** when refreshing — reinstall over the existing app using the same Apple ID to preserve all local scans.

### Option 2: Build from Source with Xcode on macOS

Requires a LiDAR-equipped iPad or iPhone (iOS / iPadOS 18+) and a Mac with Xcode 16.4+:

```sh
brew install xcodegen cmake
bash scripts/setup.sh
```

Open `LiDARScanner.xcodeproj`, select your Apple Account Team under **Signing & Capabilities**, connect your physical device, and press `⌘R`.

---

## Output Data & Coordinate Systems

| File | Description |
| :--- | :--- |
| `points.ply` / `points-ascii.ply` | Binary / ASCII colored point cloud (XYZ, RGB, confidence) |
| `points.las` / `points.laz` / `points.e57` | ASPRS LAS/LAZ and ASTM E57 point cloud formats |
| `points.xyz` / `points.csv` | Plain-text coordinates and tabular export |
| `mesh.obj` | ARKit surface mesh (also exportable as `.stl`, `.ply`, `.glb`) |
| `textured_output.obj` + `.mtl` + textures | Imported textured 3D mesh (exportable as ZIP) |
| `images/` + `keyframes.json` | Saved RGB keyframes and camera poses for 3DGS reuse |
| `scene.ply` | On-device trained 3D Gaussian Splatting scene |
| `metadata.json` | Full capture parameters, timestamps, coordinate frame, and tags |

- **Coordinate systems**: Exported point clouds use a local right-handed metric frame with **+Z up** (`(X, Y, Z) = (x, -z, y)` from ARKit). Gaussian datasets and imported textured OBJs preserve ARKit world coordinates (**+Y up**, meters).

---

## Architecture

| Path | Responsibility |
| :--- | :--- |
| `LiDARScanner/ScanModel.swift` | LiDAR capture session, unified point cloud/mesh/keyframe recording, archive management |
| `LiDARScanner/ThreeDScannerAppImporter.swift` | 3D Scanner App importer, RGB-D back-projection, 3DGS reuse converter, directory size helper |
| `LiDARScanner/DepthProcessor.swift` & `Core/` | Depth processing, C++ sharded voxel deduplication, multi-format exporters |
| `LiDARScanner/Gaussian/` | 3DGS capture, resumable checkpoints, and `msplat-ios` native bridge |
| `LiDARScanner/Photogrammetry/` | Apple `ObjectCaptureSession` and `PhotogrammetrySession` integration |
| `LiDARScanner/Views/` | SwiftUI views, textured ModelIO/SceneKit 3D viewer, measurement, and annotations |
| `LiDARScanner/zh-Hans.lproj/` | Complete Simplified Chinese localization |
| `.github/workflows/ios-build.yml` | GitHub Actions unsigned `.ipa` build and release workflow |

---

## License, Citation & Acknowledgments

Released under the **[MIT License](LICENSE)** (provided "AS IS", without warranty of any kind). See [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md) and [`AI_DISCLOSURE.md`](AI_DISCLOSURE.md) for full provenance details.

Built upon upstream open-source work:
- **[Dominik-Hagmann/lidar-scanner-ios](https://github.com/Dominik-Hagmann/lidar-scanner-ios)** (MIT) — Original iOS/iPadOS LiDAR Scanner App by Dominik Hagmann (University of Vienna / Institute of Archaeology IARH, Zagreb; supported by HRZZ / RIM Project).
- **[scier/MetalSplatter](https://github.com/scier/MetalSplatter)** — Metal-accelerated 3D Gaussian Splatting renderer.
- **[frs0n/msplat-ios](https://github.com/frs0n/msplat-ios)** — On-device Metal 3DGS training engine.

Upstream citation ([`CITATION.cff`](CITATION.cff)):
> Hagmann, D. (2026). *LiDAR Scanner App for iPhone and iPad* (Version 1.3.0, Build 5) [Computer software]. GitHub. https://github.com/Dominik-Hagmann/lidar-scanner-ios
