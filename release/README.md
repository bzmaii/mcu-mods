# 成品包目录（不随 Git 提交）

GitHub 单文件大小上限为 100 MB，且本仓库不含任何特斯拉官方专有二进制副本，因此成品 APK 不提交进 Git（已被 `.gitignore` 忽略）。

## 安卓成品包信息

| 项 | 值 |
|---|---|
| 文件名 | `Tesla-4.64.0-LiveCam-android.apk` |
| 适用版本 | Tesla Android `4.64.0-5016`（中国区） |
| 大小 | 约 826 MB |
| 成品 APK MD5（参考样本） | `ca68f5daa2def12f82000d16ab9b5797` |
| 补丁后 `index.android.bundle` MD5 | `15a397ac50aa76adc0e39aa077bf0c7b` |

## 获取方式

1. **GitHub Releases**：如仓库维护者已上传附件，从 Releases 下载 `Tesla-4.64.0-LiveCam-android.apk` 放到本目录即可。
2. **用官方包自行生成（推荐）**：从手机提取官方 `4.64.0-5016` APK，执行：
   ```sh
   python3 android/patch_android_apk.py tesla-base.apk release/Tesla-4.64.0-LiveCam-android.apk
   ```
   详见 [android/README.md](../android/README.md)。
