# AI Agent 操作指南（AI_AGENT_GUIDE）

> 本文件专为**接手操作用户车机与安卓手机的 AI Agent** 编写。  
> 目标：在用户授权的前提下，安全、可验证、可回滚地为中国大陆区特斯拉开启 **① 远程哨兵录像回放** 与 **② 实时摄像头（Live Camera）**，并完成 **③ 安卓端 App 补丁安装与验收**。

---

## 硬性安全规则（务必遵守）

1. **绝不盲套偏移**：本仓库内置的二进制偏移仅对应车机固件 **`2026.26.200.11`**（AMD / MCU3 / HW4 / CN）与安卓 App **`4.64.0-5016`**。执行任何 patch 前必须先核对原版字节或 MD5，不匹配立即停止并按「适配其他版本」流程重新定位。
2. **只做内存临时覆盖，绝不改只读根文件系统**：所有车机修改都在 `/tmp`（tmpfs）+ `mount --bind`，长按方向盘双滚轮重启即可恢复原厂。
3. **车机环境变量注意点**：非登录 SSH 会话里默认 `PATH` 常不含 `/usr/local/bin`，调用 `lv` / `sdv` 时务必显式加 `PATH=/usr/local/bin:$PATH` 或用 `/usr/local/bin/lv`、`/usr/local/bin/sdv`。
4. **不要猜车机工具**：`2026.26.200.11` rootfs 没有 `python3` / `readelf` / `objdump` / `nm`，但有 `dd` / `od` / `hexdump` / `awk` / `md5sum`。反汇编和 APK 打包一律在**用户电脑**上执行。
5. **先确认需求范围与手机系统再动手**：
   - 只要**远程哨兵录像回放** → 只需跑车机 `enable-remote-dashcam.sh`，**安卓和 iOS 官方 App 都直接能用，无需改手机**；
   - 要**远程哨兵录像回放 + 实时摄像头** → 车机跑 `enable-live-camera.sh` + 手机端处理：
     - **安卓**：可直接卸载原官方包后安装 Releases 的 `Tesla-4.64.0-LiveCam-android.apk`（`arm64-v8a`），或用 `android/patch_android_apk.py` 从用户官方包现场重打包；
     - **iOS**：**必须由用户自行重打包并用自己的证书重签名**（本仓库不含 iOS 成品 IPA），免费个人 Apple ID 重签还需注入 Keychain 修复 dylib（否则每次重登、手机钥匙无法设置）。

---

## 阶段 1：车机环境体检（只读，先做这一步）

拿到用户的车机 root SSH 连接方式（例如 `ssh -i <key> -p 2200 root@127.0.0.1`）后，先跑一次只读体检：

```sh
ssh <你的SSH参数> '
export PATH=/usr/local/bin:/sbin:/usr/sbin:/bin:/usr/bin
echo "=== 固件版本 ==="
cat /etc/tesla-release 2>/dev/null || cat /etc/os-release | head -n 5
echo "=== 现有挂载 ==="
grep -E "QtCarServer|libQtCarGUI|remote_dashcam|allplay" /proc/mounts || echo "(无)"
echo "=== 二进制 MD5 ==="
md5sum /usr/tesla/UI/bin/QtCarServer /usr/tesla/UI/lib/libQtCarGUI.so.1.0.0
echo "=== /tmp 空间 ==="
df -hm /tmp
echo "=== 关键服务 ==="
sv status qtcar-carserver qtcar dashcam-server webrtc-comms hermes-livestream 2>&1 || true
echo "=== 车辆数据值 ==="
for k in VAPI_countryCode VAPI_connectivityPackage FEATURE_CamViewerServiceEnabled GUI_CamViewerServiceEnabled GUI_mobileCameraAccessEnabled GUI_mobileAccessEnabled GUI_sentryModeState GUI_dashcamDriveMissing; do
  printf "%s=%s\n" "$k" "$(lv "$k" 2>/dev/null || echo ?)"
done
'
```

### 体检判定标准

| 检查项 | 期望值 | 不满足时怎么处理 |
|---|---|---|
| `VAPI_connectivityPackage` | `"Premium"` | 远程回放与实时画面依赖高级车载娱乐服务，先告知用户 |
| `GUI_dashcamDriveMissing` | `"false"` | 无录像 U 盘时无法回放录像，提醒用户插好 U 盘 |
| `QtCarServer` MD5 | `a9f5580d85fa427c6074128dc7219079` | 不同固件请先走下方「适配其他车机固件」重新定位偏移 |
| `libQtCarGUI.so.1.0.0` MD5 | `987e27283d433572231e6212768b82eb` | 若用户已挂载其它 mod，先核对目标 3 处偏移字节是否仍为原版 |
| `/tmp` 可用空间 | 仅回放 ≥ 40 MB；含实时画面 ≥ 130 MB | 不足则不要盲目复制 84 MB 的 `libQtCarGUI.so.1.0.0` |

