#!/bin/bash
# XAGA-PORT: tlc-tui-510 -- TlcTui 510: 使用本版本 inc/ 头文件，恢复 trustedui 声明和 DCI ABI。
# 幂等：文件已含标记则直接退出。
set -euo pipefail
WS=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
cd "$WS"
MARKER='XAGA-PORT: tlc-tui-510'
if grep -q "$MARKER" "kernel/kernel_device_modules-6.12/drivers/tee/gud/510/TlcTui/tui-hal_mt.c"; then
	echo "已打过补丁: tlc-tui-510"
	exit 0
fi
patch -p1 --forward --batch <<'PATCH'
diff --git a/kernel/kernel_device_modules-6.12/drivers/tee/gud/510/TlcTui/tlcTui.c b/kernel/kernel_device_modules-6.12/drivers/tee/gud/510/TlcTui/tlcTui.c
index 42127d94c..dcb8f753e 100644
--- a/kernel/kernel_device_modules-6.12/drivers/tee/gud/510/TlcTui/tlcTui.c
+++ b/kernel/kernel_device_modules-6.12/drivers/tee/gud/510/TlcTui/tlcTui.c
@@ -22,7 +22,7 @@
 #include "mobicore_driver_api.h"
 #include "tui_ioctl.h"
 #include "tlcTui.h"
-#include "dciTui.h"
+#include "inc/dciTui.h"
 #include "tui-hal.h"
 
 /* ------------------------------------------------------------- */
diff --git a/kernel/kernel_device_modules-6.12/drivers/tee/gud/510/TlcTui/tlcTui.h b/kernel/kernel_device_modules-6.12/drivers/tee/gud/510/TlcTui/tlcTui.h
index c01b097c7..56587c858 100644
--- a/kernel/kernel_device_modules-6.12/drivers/tee/gud/510/TlcTui/tlcTui.h
+++ b/kernel/kernel_device_modules-6.12/drivers/tee/gud/510/TlcTui/tlcTui.h
@@ -17,7 +17,7 @@
 #define TLCTUI_H
 
 #include "tui_ioctl.h"
-#include "dciTui.h"
+#include "inc/dciTui.h"
 #define TUI_MOD_TAG "t-base-tui "
 
 #define ION_PHYS_WORKING_BUFFER_IDX (0)
diff --git a/kernel/kernel_device_modules-6.12/drivers/tee/gud/510/TlcTui/tui-hal.c b/kernel/kernel_device_modules-6.12/drivers/tee/gud/510/TlcTui/tui-hal.c
index 502cb4d24..69bba77bf 100644
--- a/kernel/kernel_device_modules-6.12/drivers/tee/gud/510/TlcTui/tui-hal.c
+++ b/kernel/kernel_device_modules-6.12/drivers/tee/gud/510/TlcTui/tui-hal.c
@@ -22,7 +22,7 @@
 #include <t-base-tui.h>
 
 #include "tui_ioctl.h"
-#include "dciTui.h"
+#include "inc/dciTui.h"
 #include "tlcTui.h"
 #include "tui-hal.h"
 
diff --git a/kernel/kernel_device_modules-6.12/drivers/tee/gud/510/TlcTui/tui-hal_mt.c b/kernel/kernel_device_modules-6.12/drivers/tee/gud/510/TlcTui/tui-hal_mt.c
index 38ce7ce59..0f57a5e71 100644
--- a/kernel/kernel_device_modules-6.12/drivers/tee/gud/510/TlcTui/tui-hal_mt.c
+++ b/kernel/kernel_device_modules-6.12/drivers/tee/gud/510/TlcTui/tui-hal_mt.c
@@ -2,6 +2,7 @@
 /*
  * Copyright (c) 2019 MediaTek Inc.
  */
+/* XAGA-PORT: tlc-tui-510 -- local versioned TUI headers for standalone build. */
 
 #include <linux/types.h>
 #include <linux/device.h>
@@ -9,10 +10,10 @@
 #include <linux/delay.h>
 #include <linux/clk.h>
 
-#include "t-base-tui.h"
+#include "inc/t-base-tui.h"
 
 #include "tui_ioctl.h"
-#include "dciTui.h"
+#include "inc/dciTui.h"
 #include "tlcTui.h"
 #include "tui-hal.h"
 #include "tui-hal_mt.h"
PATCH
echo "已应用补丁: tlc-tui-510"
