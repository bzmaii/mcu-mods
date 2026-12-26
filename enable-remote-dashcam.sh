#!/bin/sh
# 远程哨兵录像回放 —— 持久化脚本
# 车机重启后以 root 运行一次即可。
# 用法：ssh root@车机 'sh /home/tesla/enable-remote-dashcam.sh'
# 说明：配置开关(FEATURE/GUI_CamViewerServiceEnabled=true)已通过 sdv 持久化，无需重复写。

set -e

echo "[1/5] 关闭 xpin（允许 bind-mount 覆盖可执行文件）"
echo 0 > /sys/kernel/security/xpin/enforce

echo "[2/5] 复制并 patch QtCarServer"
cp /usr/tesla/UI/bin/QtCarServer /tmp/QtCarServer.patched
chmod 755 /tmp/QtCarServer.patched
# ① hasMobileDashcamViewer 的 CN 判断：jne -> jmp（0xc183f7）
printf '\xeb' | dd of=/tmp/QtCarServer.patched bs=1 seek=$((0xc183f7)) conv=notrunc 2>/dev/null
# ② mobileDashcamViewerEnabled 的 CN 判断：jne -> jmp（0xc1852c）
printf '\xeb' | dd of=/tmp/QtCarServer.patched bs=1 seek=$((0xc1852c)) conv=notrunc 2>/dev/null
# ③ mobileDashcamViewerEnabled 入口：mov eax,1; ret（0xc184f0，直接返回 true）
printf '\xb8\x01\x00\x00\x00\xc3' | dd of=/tmp/QtCarServer.patched bs=1 seek=$((0xc184f0)) conv=notrunc 2>/dev/null

echo "[3/5] bind-mount 覆盖原二进制"
mount --bind /tmp/QtCarServer.patched /usr/tesla/UI/bin/QtCarServer

echo "[4/5] 重启 QtCarServer"
sv restart qtcar-carserver || sv start qtcar-carserver
sleep 10

echo "[5/5] 创建远程录像标志文件"
mkdir -p /tmp/dashcam
printf '\n' > /tmp/dashcam/remote_dashcam_enabled
chown tesla:tesla /tmp/dashcam/remote_dashcam_enabled
chmod 770 /tmp/dashcam/remote_dashcam_enabled

echo "完成。请在 App 里退出重开，进「安全」页 → 行车记录仪查看器。"
