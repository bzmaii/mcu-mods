#!/bin/sh
# 远程哨兵录像回放 —— 车机端启用脚本（Model Y / 2026.26.200.11）
#
# 借鉴 allplay-tesla 休眠保活机制：
#   1. 全部改动留在 tmpfs + bind-mount（休眠唤醒不失效，长按双滚轮重启自动恢复原厂）
#   2. XPin 优先注册单文件例外（仅在 verity 覆盖仍被拒时回退 enforce=0）
#   3. 对 /tmp/dashcam/remote_dashcam_enabled 做单文件 bind-mount 锁死，
#      防止下车锁车/唤醒时被未 patch 的 QtCar（libQtCarGUI.so DashCamManager::remoteFeaturesChanged）删掉
#
# 用法：
#   sh enable-remote-dashcam.sh          # 启用（幂等，可重复执行）
#   sh enable-remote-dashcam.sh status   # 检查挂载、进程、标志文件与日志状态
#   sh enable-remote-dashcam.sh revert   # 回滚临时改动（不改 sdv 持久化开关）

set -eu
PATH=/usr/local/bin:/sbin:/usr/sbin:/bin:/usr/bin${PATH:+:$PATH}
export PATH

BIN_TARGET=/usr/tesla/UI/bin/QtCarServer
BIN_PATCHED=/tmp/QtCarServer.patched
FLAG_DIR=/tmp/dashcam
FLAG_TARGET=/tmp/dashcam/remote_dashcam_enabled
FLAG_BACKING=/tmp/.remote_dashcam_enabled.keep
XPIN_ENFORCE=/sys/kernel/security/xpin/enforce
XPIN_CONTROL=/sys/kernel/security/xpin/control

# 2026.26.200.11 QtCarServer 文件偏移
OFF_HAS_CN=$((0xc183f7))      # hasMobileDashcamViewer CN 判断：75 -> eb
OFF_EN_CN=$((0xc1852c))       # mobileDashcamViewerEnabled CN 判断：75 -> eb
OFF_EN_ENTRY=$((0xc184f0))    # mobileDashcamViewerEnabled 入口：5553488d35c7 -> b801000000c3

is_mounted() {
    awk -v t="$1" '$2 == t { found=1 } END { exit !found }' /proc/mounts
}

read_hex() {
    dd if="$1" bs=1 skip="$2" count="$3" 2>/dev/null | od -An -tx1 | tr -d ' \n'
}

carserver_pid() {
    pgrep -x QtCarServer 2>/dev/null | head -n 1 || true
}

wait_carserver_stable() {
    i=0
    pid=""
    while [ "$i" -lt 6 ]; do
        pid=$(carserver_pid)
        [ -n "$pid" ] && break
        sleep 1
        i=$((i + 1))
    done
    [ -n "$pid" ] || return 1
    sleep 3
    pid2=$(carserver_pid)
    [ -n "$pid2" ] && [ "$pid" = "$pid2" ]
}

is_patched_file() {
    [ -f "$1" ] &&
        [ "$(read_hex "$1" "$OFF_HAS_CN" 1)" = "eb" ] &&
        [ "$(read_hex "$1" "$OFF_EN_CN" 1)" = "eb" ] &&
        [ "$(read_hex "$1" "$OFF_EN_ENTRY" 6)" = "b801000000c3" ]
}

is_orig_file() {
    [ -f "$1" ] &&
        [ "$(read_hex "$1" "$OFF_HAS_CN" 1)" = "75" ] &&
        [ "$(read_hex "$1" "$OFF_EN_CN" 1)" = "75" ] &&
        [ "$(read_hex "$1" "$OFF_EN_ENTRY" 6)" = "5553488d35c7" ]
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
    echo "=== QtCarServer bind-mount ==="
    awk -v t="$BIN_TARGET" '$2 == t' /proc/mounts || true
    echo "=== qtcar-carserver 服务 ==="
    sv status qtcar-carserver 2>&1 || true
    echo "QtCarServer PID: $(carserver_pid)"
    echo "=== remote_dashcam_enabled 防删挂载 ==="
    ls -la "$FLAG_TARGET" 2>&1 || true
    awk -v t="$FLAG_TARGET" '$2 == t' /proc/mounts || true
    echo "=== XPin 状态 ==="
    if [ -r "$XPIN_ENFORCE" ]; then
        printf 'enforce=%s\n' "$(cat "$XPIN_ENFORCE")"
    else
        echo "无 XPin enforce 节点"
    fi
    if [ -r /sys/kernel/security/xpin/exceptions ]; then
        grep -F "QtCarServer.patched" /sys/kernel/security/xpin/exceptions 2>/dev/null || echo "(无 QtCarServer.patched 例外记录)"
    fi
    if command -v lv >/dev/null 2>&1; then
        echo "=== 持久化开关 ==="
        printf 'FEATURE_CamViewerServiceEnabled=%s\n' "$(lv FEATURE_CamViewerServiceEnabled 2>/dev/null || echo '?')"
        printf 'GUI_CamViewerServiceEnabled=%s\n' "$(lv GUI_CamViewerServiceEnabled 2>/dev/null || echo '?')"
    fi
    if [ -r /var/log/dashcam-server/current ]; then
        echo "=== dashcam-server 最近日志 ==="
        tail -n 10 /var/log/dashcam-server/current
    fi
}

