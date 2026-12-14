#!/bin/bash
# XAGA-PORT: scp-cm4-6.12 -- SCP CM4: 固定 cm4 头文件、MT6358 寄存器与 6.12 emimpu/module init 约束。
# 幂等：文件已含标记则直接退出。
set -euo pipefail
WS=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
cd "$WS"
MARKER='XAGA-PORT: scp-cm4-6.12'
if grep -q "$MARKER" "kernel/kernel_device_modules-6.12/drivers/misc/mediatek/scp/cm4/scp_feature_define.h"; then
	echo "已打过补丁: scp-cm4-6.12"
	exit 0
fi
patch -p1 --forward --batch <<'PATCH'
diff --git a/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/scp/cm4/scp_dvfs.c b/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/scp/cm4/scp_dvfs.c
index ebc42102a..a9d08ab55 100644
--- a/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/scp/cm4/scp_dvfs.c
+++ b/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/scp/cm4/scp_dvfs.c
@@ -46,7 +46,7 @@
 #if IS_ENABLED(CONFIG_MTK_SPM_V0) || IS_ENABLED(CONFIG_MTK_SPM)
 #include "mtk_spm_resource_req.h"
 #endif
-#include "registers.h"
+#include <linux/mfd/mt6358/registers.h>
 
 //#include <mt-plat/mtk_secure_api.h>
 #if !IS_ENABLED(CONFIG_FPGA_EARLY_PORTING)
diff --git a/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/scp/cm4/scp_feature_define.h b/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/scp/cm4/scp_feature_define.h
index ea99bc941..1831c3124 100644
--- a/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/scp/cm4/scp_feature_define.h
+++ b/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/scp/cm4/scp_feature_define.h
@@ -1,4 +1,5 @@
 /* SPDX-License-Identifier: GPL-2.0 */
+/* XAGA-PORT: scp-cm4-6.12 -- pin cm4 headers/API for standalone module build. */
 /*
  * Copyright (c) 2019 MediaTek Inc.
  */
@@ -6,7 +7,7 @@
 #ifndef __SCP_FEATURE_DEFINE_H__
 #define __SCP_FEATURE_DEFINE_H__
 
-#include "scp.h"
+#include "scp_cm4.h"
 
 /* scp platform configs*/
 #define SCP_BOOT_TIME_OUT_MONITOR	(1)
diff --git a/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/scp/cm4/scp_ipi.h b/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/scp/cm4/scp_ipi.h
index 67f7d8770..c4829f598 100644
--- a/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/scp/cm4/scp_ipi.h
+++ b/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/scp/cm4/scp_ipi.h
@@ -7,7 +7,7 @@
 #define __SCP_IPI_H
 
 #include "scp_reg.h"
-#include "scp.h"
+#include "scp_cm4.h"
 
 #define SHARE_BUF_SIZE 288
 /* scp awake timeout count definition*/
diff --git a/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/scp/cm4/v01/scp_excep.c b/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/scp/cm4/v01/scp_excep.c
index 204d01fb8..64edbcd74 100644
--- a/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/scp/cm4/v01/scp_excep.c
+++ b/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/scp/cm4/v01/scp_excep.c
@@ -15,11 +15,11 @@
 #include <linux/sched_clock.h>
 #include <linux/ratelimit.h>
 #include <linux/delay.h>
-#include "scp_ipi.h"
-#include "scp_helper.h"
-#include "scp_excep.h"
-#include "scp_feature_define.h"
-#include "scp_l1c.h"
+#include "../scp_ipi.h"
+#include "../scp_helper.h"
+#include "../scp_excep.h"
+#include "../scp_feature_define.h"
+#include "../scp_l1c.h"
 
 struct scp_aed_cfg {
 	int *log;
diff --git a/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/scp/cm4/v01/scp_helper.c b/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/scp/cm4/v01/scp_helper.c
index f8b953810..2f443356a 100644
--- a/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/scp/cm4/v01/scp_helper.c
+++ b/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/scp/cm4/v01/scp_helper.c
@@ -28,18 +28,18 @@
 #include <linux/uaccess.h>      /* needed by copy_to_user */
 #include <linux/vmalloc.h>      /* needed by vmalloc */
 #include <mt-plat/aee.h>
-#include "scp_dvfs.h"
+#include "../scp_dvfs.h"
 #include "scp_err_info.h"
-#include "scp_ipi.h"
-#include "scp_helper.h"
-#include "scp_excep.h"
-#include "scp_feature_define.h"
-#include "scp_scpctl.h"
+#include "../scp_ipi.h"
+#include "../scp_helper.h"
+#include "../scp_excep.h"
+#include "../scp_feature_define.h"
+#include "../scp_scpctl.h"
 #include "mtk_spm_resource_req.h"
 
 #if IS_ENABLED(CONFIG_OF_RESERVED_MEM)
 #include <linux/of_reserved_mem.h>
-#include "scp_reservedmem_define.h"
+#include "../scp_reservedmem_define.h"
 #endif
 
 #if ENABLE_SCP_EMI_PROTECTION
@@ -1188,7 +1188,7 @@ static int scp_reserve_memory_ioremap(struct platform_device *pdev)
 }
 #endif
 
