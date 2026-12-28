# 安卓端 Tesla App 实时摄像头补丁（4.64.0-5016）

> **只看「远程哨兵录像回放」不需要改手机 App**，官方 App 即可使用。  
> 只有需要**「实时摄像头 / Live Camera」**画面时，才需要安装打过补丁的手机 App（因为官方 App 端另有 `isCNUser` 地区门控）。

---

## 一、补丁改了什么

目标版本：中国区官方 Android Tesla App **`4.64.0-5016`**（欢太 / 应用商店单包，包名 `com.teslamotors.tesla`）。

- 原版 `assets/index.android.bundle`（Hermes bytecode v96）：
  - 大小：`105,985,476` 字节
  - MD5：`ca2f8234a9e27f7bc3024138d628cf78`
  - SHA-256：`a207ac988cce0db15a6d9f0d3ca1cfa42f50833f86f6e75cde8d6361152b5b8a`
- 补丁版 `index.android.bundle`：
  - MD5：`15a397ac50aa76adc0e39aa077bf0c7b`

仅修改 `assets/index.android.bundle` 中的 **5 个 Hermes 函数**（整体替换为 `LoadConstTrue r0; Ret r0`，即字节 `78 00 5c 00` + 零填充），再重算文件末尾 20 字节 SHA-1，其余文件（so、资源、代码）一字节不动：

| 函数名 | Function ID | 文件偏移 | 函数大小 | 作用 |
|---|---:|---|---:|---|
| `isWebcamAvailable` | `#38974` | `0x03c17fc2` | 34 B | 跳过 CN 分支的实时摄像头可用性检查 |
| `canShowWebcamForSentryNotification` | `#109103` | `0x0458e6e7` | 62 B | 哨兵报警通知允许直接跳转实时摄像头 |
| `capableShowingWebcam` | `#109104` | `0x0458e725` | 101 B | 绕过 `!getIsCNUser(state) && canShowWebcam(vehicle)` |
| `shouldShowVehicleCameraRow` | `#123706` | `0x047bac89` | 77 B | 强制显示车辆主页「实时摄像头」行 |
| `canShowWebcam` | `#158836` | `0x04d8114b` | 213 B | 实时画面页跳过门控弹窗与前置拦截 |

---

## 二、两种获取方式

### 方式 A：直接安装成品 APK（最省事，安卓可直接用）

**64 位安卓手机（`arm64-v8a`，近几年主流安卓机均适用）可以直接安装成品包**，无需自己重打包或申请证书：

如果你已经拿到了成品 `Tesla-4.64.0-LiveCam-android.apk`（放在本仓库 `release/` 目录或从 GitHub Releases 下载，MD5 `ca68f5daa2def12f82000d16ab9b5797`）：

1. **先卸载手机上原来的官方 Tesla App**（因为重签名密钥与官方不同，直接覆盖安装会报 `INSTALL_FAILED_UPDATE_INCOMPATIBLE`）。
2. 安装成品包（直接手机点安装，或电脑 ADB）：
   ```sh
   adb uninstall com.teslamotors.tesla
   adb install release/Tesla-4.64.0-LiveCam-android.apk
   ```
3. 打开 App 登录原中国区账号 → 走到车旁**重新配对一次手机钥匙**。

### 方式 B：用自己手机上的官方包一键自制（推荐，零信任第三方包）

> 依赖：Python 3.10+、Java `keytool`、Android SDK Build-Tools（`zipalign` + `apksigner`）。脚本本身只用 Python 标准库，无需 pip 安装任何依赖。

1. 从手机提取官方 `4.64.0-5016` 安装包：
   ```sh
   adb shell pm path com.teslamotors.tesla
   # 记下 package:/data/app/.../base.apk 路径并拉取：
   adb pull /data/app/.../base.apk tesla-base.apk
   ```
2. 一键打补丁 + 对齐 + 自签名：
   ```sh
   python3 android/patch_android_apk.py tesla-base.apk release/Tesla-4.64.0-LiveCam-android.apk
   ```
   - 脚本会严格校验原版 `assets/index.android.bundle` 的大小、MD5、末尾 SHA-1 和 5 处函数头字节；不匹配会直接中止。
   - 会保持 `assets/index.android.bundle` 为 **不压缩（`ZIP_STORED`）**（Hermes 运行时 mmap 需要），再执行 `zipalign -p 4` 和 `apksigner sign`。
   - 首次运行如未传 `--keystore`，会自动生成本地 `livecam-local.keystore`（请妥善保管，**不要提交到 Git**）。
3. 卸载原版并安装自制包：
   ```sh
   adb uninstall com.teslamotors.tesla
   adb install release/Tesla-4.64.0-LiveCam-android.apk
   ```

> 若只想单独处理 `index.android.bundle` 文件，也可直接运行：
> ```sh
> python3 android/patch_android_bundle.py index.android.bundle index.android.bundle.patched
> ```

---

## 三、适配其它版本的安卓 Tesla App

如果用户手机上是其它版本（不是 `4.64.0-5016`），`patch_android_bundle.py` 会因 MD5 不匹配拒绝执行。AI Agent 按下面流程重新定位 5 个偏移即可：

1. 解压用户 APK 里的 `assets/index.android.bundle`。
2. 安装 `hermes-dec==0.1.8`：
   ```sh
   pip install hermes-dec==0.1.8
   ```
3. 用仓库自带的 `tools/readex.py` 逐个查出 5 个函数的 `offset` 和 `bytecodeSizeInBytes`：
   ```sh
   python3 tools/readex.py index.android.bundle dis isWebcamAvailable
   python3 tools/readex.py index.android.bundle dis canShowWebcamForSentryNotification
   python3 tools/readex.py index.android.bundle dis capableShowingWebcam
   python3 tools/readex.py index.android.bundle dis shouldShowVehicleCameraRow
   python3 tools/readex.py index.android.bundle dis canShowWebcam
   ```
   （如果 `canShowWebcam` 匹配到多个同名函数，选参数为 1、体内包含 `showPrompts` / `hermesConnected` 或位于实时摄像头页面模块的那一个。）
4. 将新偏移与大小填入 `patch_android_bundle.py` 的 `TARGETS`，同样替换为 `78 00 5c 00` + 零填充，并重算末尾 20 字节 SHA-1。

---

## 四、使用与排错提示

- **安装前必须先完成车机侧配置**（见仓库根目录 `enable-live-camera.sh` 与 `AI_AGENT_GUIDE.md`），否则手机会出现入口但点开黑屏/一直转圈。
- **车机侧必须开启哨兵模式**、车内「通过手机应用程序查看摄像头」、且车辆处于 P 挡。
- **如果车上同时装了 `allplay-tesla`（CarPlay）**：测试时请确认手机**没有连在车机 AllPlay Wi-Fi 热点上**（默认不共享蜂窝网），请切到 4G/5G 蜂窝网络再测。
- **关于 iOS 端（不能直接用安卓包，也无法直接装别人的 IPA）**：iOS 必须自行获取脱壳 IPA，按相同原理修改 `main.jsbundle`（Hermes v96）里的 4 个对应门控函数并重算末尾 SHA-1，再用**自己的 Apple ID / 证书**重签名安装；免费个人 Apple ID 重签会丢失共享钥匙串组（`keychain-access-groups`），必须额外注入 Keychain 修复 dylib 才能保持登录态和配对手机钥匙（付费开发者账号 / TrollStore 可保留原包 entitlements）。
