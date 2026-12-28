#!/bin/sh
# 远程哨兵录像回放 + 实时摄像头（Live Camera）车机端一体脚本
# 适用固件：Model Y CN 2026.26.200.11（MCU3 / Ryzen / HW4）
#
# 做了什么：
#   1. patch QtCarServer（4 处：hasMobileDashcamViewer / mobileDashcamViewerEnabled / hasWebcamLocale）
#   2. patch libQtCarGUI.so.1.0.0（3 处：hasMobileDashcamViewer / mobileDashcamViewerEnabled / hasWebcamLocale）
#      -> 车机屏幕「控制 → 安全」出现「通过手机应用程序查看摄像头」，且不再主动删远程标志文件
#   3. XPin 优先注册单文件例外，仅在 verity 覆盖仍被拒时自动回退 enforce=0
#   4. 单文件 bind-mount 锁死 /tmp/dashcam/remote_dashcam_enabled（下车休眠不失效，长按双滚轮重启自动恢复原厂）
#   5. 持久化开启 FEATURE_CamViewerServiceEnabled / GUI_CamViewerServiceEnabled / GUI_mobileCameraAccessEnabled，
#      并确认 hermes-livestream 正在运行
#
# 用法：
#   sh enable-live-camera.sh          # 一键启用（幂等，可重复执行）
#   sh enable-live-camera.sh status   # 检查所有挂载、进程、开关与日志
#   sh enable-live-camera.sh revert   # 回滚全部临时挂载（不改持久化 sdv 开关）

set -eu
PATH=/usr/local/bin:/sbin:/usr/sbin:/bin:/usr/bin${PATH:+:$PATH}
export PATH

CS_TARGET=/usr/tesla/UI/bin/QtCarServer
CS_PATCHED=/tmp/QtCarServer.patched
GUI_TARGET=/usr/tesla/UI/lib/libQtCarGUI.so.1.0.0
GUI_PATCHED=/tmp/libQtCarGUI.so.patched
FLAG_DIR=/tmp/dashcam
FLAG_TARGET=/tmp/dashcam/remote_dashcam_enabled
FLAG_BACKING=/tmp/.remote_dashcam_enabled.keep
XPIN_ENFORCE=/sys/kernel/security/xpin/enforce
XPIN_CONTROL=/sys/kernel/security/xpin/control

# 2026.26.200.11 QtCarServer 文件偏移（MD5: a9f5580d85fa427c6074128dc7219079）
OFF_CS_HAS_CN=$((0xc183f7))        # 75 -> eb
OFF_CS_EN_CN=$((0xc1852c))         # 75 -> eb
OFF_CS_EN_ENTRY=$((0xc184f0))      # 5553488d35c7 -> b801000000c3
OFF_CS_WEBCAM_LOCALE=$((0xc24630)) # 55534883ec28 -> b801000000c3

# 2026.26.200.11 libQtCarGUI.so.1.0.0 文件偏移（MD5: 987e27283d433572231e6212768b82eb）
OFF_GUI_HAS_CN=$((0x3ce8f97))        # 75 -> eb
OFF_GUI_EN_ENTRY=$((0x3ce8fe0))      # 55534883ec38 -> b801000000c3
OFF_GUI_WEBCAM_LOCALE=$((0x3cf3c20)) # 55534883ec28 -> b801000000c3

is_mounted() {
    awk -v t="$1" '$2 == t { found=1 } END { exit !found }' /proc/mounts
}

read_hex() {
    dd if="$1" bs=1 skip="$2" count="$3" 2>/dev/null | od -An -tx1 | tr -d ' \n'
}

proc_pid() {
    pgrep -x "$1" 2>/dev/null | head -n 1 || true
}

wait_proc_stable() {
    name="$1"
    i=0
    pid=""
    while [ "$i" -lt 8 ]; do
        pid=$(proc_pid "$name")
        [ -n "$pid" ] && break
        sleep 1
        i=$((i + 1))
    done
    [ -n "$pid" ] || return 1
    sleep 3
    pid2=$(proc_pid "$name")
    [ -n "$pid2" ] && [ "$pid" = "$pid2" ]
}

cs_is_patched() {
    [ -f "$1" ] &&
        [ "$(read_hex "$1" "$OFF_CS_HAS_CN" 1)" = "eb" ] &&
        [ "$(read_hex "$1" "$OFF_CS_EN_CN" 1)" = "eb" ] &&
        [ "$(read_hex "$1" "$OFF_CS_EN_ENTRY" 6)" = "b801000000c3" ] &&
        [ "$(read_hex "$1" "$OFF_CS_WEBCAM_LOCALE" 6)" = "b801000000c3" ]
}

