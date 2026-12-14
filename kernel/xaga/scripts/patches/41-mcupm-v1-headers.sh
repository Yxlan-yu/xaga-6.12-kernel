#!/bin/bash
# XAGA-PORT: mcupm-v1-headers -- MCUPM v1: 固定 include 到 include/v1 版本，避免 out/vendor-inc 扁平化命中新版头文件。
# 幂等：文件已含标记则直接退出。
set -euo pipefail
WS=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
cd "$WS"
MARKER='XAGA-PORT: mcupm-v1-headers'
if grep -q "$MARKER" "kernel/kernel_device_modules-6.12/drivers/misc/mediatek/mcupm/v1/mcupm_driver.c"; then
	echo "已打过补丁: mcupm-v1-headers"
	exit 0
fi
patch -p1 --forward --batch <<'PATCH'
diff --git a/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/mcupm/v1/mcupm_driver.c b/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/mcupm/v1/mcupm_driver.c
index efe34778d..a0b9e060d 100644
--- a/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/mcupm/v1/mcupm_driver.c
+++ b/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/mcupm/v1/mcupm_driver.c
@@ -15,9 +15,11 @@
 #include <linux/miscdevice.h>   /* needed by miscdevice* */
 #include <linux/delay.h>
 #include <linux/kthread.h>
-#include "mcupm_ipi_id.h"
-#include "mcupm_ipi_table.h"
-#include "mcupm_driver.h"
+/* XAGA-PORT: mcupm-v1-headers -- out/vendor-inc flattens same-named headers and
+ * would resolve these to the newer include/ copies; pin the v1 ABI explicitly. */
+#include "../../include/v1/mcupm_ipi_id.h"
+#include "../../include/v1/mcupm_ipi_table.h"
+#include "../../include/v1/mcupm_driver.h"
 #if IS_ENABLED(CONFIG_OF_RESERVED_MEM)
 #include <linux/of_reserved_mem.h>
 #define MCUPM_MEM_RESERVED_KEY "mediatek,reserve-memory-mcupm_share"
PATCH
echo "已应用补丁: mcupm-v1-headers"
