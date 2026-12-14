#
# Makefile for the Novatek NT36672E (NT36xxx host download) SPI touchscreen driver.
#
# This driver is pulled in by the touchscreen/Makefile TOUCH_LISTS mechanism
# (CONFIG_TOUCHSCREEN_MTK_TOUCH="... NT36672C"), so the module itself is always
# built as a .ko, like the other touch IC drivers in this directory.
#

ccflags-$(CONFIG_DRM_MEDIATEK_V2) += -I$(DEVICE_MODULES_PATH)/drivers/gpu/drm/mediatek/mediatek_v2/
ccflags-y += -I$(src)

obj-m += nt36672c.o
nt36672c-y += nt36xxx.o
nt36672c-y += nt36xxx_fw_update.o
nt36672c-y += nt36xxx_ext_proc.o
nt36672c-y += nt36xxx_mp_ctrlram.o
nt36672c-y += double_click.o
