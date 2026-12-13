# SPDX-License-Identifier: GPL-2.0
#
# Makefile for regulator drivers.
ccflags-y += -I$(srctree)/drivers/regulator
CFLAGS_mtk-vmm-isp71-regulator.o := -I$(DEVICE_MODULES_PATH)/drivers/regulator
CFLAGS_mtk-dvfsrc-regulator.o := -I$(DEVICE_MODULES_PATH)/drivers/regulator

obj-$(CONFIG_DEVICE_MODULES_REGULATOR_MT6357) += mt6357-regulator.o
#obj-$(CONFIG_DEVICE_MODULES_REGULATOR_MT6358) += mt6358-regulator.o
obj-$(CONFIG_REGULATOR_MT6362) += mt6362-regulator.o
obj-$(CONFIG_REGULATOR_FAN53870) += fan53870.o
obj-$(CONFIG_REGULATOR_WL2868C) += wl2868c.o
#obj-$(CONFIG_REGULATOR_MTK_VMM_ISP71) += mtk-vmm-isp71-regulator.o
obj-m += wl28681c.o
obj-m += wl28681c2.o
obj-$(CONFIG_REGULATOR_WARHOL_WL2868C) += warhol_wl2868c.o
obj-$(CONFIG_REGULATOR_WARHOL_WL2868C2) += warhol_wl2868c2.o
obj-$(CONFIG_REGULATOR_SGM38121) += sgm38121.o

# XAGA-PORT: xaga 的 PMIC 配套 regulator 在 OSS Makefile 里整段缺失（BUILD.bazel 有
# 对应 define_mgk_ddk_ko）。缺 mt6363/mt6368 时 UFS 的 vcc/vccq2 无 supplier →
# ufshci 永远 deferred probe → 没有 /dev/block → recovery 报 by-name/misc 不存在。
obj-$(CONFIG_DEVICE_MODULES_REGULATOR_MT6315) += mt6315-regulator-vendor.o
mt6315-regulator-vendor-y := mt6315-regulator.o
obj-$(CONFIG_REGULATOR_MT6363) += mt6363-regulator.o
obj-$(CONFIG_REGULATOR_MT6368) += mt6368-regulator.o
obj-$(CONFIG_REGULATOR_RT5133) += rt5133-regulator.o
# Vendor DVFSRC regulator supplies the display MMCLK voltage requests.
obj-$(CONFIG_DEVICE_MODULES_REGULATOR_MTK_DVFSRC) += mtk-dvfsrc-regulator.o

ccflags-$(CONFIG_REGULATOR_DEBUG) += -DDEBUG