cs_is_orig() {
    [ -f "$1" ] &&
        [ "$(read_hex "$1" "$OFF_CS_HAS_CN" 1)" = "75" ] &&
        [ "$(read_hex "$1" "$OFF_CS_EN_CN" 1)" = "75" ] &&
        [ "$(read_hex "$1" "$OFF_CS_EN_ENTRY" 6)" = "5553488d35c7" ] &&
        [ "$(read_hex "$1" "$OFF_CS_WEBCAM_LOCALE" 6)" = "55534883ec28" ]
}

gui_is_patched() {
    [ -f "$1" ] &&
        [ "$(read_hex "$1" "$OFF_GUI_HAS_CN" 1)" = "eb" ] &&
        [ "$(read_hex "$1" "$OFF_GUI_EN_ENTRY" 6)" = "b801000000c3" ] &&
        [ "$(read_hex "$1" "$OFF_GUI_WEBCAM_LOCALE" 6)" = "b801000000c3" ]
}

gui_is_orig() {
    [ -f "$1" ] &&
        [ "$(read_hex "$1" "$OFF_GUI_HAS_CN" 1)" = "75" ] &&
        [ "$(read_hex "$1" "$OFF_GUI_EN_ENTRY" 6)" = "55534883ec38" ] &&
        [ "$(read_hex "$1" "$OFF_GUI_WEBCAM_LOCALE" 6)" = "55534883ec28" ]
}

xpin_allow() {
    if [ -x /usr/bin/xpin ] && [ -e "$XPIN_CONTROL" ]; then
        /usr/bin/xpin exceptions add -i "$1" || true
    fi
}

ensure_flag_pinned() {
    if [ ! -d "$FLAG_DIR" ]; then
        mkdir -p "$FLAG_DIR"
        chown tesla:tesla "$FLAG_DIR"
        chmod 770 "$FLAG_DIR"
    fi
    printf '\n' > "$FLAG_BACKING"
    chown tesla:tesla "$FLAG_BACKING"
    chmod 770 "$FLAG_BACKING"
    if ! is_mounted "$FLAG_TARGET"; then
        touch "$FLAG_TARGET"
        chown tesla:tesla "$FLAG_TARGET"
        chmod 770 "$FLAG_TARGET"
        mount --bind "$FLAG_BACKING" "$FLAG_TARGET"
    fi
}

do_status() {
    echo "=== 挂载状态 ==="
    grep -E "QtCarServer|libQtCarGUI|remote_dashcam" /proc/mounts || echo "(无相关 bind-mount)"
    echo "=== 关键服务 ==="
    sv status qtcar-carserver qtcar dashcam-server webrtc-comms hermes-livestream 2>&1 || true
    echo "=== 补丁字节校验 ==="
    printf 'QtCarServer:  hasCN=%s enEntry=%s webcamLoc=%s\n' \
        "$(read_hex "$CS_TARGET" "$OFF_CS_HAS_CN" 1)" \
        "$(read_hex "$CS_TARGET" "$OFF_CS_EN_ENTRY" 6)" \
        "$(read_hex "$CS_TARGET" "$OFF_CS_WEBCAM_LOCALE" 6)"
    printf 'libQtCarGUI:  hasCN=%s enEntry=%s webcamLoc=%s\n' \
        "$(read_hex "$GUI_TARGET" "$OFF_GUI_HAS_CN" 1)" \
        "$(read_hex "$GUI_TARGET" "$OFF_GUI_EN_ENTRY" 6)" \
        "$(read_hex "$GUI_TARGET" "$OFF_GUI_WEBCAM_LOCALE" 6)"
    echo "=== 远程标志文件 ==="
    ls -la "$FLAG_TARGET" 2>&1 || true
    echo "=== XPin 状态 ==="
    [ -r "$XPIN_ENFORCE" ] && printf 'enforce=%s\n' "$(cat "$XPIN_ENFORCE")" || echo "(无 enforce 节点)"
    if command -v lv >/dev/null 2>&1; then
        echo "=== 车机开关（lv） ==="
        for k in FEATURE_CamViewerServiceEnabled GUI_CamViewerServiceEnabled GUI_mobileCameraAccessEnabled GUI_mobileAccessEnabled GUI_sentryModeState VAPI_connectivityPackage VAPI_countryCode; do
            printf '%s=%s\n' "$k" "$(lv "$k" 2>/dev/null || echo '?')"
        done
    fi
    if [ -r /var/log/dashcam-server/current ]; then
        echo "=== dashcam-server 最近日志 ==="
        tail -n 10 /var/log/dashcam-server/current
    fi
}