do_revert() {
    [ "$(id -u)" = 0 ] || { echo "请以 root 运行" >&2; exit 1; }

    echo "[1/4] 卸载 remote_dashcam_enabled 防删挂载"
    if is_mounted "$FLAG_TARGET"; then
        umount "$FLAG_TARGET" || umount -l "$FLAG_TARGET"
    fi
    rm -f "$FLAG_TARGET" "$FLAG_BACKING"

    echo "[2/4] 停止 qtcar-carserver 并还原原版 QtCarServer"
    sv stop qtcar-carserver || true
    if is_mounted "$BIN_TARGET"; then
        umount "$BIN_TARGET" || umount -l "$BIN_TARGET"
    fi
    rm -f "$BIN_PATCHED"

    echo "[3/4] 恢复 xpin/enforce=1"
    if [ -w "$XPIN_ENFORCE" ]; then
        echo 1 > "$XPIN_ENFORCE"
    fi

    echo "[4/4] 用原版重启 qtcar-carserver"
    sv start qtcar-carserver || sv restart qtcar-carserver || true
    echo "已回滚临时改动。如需同时还原持久化开关，请另行执行："
    echo "  sdv FEATURE_CamViewerServiceEnabled false && sdv GUI_CamViewerServiceEnabled false"
}

do_apply() {
    [ "$(id -u)" = 0 ] || { echo "请以 root 运行" >&2; exit 1; }

    # 如有 lv/sdv，顺手确认持久化开关已打开（幂等）
    if command -v lv >/dev/null 2>&1 && command -v sdv >/dev/null 2>&1; then
        for key in FEATURE_CamViewerServiceEnabled GUI_CamViewerServiceEnabled; do
            case "$(lv "$key" 2>/dev/null || true)" in
                *true*) ;;
                *false*)
                    echo "[前置] 持久化开关 $key 当前为 false，自动设为 true"
                    sdv "$key" true
                    ;;
            esac
        done
    fi

    need_restart=0
    echo "[1/5] 准备并 patch QtCarServer"
    if is_mounted "$BIN_TARGET" && is_patched_file "$BIN_PATCHED"; then
        echo "      已挂载补丁版 $BIN_PATCHED，跳过重复复制与 patch"
    else
        sv stop qtcar-carserver || true
        if is_mounted "$BIN_TARGET"; then
            umount "$BIN_TARGET"
        fi
        if ! is_orig_file "$BIN_TARGET"; then
            echo "错误：$BIN_TARGET 原版字节与 2026.26.200.11 不匹配，已中止以免写坏二进制。" >&2
            sv start qtcar-carserver || true
            exit 1
        fi
        cp "$BIN_TARGET" "$BIN_PATCHED"
        chmod 755 "$BIN_PATCHED"
        # ① hasMobileDashcamViewer 的 CN 判断：jne(0x75) -> jmp(0xeb)（0xc183f7）
        printf '\353' | dd of="$BIN_PATCHED" bs=1 seek="$OFF_HAS_CN" conv=notrunc 2>/dev/null
        # ② mobileDashcamViewerEnabled 的 CN 判断：jne(0x75) -> jmp(0xeb)（0xc1852c）
        printf '\353' | dd of="$BIN_PATCHED" bs=1 seek="$OFF_EN_CN" conv=notrunc 2>/dev/null
        # ③ mobileDashcamViewerEnabled 入口：mov eax,1; ret（0xc184f0，直接返回 true）
        printf '\270\001\000\000\000\303' | dd of="$BIN_PATCHED" bs=1 seek="$OFF_EN_ENTRY" conv=notrunc 2>/dev/null
        if ! is_patched_file "$BIN_PATCHED"; then
            echo "错误：patch 校验失败" >&2
            sv start qtcar-carserver || true
            exit 1
        fi
        need_restart=1
    fi

    echo "[2/5] 为补丁文件注册 XPin 例外"
    if [ -x /usr/bin/xpin ] && [ -e "$XPIN_CONTROL" ]; then
        /usr/bin/xpin exceptions add -i "$BIN_PATCHED" || true
    fi

    echo "[3/5] bind-mount 覆盖原二进制"
    if ! is_mounted "$BIN_TARGET"; then
        mount --bind "$BIN_PATCHED" "$BIN_TARGET"
        need_restart=1
    fi

    echo "[4/5] 启动并校验 qtcar-carserver（若 XPin 仍拦截 verity 覆盖则自动回退 enforce=0）"
    if [ "$need_restart" = 1 ] || [ -z "$(carserver_pid)" ]; then
        sv start qtcar-carserver || sv restart qtcar-carserver || true
    fi
    if ! wait_carserver_stable; then
        if [ -r "$XPIN_ENFORCE" ] && [ "$(cat "$XPIN_ENFORCE")" != "0" ]; then
            echo "      XPin 仍拒绝执行 verity 覆盖二进制，回退为关闭 xpin/enforce"
            echo 0 > "$XPIN_ENFORCE"
            sv restart qtcar-carserver || sv start qtcar-carserver || true
            if ! wait_carserver_stable; then
                echo "错误：qtcar-carserver 启动失败，请检查 sv status qtcar-carserver 与 dmesg" >&2
                exit 1
            fi
        else
            echo "错误：qtcar-carserver 启动失败，请检查 sv status qtcar-carserver 与 dmesg" >&2
            exit 1
        fi
    fi
    sleep 5

    echo "[5/5] 单文件 bind-mount 锁死远程录像标志文件（防止下车唤醒被 QtCar 删除）"
    ensure_flag_pinned

    echo "完成（QtCarServer PID=$(carserver_pid)）。"
    echo "请在 App 里退出重开，进「安全」页 → 行车记录仪查看器。"
    echo "提示：下车休眠再上车后挂点仍保留；长按双滚轮重启车机自动恢复原厂。"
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
