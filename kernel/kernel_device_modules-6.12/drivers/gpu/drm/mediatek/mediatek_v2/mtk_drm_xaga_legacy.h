/* SPDX-License-Identifier: GPL-2.0 WITH Linux-syscall-note */
/* Copyright (c) 2019 MediaTek Inc.
 * xaga vendor wire layouts from XagaForge/android_kernel_xiaomi_mt6895 (5.10):
 * include/uapi/drm/mediatek_drm.h and drivers/gpu/drm/mediatek/mml/mtk-mml.h.
 * These layouts describe the 64-bit vendor ABI, independently of the kernel ABI.
 */
#ifndef MTK_DRM_XAGA_LEGACY_H
#define MTK_DRM_XAGA_LEGACY_H
#include <linux/types.h>

struct xaga_mml_pq_config {
	bool en:1;
	bool en_sharp:1;
	bool en_ur:1;
	bool en_dc:1;
	bool en_color:1;
	bool en_hdr:1;
	bool en_ccorr:1;
	bool en_dre:1;
	bool hfg_en:1;
};

struct xaga_mml_frame_data {
	__u32 width;
	__u32 height;
	__u32 y_stride;
	__u32 uv_stride;
	__u32 vert_stride;
	__u32 format;
	__u64 modifier;
	__u16 profile;
	__u32 plane_offset[3];
	__u8 plane_cnt;
	bool secure;
};

struct xaga_mml_rect {
	__u32 left;
	__u32 top;
	__u32 width;
	__u32 height;
};

struct xaga_mml_crop {
	struct xaga_mml_rect r;
	__u32 x_sub_px;
	__u32 y_sub_px;
	__u32 w_sub_px;
	__u32 h_sub_px;
};

struct xaga_mml_frame_dest {
	struct xaga_mml_frame_data data;
	struct xaga_mml_crop crop;
	struct xaga_mml_rect compose;
	__u16 rotate;
	bool flip:1;
	struct xaga_mml_pq_config pq_config;
};

struct xaga_mml_frame_info {
	struct xaga_mml_frame_data src;
	struct xaga_mml_frame_dest dest[2];
	__u32 act_time;	/* ns time for mml frame */
	__u8 dest_cnt;	/* should be < 2 */
	__s8 mode;	/* one of mml_mode */
	__u8 layer_id;
	bool alpha;	/* alpha channel preserve */
};

struct xaga_layer_config {
	__u32 ovl_id;
	__u32 src_fmt;
	int dataspace;
	__u32 dst_offset_x, dst_offset_y;
	__u32 dst_width, dst_height;
	int ext_sel_layer;
	__u32 src_offset_x, src_offset_y;
	__u32 src_width, src_height;
	__u32 layer_caps;
	__u32 clip; /* drv internal use */
	__u8 compress;
	__u8 secure;
};

struct xaga_layering_info {
	__u64 input_config[3];
	int disp_mode[3];
	/* index of crtc display mode including resolution, fps... */
	int disp_mode_idx[3];
	int layer_num[3];
	int gles_head[3];
	int gles_tail[3];
	int hrt_num;
	/* res_idx: SF/HWC selects which resolution to use */
	int res_idx;
	__u32 hrt_weight;
	__u32 hrt_idx;
	__u64 mml_cfg[3];
};

struct file;
long mtk_xaga_layering_ioctl(struct file *file, unsigned long arg);
#endif