---

## 阶段 2：车机端部署

### 路径 A：仅开启「远程哨兵录像回放」（官方 App 即可用，最轻量）

```sh
ssh <你的SSH参数> 'sh -s' < enable-remote-dashcam.sh
```

脚本会自动完成：
1. 校验 `QtCarServer` 3 处原版字节 → patch 到 `/tmp/QtCarServer.patched`；
2. 优先用 `/usr/bin/xpin exceptions add -i` 注册单文件 XPin 例外，若内核仍因 `buried_kind="verity"` 拒绝则自动回退 `echo 0 > /sys/kernel/security/xpin/enforce`；
3. `mount --bind` 覆盖 `/usr/tesla/UI/bin/QtCarServer` 并重启 `qtcar-carserver`；
4. 自动确保 `FEATURE_CamViewerServiceEnabled=true`、`GUI_CamViewerServiceEnabled=true`；
5. **用单文件 `mount --bind` 把 `/tmp/.remote_dashcam_enabled.keep` 锁死在 `/tmp/dashcam/remote_dashcam_enabled`** —— 防止下车锁车/再上车唤醒时，未 patch 的 `QtCar`（`DashCamManager::remoteFeaturesChanged()` → `clearSentinel()`）删掉标志文件。

### 路径 B：同时开启「远程哨兵录像回放 + 实时摄像头（Live Camera）」

```sh
ssh <你的SSH参数> 'sh -s' < enable-live-camera.sh
```

除路径 A 的全部工作外，额外完成：
1. patch `QtCarServer` 的 `VehicleUtils::hasWebcamLocale()`（偏移 `0xc24630` → `return true`）；
2. patch `libQtCarGUI.so.1.0.0` 的 `hasMobileDashcamViewer` / `mobileDashcamViewerEnabled` / `hasWebcamLocale`（3 处偏移：`0x3ce8f97`、`0x3ce8fe0`、`0x3cf3c20`）并 bind-mount 重启 `qtcar`；
3. 持久化开启 `FEATURE_CamViewerServiceEnabled`、`GUI_CamViewerServiceEnabled`、`GUI_mobileCameraAccessEnabled`；
4. 检查并启动 `hermes-livestream`；
5. 同样用单文件 `mount --bind` 锁死 `/tmp/dashcam/remote_dashcam_enabled`。

> **休眠保活说明**：所有改动都在 tmpfs + bind-mount。正常**下车锁车/休眠再上车**时挂载点与 XPin 状态均保留；**长按方向盘双滚轮重启车机**后会清空恢复原厂，需重跑一次脚本。

---

## 阶段 3：手机端部署（仅「实时摄像头」需要）

> **区分平台**：
> - **安卓（Android）**：本仓库已提供可直接安装的成品包（`release/Tesla-4.64.0-LiveCam-android.apk`，`arm64-v8a`）与一键重打包脚本。用户卸载原官方包后**可以直接装成品 APK**，无需自己折腾签名；想零信任第三方包时再走下方情况 2 现场自制。
> - **iPhone（iOS）**：受 Apple 签名机制限制，**不能直接安装别人打包的 IPA**。需明确告知用户：iOS 必须自己准备对应版本脱壳 IPA，对其中的 `main.jsbundle`（Hermes v96）中同名的 4 个门控函数打补丁并重算末尾 SHA-1，再使用自己的 Apple ID（轻松签 / Sideloadly，免费证书需同时注入 Keychain 修复 dylib，且 7 天续签）或付费开发者证书 / TrollStore 自行重签名安装。

先用 ADB 确认安卓手机已连上且看到当前安装的 Tesla App 版本：

```sh
adb devices
adb shell dumpsys package com.teslamotors.tesla | grep -E "versionName|versionCode"
```

### 情况 1：本地 `release/` 已有成品包（或用户从 Releases 下载了 `Tesla-4.64.0-LiveCam-android.apk`）

```sh
adb uninstall com.teslamotors.tesla
adb install release/Tesla-4.64.0-LiveCam-android.apk
```

### 情况 2：从用户手机上的官方 `4.64.0-5016` 现场打补丁并签名（推荐）

```sh
# 1. 拉取手机上的官方包
APK_PATH=$(adb shell pm path com.teslamotors.tesla | head -n 1 | sed 's/^package://;s/\r//')
adb pull "$APK_PATH" /tmp/tesla-base.apk

# 2. 一键 patch + zipalign + apksigner 签名
python3 android/patch_android_apk.py /tmp/tesla-base.apk release/Tesla-4.64.0-LiveCam-android.apk

# 3. 卸载原版（重签名无法覆盖安装）并安装补丁版
adb uninstall com.teslamotors.tesla
adb install release/Tesla-4.64.0-LiveCam-android.apk
```