do_revert() {
    [ "$(id -u)" = 0 ] || { echo "请以 root 运行" >&2; exit 1; }

    echo "[1/5] 卸载 remote_dashcam_enabled 防删挂载"
    if is_mounted "$FLAG_TARGET"; then
        umount "$FLAG_TARGET" || umount -l "$FLAG_TARGET"
    fi
    rm -f "$FLAG_TARGET" "$FLAG_BACKING"

    echo "[2/5] 还原 QtCarServer"
    sv stop qtcar-carserver || true
    if is_mounted "$CS_TARGET"; then
        umount "$CS_TARGET" || umount -l "$CS_TARGET"
    fi
    rm -f "$CS_PATCHED"

    echo "[3/5] 还原 libQtCarGUI.so.1.0.0"
    sv stop qtcar || true
    if is_mounted "$GUI_TARGET"; then
        umount "$GUI_TARGET" || umount -l "$GUI_TARGET"
    fi
    rm -f "$GUI_PATCHED"

    echo "[4/5] 恢复 xpin/enforce=1"
    [ -w "$XPIN_ENFORCE" ] && echo 1 > "$XPIN_ENFORCE"

    echo "[5/5] 重启 qtcar-carserver 与 qtcar"
    sv start qtcar-carserver || sv restart qtcar-carserver || true
    sv start qtcar || sv restart qtcar || true
    echo "已回滚临时改动（或直接长按双滚轮重启车机）。"
}

