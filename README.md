# Tesla 远程哨兵录像回放 & 实时摄像头（中国大陆区）

让**中国大陆区**的特斯拉在手机 Tesla App 里使用：
1. **远程哨兵 / 行车记录仪录像回放（Remote Dashcam Viewer）** —— 仅改车机，**官方 App 即可用**；
2. **远程实时摄像头（Live Camera）** —— 车机端补丁 + 安卓端 Tesla App 补丁。

实测环境：Model Y · 车机固件 `2026.26.200.11`（MCU3 / Ryzen / HW4）· 中国区 Android Tesla App `4.64.0-5016`。

> ⚠️ 本项目仅用于个人对自己名下车辆的研究与学习。修改车机或 App 软件可能影响质保、违反服务条款，请自行评估风险。仓库不含任何特斯拉官方专有源码、固件或 APK 副本。

---

## 给 AI 看（推荐用法）

如果你打算让 AI（Claude Code / Codex / Antigravity / Cursor 等）帮你操作自己的车机和安卓手机，直接把仓库链接和下面这段话发给 AI 即可：

```text
请先阅读本仓库的 AI_AGENT_GUIDE.md，然后严格按照里面的阶段 1～4 流程帮我操作（不要跳过体检和原版字节/MD5 校验）。
我的车机 root SSH 连接方式是：……
我的需求是：[只开远程哨兵录像回放 / 远程哨兵录像回放 + 实时摄像头]，手机是安卓且已连接 ADB。
```

完整 AI 标准作业流程见 👉 **[AI_AGENT_GUIDE.md](AI_AGENT_GUIDE.md)**。

---

## 功能与文件一览

