# SPDX-License-Identifier: GPL-2.0-only
ccflags-y += -I$(DEVICE_MODULES_PATH)/drivers/misc/mediatek/include
ccflags-y += -I$(DEVICE_MODULES_PATH)/drivers/clk/mediatek/
ccflags-y += -I$(DEVICE_MODULES_PATH)/drivers/misc/mediatek/cmdq/mailbox
ccflags-y += -I$(DEVICE_MODULES_PATH)/drivers/misc/mediatek/vcp/include/
ccflags-y += -I$(DEVICE_MODULES_PATH)/drivers/misc/mediatek/vcp/rv/
ccflags-y += -I$(DEVICE_MODULES_PATH)/drivers/misc/mediatek/mmdvfs/
ccflags-y += -I$(DEVICE_MODULES_PATH)/drivers/misc/mediatek/mmdebug/
ccflags-y += -I$(DEVICE_MODULES_PATH)/drivers/misc/mediatek/mmp/
ccflags-y += -I$(DEVICE_MODULES_PATH)/drivers/misc/mediatek/smi/
ccflags-y += -I$(DEVICE_MODULES_PATH)/drivers/iommu/arm/arm-smmu-v3/
# XAGA-PORT: 原来是 -I$(srctree)/drivers/soc/mediatek/ —— 主树没有该目录，
# 头（scpsys.h / mtk-scpsys.h）需要从 dm 树取。
ccflags-y += -I$(DEVICE_MODULES_PATH)/drivers/soc/mediatek/
obj-$(CONFIG_MTK_CMDQ) += mtk-cmdq-helper.o
# XAGA-PORT: pmic-wrap 规则被 OSS 注释。mtk-pmic-wrap.ko 是所有 PMIC
# （MT6363/MT6368）寄存器访问的通道，regulator/rtc/adc/charger 全依赖。
obj-$(CONFIG_DEVICE_MODULES_MTK_PMIC_WRAP) += mtk-pmic-wrap.o
ifneq ($(wildcard $(src)/mtk-scpsys-mt6991-ivi.c),)
obj-$(CONFIG_DEVICE_MODULES_MTK_SCPSYS_IVI) += mtk-scpsys-mt6991-ivi.o
endif
#ifneq ($(wildcard $(src)/mt8188-pm-domains.h),)
#obj-$(CONFIG_DEVICE_MODULES_MTK_SCPSYS_PM_DOMAINS) += mtk-pm-domains.o
#endif
obj-$(CONFIG_DEVICE_MODULES_MTK_MMSYS_MMSYS) += mtk-mmsys.o
obj-$(CONFIG_DEVICE_MODULES_MTK_DEVAPC) += devapc/
# obj-$(CONFIG_MTK_DEVMPU) += devmpu/
obj-$(CONFIG_MTK_MMDVFS) += mmdvfs/
obj-$(CONFIG_DEVICE_MODULES_MTK_MMSYS_MUTEX) += mtk-mutex.o

# XAGA-PORT: dvfsrc -- 提供 mtk_dvfsrc_send_request，OSS 删空规则
obj-$(CONFIG_MTK_DVFSRC)	+= mtk-dvfsrc.o

# XAGA-PORT: ipi/mmdvfs -- 规则缺失。mtk_tinysys_ipi.c 导出 mtk_ipi_* (SCP/VCP/SSPM 全栈依赖)，
# mtk-mmdvfs.c 导出 mmdvfs_* (显示/mmqos 依赖)。
obj-$(CONFIG_MTK_IPI)    += mtk_tinysys_ipi.o
obj-$(CONFIG_MTK_MMDVFS) += mtk-mmdvfs.o

# XAGA-PORT: mtk-mbox -- 规则缺失；mtk_tinysys_ipi 依赖 mtk_mbox_* 系列
obj-$(CONFIG_MTK_MBOX) += mtk-mbox.o

# XAGA-PORT: scpsys —— OSS 把整段规则删空，但 mt6895.dts 的 scpsys 节点
# compatible = "mediatek,mt6895-scpsys"，只有厂商这份驱动认（核内 mainline
# mtk-scpsys 没有 mt6895 条目）→ 缺它电源域全部拿不到，display/camera/audio 起不来。
# 依据 BUILD.bazel：mtk-scpsys（srcs mtk-scpsys.c，另有 mtk-scpsys-bringup.c /
# mtk-scpsys-dummy.c 二选一）+ scpsys_plat.bzl 生成的 mtk-scpsys-<platform>。
obj-$(CONFIG_DEVICE_MODULES_MTK_SCPSYS) += mtk-scpsys.o
obj-$(CONFIG_DEVICE_MODULES_MTK_SCPSYS) += mtk-scpsys-bringup.o
obj-$(CONFIG_DEVICE_MODULES_MTK_SCPSYS) += mtk-scpsys-mt6895.o

# XAGA-PORT: pm-domain-disable-unused —— OSS 删空；关闭 dts 里未使用的电源域，
# 避免 LK 已开、内核不管的域长期耗电/影响 suspend 判定。
obj-$(CONFIG_DEVICE_MODULES_MTK_SCPSYS_PM_DOMAINS) += mtk-pm-domain-disable-unused.o

# XAGA-PORT: socinfo —— OSS 删空；/proc/socinfo 与 soc_id，thermal/charger 侧会读。
obj-$(CONFIG_MTK_SOCINFO) += mtk-socinfo.o

# XAGA-PORT: mtk-mmdvfs-v3 —— mtk_mmdvfs_camera_notify / mtk_mmdvfs_genpd_notify
# 的提供者（mtk-vmm-notifier / 显示链路依赖）。BUILD.bazel 里是独立 ko 目标。
obj-$(CONFIG_MTK_MMDVFS_VCP) += mtk-mmdvfs-v3.o

# XAGA-PORT: mtk-dvfsrc-start —— OSS 删空；DVFSRC 的一次性初始化 ko
# （BUILD.bazel: name="mtk-dvfsrc-start", srcs=["mtk-dvfsrc-start.c"]，
#  ko_deps=[mtk-dvfsrc]）。原厂 vendor_dlkm 里有 mtk-dvfsrc-start.ko。
obj-$(CONFIG_MTK_DVFSRC_START) += mtk-dvfsrc-start.o