do_apply() {
    [ "$(id -u)" = 0 ] || { echo "请以 root 运行" >&2; exit 1; }

    # 检查 /tmp 剩余空间（libQtCarGUI ~84MB + QtCarServer ~21MB）
    free_mb=$(df -Pm /tmp | awk 'NR==2 {print $4}')
    if [ -n "$free_mb" ] && [ "$free_mb" -lt 130 ] && ! (cs_is_patched "$CS_PATCHED" && gui_is_patched "$GUI_PATCHED"); then
        echo "错误：/tmp 可用空间不足（仅剩 ${free_mb}MB，至少需 130MB）" >&2
        exit 1
    fi

    echo "[1/6] 准备并 patch QtCarServer（含回放 + 实时摄像头地区白名单）"
    cs_restart=0
    if is_mounted "$CS_TARGET" && cs_is_patched "$CS_TARGET"; then
        echo "      QtCarServer 已是完整补丁版，跳过"
    else
        sv stop qtcar-carserver || true
        if is_mounted "$CS_TARGET"; then
            umount "$CS_TARGET"
        fi
        if ! cs_is_orig "$CS_TARGET"; then
            echo "错误：$CS_TARGET 原版字节与 2026.26.200.11 不匹配，已中止。" >&2
            sv start qtcar-carserver || true
            exit 1
        fi
        cp "$CS_TARGET" "$CS_PATCHED"
        chmod 755 "$CS_PATCHED"
        printf '\353' | dd of="$CS_PATCHED" bs=1 seek="$OFF_CS_HAS_CN" conv=notrunc 2>/dev/null
        printf '\353' | dd of="$CS_PATCHED" bs=1 seek="$OFF_CS_EN_CN" conv=notrunc 2>/dev/null
        printf '\270\001\000\000\000\303' | dd of="$CS_PATCHED" bs=1 seek="$OFF_CS_EN_ENTRY" conv=notrunc 2>/dev/null
        printf '\270\001\000\000\000\303' | dd of="$CS_PATCHED" bs=1 seek="$OFF_CS_WEBCAM_LOCALE" conv=notrunc 2>/dev/null
        if ! cs_is_patched "$CS_PATCHED"; then
            echo "错误：QtCarServer patch 校验失败" >&2
            sv start qtcar-carserver || true
            exit 1
        fi
        xpin_allow "$CS_PATCHED"
        mount --bind "$CS_PATCHED" "$CS_TARGET"
        cs_restart=1
    fi

    echo "[2/6] 准备并 patch libQtCarGUI.so.1.0.0（含车机端授权菜单 + 实时摄像头地区白名单）"
    gui_restart=0
    if is_mounted "$GUI_TARGET" && gui_is_patched "$GUI_TARGET"; then
        echo "      libQtCarGUI.so.1.0.0 已是完整补丁版，跳过"
    else
        if is_mounted "$GUI_TARGET" && ! gui_is_orig "$GUI_TARGET"; then
            echo "错误：检测到 $GUI_TARGET 已被其它修改占用且目标字节不匹配，已中止。" >&2
            exit 1
        fi
        if ! gui_is_orig "$GUI_TARGET"; then
            echo "错误：$GUI_TARGET 原版字节与 2026.26.200.11 不匹配，已中止。" >&2
            exit 1
        fi
        if is_mounted "$GUI_TARGET"; then
            echo "      提示：检测到 $GUI_TARGET 已有其它 bind-mount，将在其基础上叠加这 3 处 patch"
        fi
        sv stop qtcar || true
        cp "$GUI_TARGET" "$GUI_PATCHED"
        chmod 755 "$GUI_PATCHED"
        printf '\353' | dd of="$GUI_PATCHED" bs=1 seek="$OFF_GUI_HAS_CN" conv=notrunc 2>/dev/null
        printf '\270\001\000\000\000\303' | dd of="$GUI_PATCHED" bs=1 seek="$OFF_GUI_EN_ENTRY" conv=notrunc 2>/dev/null
        printf '\270\001\000\000\000\303' | dd of="$GUI_PATCHED" bs=1 seek="$OFF_GUI_WEBCAM_LOCALE" conv=notrunc 2>/dev/null
        if ! gui_is_patched "$GUI_PATCHED"; then
            echo "错误：libQtCarGUI patch 校验失败" >&2
            sv start qtcar || true
            exit 1
        fi
        xpin_allow "$GUI_PATCHED"
        if is_mounted "$GUI_TARGET"; then
            umount "$GUI_TARGET" || true
        fi
        mount --bind "$GUI_PATCHED" "$GUI_TARGET"
        gui_restart=1
    fi

    echo "[3/6] 启动并校验 qtcar-carserver 与 qtcar（XPin 若拦截 verity 覆盖则自动回退 enforce=0）"
    [ "$cs_restart" = 1 ] || [ -z "$(proc_pid QtCarServer)" ] && { sv start qtcar-carserver || sv restart qtcar-carserver || true; }
    [ "$gui_restart" = 1 ] || [ -z "$(proc_pid QtCar)" ] && { sv start qtcar || sv restart qtcar || true; }

    if ! wait_proc_stable QtCarServer || ! wait_proc_stable QtCar; then
        if [ -r "$XPIN_ENFORCE" ] && [ "$(cat "$XPIN_ENFORCE")" != "0" ]; then
            echo "      XPin 拒绝执行 verity 覆盖文件，回退关闭 xpin/enforce"
            echo 0 > "$XPIN_ENFORCE"
            sv restart qtcar-carserver || sv start qtcar-carserver || true
            sv restart qtcar || sv start qtcar || true
            wait_proc_stable QtCarServer || { echo "错误：QtCarServer 启动失败" >&2; exit 1; }
            wait_proc_stable QtCar || { echo "错误：QtCar 启动失败" >&2; exit 1; }
        else
            echo "错误：QtCarServer 或 QtCar 启动不稳定，请查 sv status 与 dmesg" >&2
            exit 1
        fi
    fi

    echo "[4/6] 开启持久化数据值开关"
    if command -v sdv >/dev/null 2>&1; then
        sdv FEATURE_CamViewerServiceEnabled true
        sdv GUI_CamViewerServiceEnabled true
        sdv GUI_mobileCameraAccessEnabled true
    else
        echo "      警告：未找到 sdv，请手动设 FEATURE_CamViewerServiceEnabled / GUI_CamViewerServiceEnabled / GUI_mobileCameraAccessEnabled 为 true" >&2
    fi

    echo "[5/6] 确认 hermes-livestream 服务运行"
    if [ -d /etc/sv/hermes-livestream ]; then
        sv start hermes-livestream || true
        sv status hermes-livestream || true
    fi

    echo "[6/6] 单文件 bind-mount 锁死 /tmp/dashcam/remote_dashcam_enabled"
    sleep 3
    ensure_flag_pinned

    echo "完成！车机端「远程哨兵录像回放 + 实时摄像头」已就绪。"
    echo "下一步："
    echo "  1. 车机中控屏：控制 → 安全 → 开启「哨兵模式」和「通过手机应用程序查看摄像头」"
    echo "  2. 远程回放：官方 Tesla App 即可使用；实时摄像头：需安装打过补丁的手机端 App（见 android/README.md）"
}

case "${1:-apply}" in
    apply)  do_apply ;;
    status) do_status ;;
    revert) do_revert ;;
    *)
        echo "用法: $0 [apply|status|revert]" >&2
        exit 2
        ;;
esac
