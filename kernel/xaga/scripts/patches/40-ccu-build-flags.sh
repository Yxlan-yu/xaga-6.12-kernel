#!/bin/bash
# XAGA-PORT: ccu-build-flags -- CCU isp4/isp6s: 直接 M= 构建时补回父目录 src/Makefile 的 MTK_VPU_KERNEL/CCU_AF_ENABLE 定义。
# 幂等：文件已含标记则直接退出。
set -euo pipefail
WS=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
cd "$WS"
MARKER='XAGA-PORT: ccu-local-defines'
if grep -q "$MARKER" "kernel/kernel_device_modules-6.12/drivers/misc/mediatek/ccu/src/isp4/Makefile"; then
	echo "已打过补丁: ccu-build-flags"
	exit 0
fi
patch -p1 --forward --batch <<'PATCH'
diff --git a/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/ccu/src/isp4/Makefile b/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/ccu/src/isp4/Makefile
index b013d8430..11b46dda2 100644
--- a/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/ccu/src/isp4/Makefile
+++ b/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/ccu/src/isp4/Makefile
@@ -1,4 +1,6 @@
 # SPDX-License-Identifier: GPL-2.0
+# XAGA-PORT: ccu-local-defines -- keep parent src/Makefile flags when built standalone
+ccflags-y += -DMTK_VPU_KERNEL -DCCU_AF_ENABLE
 #
 # Copyright (c) 2016 MediaTek Inc.
 #
diff --git a/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/ccu/src/isp6s/Makefile b/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/ccu/src/isp6s/Makefile
index 999f8c3b6..89aaa091c 100644
--- a/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/ccu/src/isp6s/Makefile
+++ b/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/ccu/src/isp6s/Makefile
@@ -1,4 +1,6 @@
 # SPDX-License-Identifier: GPL-2.0
+# XAGA-PORT: ccu-local-defines -- keep parent src/Makefile flags when built standalone
+ccflags-y += -DMTK_VPU_KERNEL -DCCU_AF_ENABLE
 #
 # Copyright (c) 2016 MediaTek Inc.
 #
PATCH
echo "已应用补丁: ccu-build-flags"
