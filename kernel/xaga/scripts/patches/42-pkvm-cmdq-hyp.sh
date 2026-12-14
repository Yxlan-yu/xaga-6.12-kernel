#!/bin/bash
# XAGA-PORT: pkvm-cmdq-hyp -- pKVM CMDQ: 外部模块化 hyp 构建（module.lds.S 路径、平台 6881 对象、secio API、版本化头文件）。
# 幂等：文件已含标记则直接退出。
set -euo pipefail
WS=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
cd "$WS"
MARKER='XAGA-PORT: pkvm-cmdq-hyp'
if grep -q "$MARKER" "kernel/kernel_device_modules-6.12/drivers/misc/mediatek/pkvm_cmdq/hyp/Makefile"; then
	echo "已打过补丁: pkvm-cmdq-hyp"
	exit 0
fi
patch -p1 --forward --batch <<'PATCH'
diff --git a/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/pkvm_cmdq/hyp/6881/mtk-larb-port.h b/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/pkvm_cmdq/hyp/6881/mtk-larb-port.h
index bcbf3f6e4..1c640a61b 100644
--- a/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/pkvm_cmdq/hyp/6881/mtk-larb-port.h
+++ b/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/pkvm_cmdq/hyp/6881/mtk-larb-port.h
@@ -6,7 +6,7 @@
 #ifndef __MTK_LARB_PORT_H__
 #define __MTK_LARB_PORT_H__
 
-#include <mtk-memory-port.h>
+#include "../mtk-memory-port.h"
 
 /*
  * 1. define your larb base addr in order
diff --git a/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/pkvm_cmdq/hyp/Makefile b/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/pkvm_cmdq/hyp/Makefile
index 726920ecd..b86d26e3d 100644
--- a/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/pkvm_cmdq/hyp/Makefile
+++ b/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/pkvm_cmdq/hyp/Makefile
@@ -3,10 +3,32 @@
 # Copyright (c) 2024 MediaTek Inc.
 #
 
+# MT6895 has no separate directory in this drop; 6881 is the matching
+# GCE (0x1e980000/0x1e990000) and LARB layout.
+PLATFORM := 6881
+# XAGA-PORT: pkvm-cmdq-hyp -- self-contained external-module hyp build (platform 6881).
+
 subdir-ccflags-y += -I$(DEVICE_MODULES_PATH)/drivers/misc/mediatek/include
+subdir-ccflags-y += -I$(src)
+subdir-ccflags-y += -I$(src)/$(PLATFORM)
+subdir-ccflags-y += -I$(DEVICE_MODULES_PATH)/drivers/misc/mediatek/pkvm_mgmt/hyp/include
+subdir-ccflags-y += -I$(DEVICE_MODULES_PATH)/drivers/misc/mediatek/pkvm_mgmt/hyp
+subdir-ccflags-y += -I$(DEVICE_MODULES_PATH)/drivers/misc/mediatek/pkvm_mgmt
 
 subdir-ccflags-y += -DCMDQ_DEBUG
 subdir-ccflags-y += -DCMDQ_IOVA
 
-hyp-obj-y := pkvm_cmdq_hyp.o pkvm_cmdq_platform.o secio_api.o isp_sec_platform.o
-include $(srctree)/arch/arm64/kvm/hyp/nvhe/Makefile.module
+hyp-obj-y := pkvm_cmdq_hyp.o $(PLATFORM)/pkvm_cmdq_platform.o \
+	$(PLATFORM)/isp_sec_platform.o $(PLATFORM)/fd_sec_platform.o \
+	$(PLATFORM)/mdp_sec_platform.o secio_api.o
+
+$(obj)/secio_api.nvhe.o: $(DEVICE_MODULES_PATH)/drivers/misc/mediatek/pkvm_mgmt/hyp/secio_api.c FORCE
+	$(call if_changed_rule,cc_o_c)
+
+# The in-tree Makefile.module expects module.lds.S relative to $(objtree),
+# which does not exist for an external module build.
+$(obj)/hyp.lds: $(srctree)/arch/arm64/kvm/hyp/nvhe/module.lds.S FORCE
+	$(call if_changed_dep,cpp_lds_S)
+include $(srctree)/arch/arm64/kvm/hyp/nvhe/Makefile.nvhe
+ccflags-y += -I$(srctree)/arch/arm64/kvm/hyp/include/module
+ccflags-y += -DMODULE
diff --git a/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/pkvm_cmdq/hyp/haM4uApi.h b/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/pkvm_cmdq/hyp/haM4uApi.h
index 0de1a4913..8cc1b4ee1 100644
--- a/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/pkvm_cmdq/hyp/haM4uApi.h
+++ b/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/pkvm_cmdq/hyp/haM4uApi.h
@@ -5,7 +5,7 @@
 #ifndef __HA_M4U_API_H__
 #define __HA_M4U_API_H__
 
-#include <mtk-larb-port.h>
+#include "6881/mtk-larb-port.h"
 
 #define M4U_SEC_CONFIG(port, reg, mask, value) \
 	do { \
diff --git a/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/pkvm_cmdq/hyp/pkvm_cmdq_hyp.c b/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/pkvm_cmdq/hyp/pkvm_cmdq_hyp.c
index 5abc82418..83cd1b55a 100644
--- a/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/pkvm_cmdq/hyp/pkvm_cmdq_hyp.c
+++ b/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/pkvm_cmdq/hyp/pkvm_cmdq_hyp.c
@@ -9,12 +9,12 @@
 
 #include "cmdq_errno.h"
 #include "pkvm_cmdq_hyp.h"
-#include "pkvm_cmdq_platform.h"
+#include "6881/pkvm_cmdq_platform.h"
 #include "pkvm_trustzone.h"
 #include "haM4uApi.h"
-#include "mdp_sec_platform.h"
-#include "cmdq_sec_iwc_common.h"
-#include "isp_sec_public.h"
+#include "6881/mdp_sec_platform.h"
+#include "6881/cmdq_sec_iwc_common.h"
+#include "6881/isp_sec_public.h"
 #include <pkvm_sys.h>
 
 #ifdef memset
diff --git a/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/pkvm_cmdq/hyp/pkvm_cmdq_hyp.h b/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/pkvm_cmdq/hyp/pkvm_cmdq_hyp.h
index 1bbdb556b..0f7f0f5a8 100644
--- a/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/pkvm_cmdq/hyp/pkvm_cmdq_hyp.h
+++ b/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/pkvm_cmdq/hyp/pkvm_cmdq_hyp.h
@@ -6,7 +6,7 @@
 #define __PKVM_CMDQ_HYP_H__
 #include <linux/soc/mediatek/mtk-cmdq-ext.h>
 #include <asm/kvm_pkvm_module.h>
-#include "isp_sec_public.h"
+#include "6881/isp_sec_public.h"
 #include <pkvm_trustzone.h>
 #define PFX_CMDQ_MSG "[cmdq] "
 #define PFX_CMDQ_ERR "[cmdq][err] "
PATCH
echo "已应用补丁: pkvm-cmdq-hyp"
