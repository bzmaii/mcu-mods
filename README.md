# Tesla 远程哨兵录像回放

让**中国大陆区**的特斯拉在**官方 Tesla App** 里远程查看哨兵/行车记录仪录像（回放）。

实测成功：Model Y · 车机固件 `2026.26.200.11` · MCU3/Ryzen（Poppyseed 板、HW4）· 中国区 App `4.64.0-5016`。

> ⚠️ 本项目仅用于个人对自己名下车辆的研究与学习。修改车机软件可能影响质保、违反特斯拉服务条款，请自行评估风险。详见 [免责声明](#免责声明)。

---

## 目录

- [原理（一句话）](#原理一句话)
- [前置条件](#前置条件)
- [快速开始](#快速开始)
- [文件说明](#文件说明)
- [适配其他固件版本](#适配其他固件版本)
- [回滚](#回滚)
- [免责声明](#免责声明)

---

## 原理（一句话）

中国区车机的 `QtCarServer` 二进制里，`hasMobileDashcamViewer()` / `mobileDashcamViewerEnabled()` 两个函数**硬编码了「中国区 → 返回 false」**，导致车机不向特斯拉上报 `mobile_dashcam_viewer_version` / `mobile_dashcam_viewer_enabled`，App 于是不显示回放入口。

做法：patch 掉这两处 CN 判断（共 3 处字节），并绕开车机的 `xpin` 可执行文件安全模块 + 创建 `dashcam-server` 的远程录像标志文件。

> 关键结论：特斯拉中国云的中继**是通的**，App 的录像请求能正常打到车机。唯一要改的就是车机本地这两处判断 + 两道本地闸门。

## 前置条件

1. **已 root 的车机**，能 SSH 进去（例如 [Tesla-USB-Root](https://github.com/cz8s/Tesla-USB-Root) 类工具的反向 SSH 隧道）。
2. **车机固件版本**：`2026.26.200.11`（patch 偏移与固件版本强相关，其它版本需重新定位，见下文）。
3. **Premium 高级车载娱乐服务**（回放依赖 `hasPremiumConnectivity`）。
4. **已配对手机钥匙**、驻车（P 挡）。

## 快速开始

1. 把本文件夹拷到电脑上（不需要放进车机）。
2. 通过 SSH 进入车机（root）：
   ```sh
   ssh -i <id_tesla私钥> -p 2200 root@127.0.0.1
   ```
3. 执行脚本（把脚本内容传到车机后运行，或以 root 逐条执行）：
   ```sh
   sh enable-remote-dashcam.sh
   ```
4. 手机上**完全退出** Tesla App 再重开，进「安全性和驾驶员 / 安全」页 → 「行车记录仪查看器」。

> 配置开关 `FEATURE_CamViewerServiceEnabled` / `GUI_CamViewerServiceEnabled` 需先通过车机 `sdv` 工具持久化设为 `true`（脚本里没写，因为这一步是持久的、只需设一次）：
> ```sh
> sdv FEATURE_CamViewerServiceEnabled true
> sdv GUI_CamViewerServiceEnabled true
> ```

## 文件说明

| 文件 | 作用 |
|---|---|
| `enable-remote-dashcam.sh` | 一键脚本：关 xpin → patch 二进制 → bind-mount → 重启 QtCarServer → 建标志文件 |
| `完整方案.md` | 完整技术方案：根因分析、3 处 patch 字节、步骤、回滚、风险、App 端分析 |
| `tools/` | 反汇编/验证脚本（适配其它固件版本时重新定位 patch 偏移用） |
| `requirements.txt` | `tools/` 的 Python 依赖 |

## 适配其他固件版本

固件升级后 `QtCarServer` 二进制会变，上面的 patch 偏移（`0xc183f7` / `0xc1852c` / `0xc184f0`）很可能失效，需要重新定位：

1. 从车机拉取 `QtCarServer`：
   ```sh
   ssh root@车机 'cat /usr/tesla/UI/bin/QtCarServer' > QtCarServer
   ```
2. 找 CN 判断的位置（在 `.dynsym` 里找 `hasMobileDashcamViewer` / `mobileDashcamViewerEnabled`，反汇编找 `cmp r32, 0x434e`（即 "CN"）附近的 `jne`）：
   ```sh
   # 安装依赖
   pip install -r requirements.txt
   # 定位符号 + 反汇编
   python3 tools/dissym.py QtCarServer hasMobileDashcamViewer
   python3 tools/disaddr.py QtCarServer 0x<函数地址> 400
   ```
3. 把新偏移填进 `enable-remote-dashcam.sh`。

> `tools/` 说明：`dissym.py`（按符号名找函数并反汇编）、`disaddr.py`（按地址反汇编并解析 rip 相对字符串）、`pltsym.py`（解析 PLT 桩到符号名）、`readex.py`（提取 Hermes 字节码函数，配合 `hermes-dec` 分析 App 用）。

## 回滚

```sh
umount /usr/tesla/UI/bin/QtCarServer
rm -f /tmp/QtCarServer.patched
echo 1 > /sys/kernel/security/xpin/enforce
sv restart qtcar-carserver
sdv FEATURE_CamViewerServiceEnabled false
sdv GUI_CamViewerServiceEnabled false
```

---

## 免责声明

- 本项目提供的信息仅供**个人名下车辆**的技术研究与学习，不构成任何形式的官方支持或担保。
- 修改车机软件可能：影响车辆质保、违反特斯拉服务条款、带来行车安全隐患。请自行评估并承担全部风险。
- 作者不对因使用本项目造成的任何直接或间接损失负责。
- 本项目不含任何特斯拉的专有源码/固件，仅描述修改方法与偏移，以及通用分析工具。