-#if ENABLE_SCP_EMI_PROTECTION
+#if ENABLE_SCP_EMI_PROTECTION && IS_ENABLED(CONFIG_MTK_EMI_LEGACY)
 void set_scp_mpu(void)
 {
 	struct emimpu_region_t md_region = {};
@@ -2067,24 +2067,8 @@ static void __exit scp_exit(void)
 	}
 }
 
-#if ENABLE_SCP_EMI_PROTECTION
-#if !IS_ENABLED(CONFIG_MTK_EMI_LEGACY)
-static int __init scp_late_init(void)
-{
-	pr_notice("[SCP] %s\n", __func__);
-	set_scp_mpu();
-	return 0;
-}
-#endif
-#endif
-
 device_initcall_sync(scp_init);
 module_exit(scp_exit);
-#if ENABLE_SCP_EMI_PROTECTION
-#if !IS_ENABLED(CONFIG_MTK_EMI_LEGACY)
-late_initcall(scp_late_init);
-#endif
-#endif
 
 MODULE_DESCRIPTION("MEDIATEK Module SCP driver");
 MODULE_AUTHOR("McInnis Yu<mcinnis.yu@mediatek.com>");
diff --git a/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/scp/cm4/v01/scp_ipi.c b/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/scp/cm4/v01/scp_ipi.c
index 7ac2f346c..1cd358637 100644
--- a/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/scp/cm4/v01/scp_ipi.c
+++ b/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/scp/cm4/v01/scp_ipi.c
@@ -5,9 +5,9 @@
 
 #include <linux/mutex.h>
 #include <linux/io.h>
-#include "scp_ipi.h"
-#include "scp_helper.h"
-#include "scp_excep.h"
+#include "../scp_ipi.h"
+#include "../scp_helper.h"
+#include "../scp_excep.h"
 
 #define PRINT_THRESHOLD 10000
 enum ipi_id scp_ipi_id_record;
diff --git a/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/scp/cm4/v01/scp_irq.c b/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/scp/cm4/v01/scp_irq.c
index fb0eb5f7c..5b60707d4 100644
--- a/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/scp/cm4/v01/scp_irq.c
+++ b/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/scp/cm4/v01/scp_irq.c
@@ -8,11 +8,11 @@
 #include <linux/io.h>
 #include <linux/slab.h>
 #include <linux/spinlock.h>
-#include "scp_ipi.h"
-#include "scp_helper.h"
-#include "scp_excep.h"
-#include "scp_dvfs.h"
-#include "scp_feature_define.h"
+#include "../scp_ipi.h"
+#include "../scp_helper.h"
+#include "../scp_excep.h"
+#include "../scp_dvfs.h"
+#include "../scp_feature_define.h"
 #if IS_ENABLED(CONFIG_MTK_AEE_FEATURE)
 #include <mt-plat/aee.h>
 #endif
diff --git a/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/scp/cm4/v01/scp_l1c.c b/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/scp/cm4/v01/scp_l1c.c
index 6b0b6c295..83397f643 100644
--- a/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/scp/cm4/v01/scp_l1c.c
+++ b/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/scp/cm4/v01/scp_l1c.c
@@ -11,11 +11,11 @@
 #include <linux/sysfs.h>
 #include <linux/vmalloc.h>		 /* needed by vmalloc */
 #include <linux/workqueue.h>
-#include "scp_ipi.h"
-#include "scp_helper.h"
-#include "scp_excep.h"
-#include "scp_feature_define.h"
-#include "scp_l1c.h"
+#include "../scp_ipi.h"
+#include "../scp_helper.h"
+#include "../scp_excep.h"
+#include "../scp_feature_define.h"
+#include "../scp_l1c.h"
 #if IS_ENABLED(CONFIG_MTK_AEE_FEATURE)
 #include <mt-plat/aee.h>
 #endif
diff --git a/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/scp/cm4/v01/scp_logger.c b/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/scp/cm4/v01/scp_logger.c
index 850a07ee8..879d7d9c1 100644
--- a/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/scp/cm4/v01/scp_logger.c
+++ b/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/scp/cm4/v01/scp_logger.c
@@ -16,8 +16,8 @@
 #include <linux/delay.h>
 #include <linux/io.h>
 
-#include "scp_ipi.h"
-#include "scp_helper.h"
+#include "../scp_ipi.h"
+#include "../scp_helper.h"
 
 #define DRAM_BUF_LEN				(1 * 1024 * 1024)
 #define SCP_TIMER_TIMEOUT	        (1 * HZ) /* 1 seconds*/
diff --git a/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/scp/cm4/v01/scp_scpctl.c b/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/scp/cm4/v01/scp_scpctl.c
index c9f90b9d2..5471f8c18 100644
--- a/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/scp/cm4/v01/scp_scpctl.c
+++ b/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/scp/cm4/v01/scp_scpctl.c
@@ -4,8 +4,8 @@
  */
 
 #include <linux/device.h>       /* needed by device_* */
-#include "scp_ipi.h"
-#include "scp_scpctl.h"
+#include "../scp_ipi.h"
+#include "../scp_scpctl.h"
 
 /*
  * A device node to send commands to scp wit unified interface
PATCH
echo "已应用补丁: scp-cm4-6.12"