> 若用户手机是 **split APK**（`pm path` 返回多行，例如 Google Play 版），需拉取全部 split 并仅重打包 `base.apk`，再用 `adb install-multiple` 一起安装且用同一 keystore 全部重签；推荐直接用国内应用商店的 `4.64.0-5016` 单 APK。

### 情况 3：手机装完后的必须步骤（提醒用户）
1. 打开新装的 Tesla App，用原中国区账号登录；
2. 走到车旁**重新配对手机钥匙**；
3. 车机中控屏打开：**控制 → 安全 → 哨兵模式（开）** 与 **通过手机应用程序查看摄像头（开）**。

---

## 阶段 4：端到端验收清单（必须逐项核对，不要口头宣称成功）

### 4.1 车机侧验收

```sh
# 用对应脚本的 status 子命令一键检查：
ssh <你的SSH参数> 'sh -s status' < enable-live-camera.sh
# 或仅回放模式：
ssh <你的SSH参数> 'sh -s status' < enable-remote-dashcam.sh
```

验收指标：
- `/proc/mounts` 中能看到 `/usr/tesla/UI/bin/QtCarServer` 与 `/tmp/dashcam/remote_dashcam_enabled`（完整模式还应看到 `/usr/tesla/UI/lib/libQtCarGUI.so.1.0.0`）；
- `qtcar-carserver`、`dashcam-server`、`webrtc-comms` 均为 `run`（实时模式 `hermes-livestream` 也为 `run`）；
- `lv FEATURE_CamViewerServiceEnabled`、`GUI_CamViewerServiceEnabled` 均为 `"true"`（实时模式 `GUI_mobileCameraAccessEnabled` 也为 `"true"`）；
- 手机点开「行车记录仪查看器」时，`/var/log/dashcam-server/current` 出现 `Incoming Message: (11): list_events` 与 `Found N SentryClips` / `Found N SavedClips`，**不再出现** `Remote dashcam disabled`。

### 4.2 手机侧验收与常见坑排查

- **完全划掉重开 Tesla App** 再测（App 会缓存旧的 `vehicleConfig` / `vehicleState`）。
- **如果车上装了 `allplay-tesla`（CarPlay）**：务必确认手机**没有连在车机的 AllPlay Wi-Fi 热点上**（热点默认不共享蜂窝网），先关 Wi-Fi 用 4G/5G 测。
- **测试条件**：车处 P 挡、U 盘已挂载、哨兵模式已开启（实时摄像头要求车已锁且车内无人，或符合车端授权条件）。
- **下车再上车复测**：验证锁车下车后再回到车内/在车外打开 App，检查 `/tmp/dashcam/remote_dashcam_enabled` 挂载点仍在且 `dashcam-server` 未报 `Remote dashcam disabled`。

---

## 阶段 5：适配其他固件 / 其他版本 App

### 5.1 适配其他车机固件
1. 拉取车机原版文件到电脑：
   ```sh
   ssh <你的SSH参数> 'cat /usr/tesla/UI/bin/QtCarServer' > QtCarServer
   ssh <你的SSH参数> 'cat /usr/tesla/UI/lib/libQtCarGUI.so.1.0.0' > libQtCarGUI.so.1.0.0
   ```
2. 安装分析依赖：`pip install -r requirements.txt`
3. 用 `tools/dissym.py` 定位关键函数及文件偏移（注意区分虚拟地址 VA 与 ELF 文件偏移）：
   ```sh
   python3 tools/dissym.py QtCarServer hasMobileDashcamViewer
   python3 tools/dissym.py QtCarServer mobileDashcamViewerEnabled
   python3 tools/dissym.py QtCarServer hasWebcamLocale
   python3 tools/dissym.py libQtCarGUI.so.1.0.0 hasMobileDashcamViewer
   python3 tools/dissym.py libQtCarGUI.so.1.0.0 mobileDashcamViewerEnabled
   python3 tools/dissym.py libQtCarGUI.so.1.0.0 hasWebcamLocale
   ```
4. 在 `hasMobileDashcamViewer` 里找 `cmp r32, 0x434e` 后的 `jne`（`75` → `eb`），将 `mobileDashcamViewerEnabled` 与 `hasWebcamLocale` 入口改为 `b8 01 00 00 00 c3`（`mov eax, 1; ret`），更新脚本里的偏移和原版字节校验后再运行。

### 5.2 适配其他版本安卓 Tesla App
详见 [android/README.md](android/README.md#三适配其它版本的安卓-tesla-app)，用 `tools/readex.py` + `hermes-dec` 重新定位 5 个函数偏移后更新 `android/patch_android_bundle.py`。

---

## 阶段 6：一键回滚

```sh
# 仅回放脚本回滚：
ssh <你的SSH参数> 'sh -s revert' < enable-remote-dashcam.sh

# 完整脚本回滚：
ssh <你的SSH参数> 'sh -s revert' < enable-live-camera.sh

# 或直接长按方向盘双滚轮重启车机，所有 /tmp 补丁与 bind-mount 全部自动清空。
```