| 目标功能 | 需要改哪里 | 对应脚本 / 文档 |
|---|---|---|
| **仅远程哨兵录像回放** | 只改车机 `QtCarServer` + 锁死远程标志文件（**安卓 / iOS 官方 App 均直接可用，无需重打包**） | [enable-remote-dashcam.sh](enable-remote-dashcam.sh) |
| **远程哨兵回放 + 实时摄像头** | 车机 `QtCarServer` + `libQtCarGUI.so.1.0.0` + `hermes-livestream` + 手机端补丁 App | [enable-live-camera.sh](enable-live-camera.sh) |
| **实时摄像头 · 安卓手机端** | **可直接安装本仓库 Releases 的成品 APK**（`arm64-v8a`，先卸载原官方包即可直装），也支持用官方包一键自制 | [android/README.md](android/README.md) · [patch_android_apk.py](android/patch_android_apk.py) |
| **实时摄像头 · iOS 手机端** | **无法直接安装现成包，需自行脱壳/重打包并用自己的证书重签名**（免费 Apple ID 还需注入 Keychain 修复 dylib） | 见下方「手机端说明」与 [完整方案.md](完整方案.md#三手机端详细分析与补丁安卓成品--ios-自签说明) |
| **AI 自动化操作手册** | 体检 → 校验 → 部署 → 验收 → 适配新版本 → 回滚 | [AI_AGENT_GUIDE.md](AI_AGENT_GUIDE.md) |
| **完整技术原理与偏移表** | 根因分析、反汇编细节、休眠保活原理、App 端分析 | [完整方案.md](完整方案.md) |
| **反汇编 / 适配新版本工具** | 重新定位车机 ELF 偏移与 App Hermes 函数偏移 | [tools/](tools/) · [requirements.txt](requirements.txt) |
| **成品安卓 APK 目录** | 存放 / 下载 `Tesla-4.64.0-LiveCam-android.apk`（不随 Git 提交，从 GitHub Releases 下载） | [release/README.md](release/README.md) |

---

## 核心原理（三句话）

1. **远程哨兵录像回放**：车机 `QtCarServer` 里的 `hasMobileDashcamViewer()` / `mobileDashcamViewerEnabled()` 硬编码了「中国区 `CN` → `false`」，导致不向云端上报能力位；且 `dashcam-server` 依赖标志文件 `/tmp/dashcam/remote_dashcam_enabled`，未打补丁的 `QtCar`（`libQtCarGUI.so` 的 `DashCamManager::remoteFeaturesChanged()`）会在锁车/唤醒时主动删掉它。**解法**：patch 二进制 + **单文件 `mount --bind` 锁死标志文件**（`QtCar` 删不掉，`EBUSY`），休眠唤醒不失效，长按双滚轮重启即恢复原厂。
2. **实时摄像头（车机侧）**：`QtCarServer` 与 `libQtCarGUI.so.1.0.0` 中的 `VehicleUtils::hasWebcamLocale()` 是国家白名单（不含 `CN`），导致车机不展示/拒绝手机摄像头访问授权。patch 该函数并开启 `GUI_mobileCameraAccessEnabled` + 运行 `hermes-livestream` 即可。
3. **实时摄像头（安卓 App 侧）**：官方中国区 Tesla App `4.64.0-5016` 里本身就包含完整实时摄像头代码，只是被 5 个 Hermes 函数（`isWebcamAvailable` / `capableShowingWebcam` / `shouldShowVehicleCameraRow` / `canShowWebcam` / `canShowWebcamForSentryNotification`）拦住。用 [android/patch_android_apk.py](android/patch_android_apk.py) 将这 5 个函数置 `true`、重算末尾 SHA-1 并重签名即可。

---

## 快速开始

### 前置条件
1. 车机已获取 root SSH 权限，固件为 CN `2026.26.200.11`（其它版本先按 [AI_AGENT_GUIDE.md](AI_AGENT_GUIDE.md#阶段-5适配其他固件--其他版本-app) 重新定位偏移）。
2. 车辆已开通 **Premium 高级车载娱乐服务**、已插好录像 U 盘、处于 P 挡。
3. 手机已配对手机钥匙。

### 1. 车机端启用

**选项 A：只开远程哨兵录像回放（最轻量，不占 84 MB `/tmp`）**
```sh
ssh -i <私钥> -p 2200 root@127.0.0.1 'sh -s' < enable-remote-dashcam.sh
# 查看状态：
ssh -i <私钥> -p 2200 root@127.0.0.1 'sh -s status' < enable-remote-dashcam.sh
```

**选项 B：同时开启远程哨兵录像回放 + 实时摄像头**
```sh
ssh -i <私钥> -p 2200 root@127.0.0.1 'sh -s' < enable-live-camera.sh
# 查看状态：
ssh -i <私钥> -p 2200 root@127.0.0.1 'sh -s status' < enable-live-camera.sh
```

> 全部改动均位于 `/tmp`（tmpfs）+ `mount --bind`：**正常下车休眠再上车继续有效**；**长按方向盘双滚轮重启车机后全部自动恢复原厂**。

### 2. 手机端启用实时摄像头（仅需要实时画面时做；只看录像回放可跳过）

- **安卓手机（可直接用成品包，最省事）**：
  - 本仓库 Releases 提供的 `Tesla-4.64.0-LiveCam-android.apk`（`arm64-v8a`，64 位安卓通用）已打好补丁并完成签名，**卸载手机原官方 Tesla App 后即可直接安装**，无需自己重打包或申请证书；装完登录原账号并重新配对一次手机钥匙即可。
  - 如果不放心第三方签名，也可以用自己手机里的官方 `4.64.0-5016` APK 一键自制（详见 [android/README.md](android/README.md)）：
    ```sh
    # 从官方 4.64.0-5016 APK 生成补丁版并自签名：
    python3 android/patch_android_apk.py tesla-base.apk release/Tesla-4.64.0-LiveCam-android.apk

    # 卸载官方包（重签名无法覆盖安装）后安装：
    adb uninstall com.teslamotors.tesla
    adb install release/Tesla-4.64.0-LiveCam-android.apk
    ```
- **iPhone / iOS 手机（必须自己重打包 / 自签名）**：
  - Apple 不允许直接安装他人签名的 IPA，本仓库也不提供 iOS 成品 IPA。
  - iOS 用户（或让 AI 协助）需要自行准备脱壳 IPA，对 `main.jsbundle`（Hermes v96）中同等门控函数（`capableShowingWebcam` / `shouldShowVehicleCameraRow` / `isWebcamAvailable` / `canShowWebcam`）打补丁、重算末尾 20 字节 SHA-1，再用**自己的 Apple ID / 开发者证书**通过轻松签（ESign）/ Sideloadly / TrollStore 重签名安装。
  - ⚠️ **免费个人 Apple ID 重签会丢失共享钥匙串权限**（导致每次冷启动重登、手机钥匙无法设置），重签时必须额外注入 Keychain 修复 dylib（例如 `TeslaKeychainFix.dylib`）；付费开发者账号或 TrollStore 可保留原包 entitlements。

安装完成后登录原账号、重新配对手机钥匙，并在车机中控屏打开「控制 → 安全 → 哨兵模式」与「通过手机应用程序查看摄像头」。

---

## 回滚

- **方式 1（最简单）**：长按方向盘双滚轮重启车机，所有 `/tmp` 补丁、XPin 例外与 `bind-mount` 自动清空。
- **方式 2（不重启车机回滚）**：
  ```sh
  ssh -i <私钥> -p 2200 root@127.0.0.1 'sh -s revert' < enable-remote-dashcam.sh
  # 如果跑的是完整版：
  ssh -i <私钥> -p 2200 root@127.0.0.1 'sh -s revert' < enable-live-camera.sh
  ```
- 如需同时还原 `sdv` 持久化开关：
  ```sh
  /usr/local/bin/sdv FEATURE_CamViewerServiceEnabled false
  /usr/local/bin/sdv GUI_CamViewerServiceEnabled false
  /usr/local/bin/sdv GUI_mobileCameraAccessEnabled false
  ```

---

## 免责声明

- 本项目仅供**个人名下车辆**的技术研究与学习，不构成任何官方支持或担保。
- 修改车机或 App 软件可能影响车辆质保、违反服务条款或带来未知风险，请自行评估并承担全部责任。
- 本仓库不含任何特斯拉官方专有二进制/APK 副本，仅提供原理说明、偏移表、补丁脚本与通用分析工具。
