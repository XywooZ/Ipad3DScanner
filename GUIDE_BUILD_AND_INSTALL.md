# Windows + GitHub Actions + USB 侧载安装指南（iPad Pro 2022）

本指南用于在**没有 Mac、没有付费 Apple Developer 账号**的情况下，将本项目编译为 `.ipa` 并通过 USB 线安装到你的 iPad Pro 2022。

---

## 第一步：推送代码到 GitHub 并触发自动编译

1. 登录 [GitHub](https://github.com/)，新建一个仓库（例如 `Ipad3DScanner`）。
   - **提示**：设为 **Public（公开）** 仓库时，GitHub Actions 的 macOS 构建完全免费不限量；若设为 Private（私有）仓库，免费账号每月约有 200 分钟 macOS 构建额度。
2. 在本目录（`d:\PROJ\Ipad3DScanner`）执行以下命令推送代码（把 `<你的用户名>` 替换为实际 GitHub 用户名）：
   ```powershell
   git remote add origin https://github.com/<你的用户名>/Ipad3DScanner.git
   git push -u origin main
   ```
3. 打开 GitHub 仓库的 **Actions** 标签页，等待 **`Build iPadOS Unsigned IPA`** 运行完成（首次构建需编译 `msplat` 引擎，约 6–10 分钟；后续有缓存约 3–5 分钟）。
4. 构建变绿后，点击该次运行记录，拉到页面底部 **Artifacts** 区域，下载 **`LiDARScanner-unsigned-ipa`** 并解压得到 `LiDARScanner-unsigned.ipa`。

---

## 第二步：Windows 准备依赖与 Sideloadly（注意避坑！）

> **重要避坑**：在 Windows 上使用 Sideloadly，**不要**用微软商店（Microsoft Store）版的 iTunes、iCloud 或 Apple Devices（商店版沙盒限制会导致 Sideloadly 报 `Anisette` 或驱动识别失败）。必须安装**官网网页版 `.exe` 安装包**（在 Sideloadly 官网下载页下方直接附有官方直链）：

1. **安装网页版 iTunes（64-bit `.exe`）**：如之前装过微软商店版 iTunes / Apple Devices，请先卸载；然后从 [https://sideloadly.io/](https://sideloadly.io/) 页面提供的链接下载并安装网页版 iTunes，装完插上 iPad USB 线并在 iPad 屏幕上点击 **「信任此电脑」**。
2. **安装网页版 iCloud（`.exe`）**：同样从 [https://sideloadly.io/](https://sideloadly.io/) 页面提供的链接下载安装（提供 Apple ID 签名所需的本地认证组件）。
3. **安装 Sideloadly（Windows 64-bit）**：从 [https://sideloadly.io/](https://sideloadly.io/) 下载并安装。

---

## 第三步：通过 USB 签名并安装到 iPad Pro

1. 打开 **Sideloadly**，确认 **iDevice** 栏已识别到你的 iPad Pro。
2. 将 `LiDARScanner-unsigned.ipa` 拖入 Sideloadly 的 IPA 图标处。
3. 在 **Apple Account** 中输入你的**免费个人 Apple ID** 邮箱，点击 **Start**，按提示输入密码与双重认证验证码（仅用于向 Apple 申请免费 7 天个人调试签名）。
4. 安装完成后，在 iPad 上做两步首次授权：
   - **信任证书**：`设置 → 通用 → VPN 与设备管理` → 点开你的 Apple ID 开发者证书 → 点 **信任**。
   - **开启开发者模式**：`设置 → 隐私与安全性 → 开发者模式` → 打开开关（按提示重启 iPad 后确认开启）。
5. 回到桌面打开 **LiDAR Scanner**，允许相机权限，即可开始扫描房间！

---

## 关于 7 天续签与数据保留

- 免费个人 Apple ID 签名的 App 每 **7 天**到期一次。
- **切记不要删除 App**！到期前（或到期后）直接用 Sideloadly 用同一个 Apple ID 覆盖安装一次，或配置 [SideStore](https://sidestore.io/) 在 iPad 上一键无线续签，App 内的所有扫描记录与导入模型都会完整保留。
- 本 App 已开启 `UIFileSharingEnabled`，所有保存的扫描都可直接通过 iPad 自带 **「文件」App → 我的 iPad → LiDAR Scanner** 查看与拷贝。
