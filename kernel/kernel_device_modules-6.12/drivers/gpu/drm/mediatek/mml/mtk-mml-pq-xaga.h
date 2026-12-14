/* SPDX-License-Identifier: GPL-2.0 */
/* 64-bit xaga 5.10 PQ wire ABI. Never copy a native job over an old job. */
#ifndef MTK_MML_PQ_XAGA_H
#define MTK_MML_PQ_XAGA_H
#include "mtk-mml-xaga-convert.h"

struct xaga_mml_pq_tile_init_result {
	u8 rsz_param_cnt;
	struct mml_pq_rsz_tile_init_param rsz_param[MML_MAX_OUTPUTS];
	uint32_t rsz_reg_cnt[MML_MAX_OUTPUTS];
	struct mml_pq_reg *rsz_regs[MML_MAX_OUTPUTS];
};

struct xaga_mml_pq_comp_config_result {
	u8 param_cnt;
	u32 hdr_reg_cnt;
	struct mml_pq_reg *hdr_regs;
	u32 *hdr_curve;
	bool is_hdr_need_readback;
	struct mml_pq_aal_config_param *aal_param;
	u32 aal_reg_cnt;
	struct mml_pq_reg *aal_regs;
	u32 *aal_curve;
	bool is_aal_need_readback;
	u32 ds_reg_cnt;
	struct mml_pq_reg *ds_regs;
	u32 color_reg_cnt;
	struct mml_pq_reg *color_regs;
};

struct xaga_mml_pq_video_param {
	uint32_t video_id;
	uint32_t  time_stamp;
	bool ishdr2sdr:1;
	uint32_t param_table;
	int32_t xml_mode_id;
	int32_t buffer_fd;
	int32_t qpsum;
};

struct xaga_mml_pq_param {
	uint32_t enable;
	uint32_t time_stamp;
	uint32_t scenario;
	uint32_t layer_id;
	uint32_t disp_id;
	uint32_t src_gamut;
	uint32_t dst_gamut;
	uint32_t src_hdr_video_mode;
	uint32_t metadata_mem_id;
	struct xaga_mml_pq_video_param video_param;
	uint32_t user_info;
};

struct xaga_pq_input {
	u32 result_job_id;
	void __user *result;
};
struct xaga_pq_tile_job {
	u32 result_job_id;
	void __user *result;
	u32 new_job_id;
	struct xaga_mml_frame_info info;
	struct mml_frame_size dst[MML_MAX_OUTPUTS];
	struct xaga_mml_pq_param param[MML_MAX_OUTPUTS];
};
struct xaga_pq_readback_job {
	u32 result_job_id;
	void __user *result;
	u32 new_job_id;
	struct xaga_mml_frame_info info;
	struct xaga_mml_pq_param param[MML_MAX_OUTPUTS];
};
#define XAGA_PQ_TILE_INIT _IOWR('W', 0, struct xaga_pq_tile_job)
#define XAGA_PQ_COMP_CONFIG _IOWR('W', 1, struct xaga_pq_tile_job)
#define XAGA_PQ_AAL_READBACK _IOWR('W', 2, struct xaga_pq_readback_job)
#define XAGA_PQ_HDR_READBACK _IOWR('W', 3, struct xaga_pq_readback_job)
static_assert(sizeof(struct xaga_pq_tile_job) == 464);
static_assert(sizeof(struct xaga_pq_readback_job) == 448);
static_assert(sizeof(struct xaga_pq_input) == 16);
static_assert(sizeof(struct xaga_mml_pq_param) == 68);
#define XAGA_PQ_PREFIX_ASSERT(type, field) \
	static_assert(offsetof(struct xaga_##type, field) == offsetof(struct type, field))
XAGA_PQ_PREFIX_ASSERT(mml_pq_tile_init_result, rsz_regs);
XAGA_PQ_PREFIX_ASSERT(mml_pq_comp_config_result, hdr_regs);
XAGA_PQ_PREFIX_ASSERT(mml_pq_comp_config_result, aal_param);
XAGA_PQ_PREFIX_ASSERT(mml_pq_comp_config_result, ds_reg_cnt);
XAGA_PQ_PREFIX_ASSERT(mml_pq_comp_config_result, color_regs);
#undef XAGA_PQ_PREFIX_ASSERT
#define XAGA_PQ_INPUT_ASSERT(type) \
	static_assert(offsetof(struct type, result) == 8)
XAGA_PQ_INPUT_ASSERT(mml_pq_tile_init_job);
XAGA_PQ_INPUT_ASSERT(mml_pq_comp_config_job);
XAGA_PQ_INPUT_ASSERT(mml_pq_aal_readback_job);
XAGA_PQ_INPUT_ASSERT(mml_pq_hdr_readback_job);
#undef XAGA_PQ_INPUT_ASSERT

static inline int xaga_pq_job_in(void *dst, size_t size,
	const void __user *user, bool legacy)
{
	/* Only these two fields are inputs in the old protocol. */
	memset(dst, 0, size);
	return copy_from_user(dst, user, legacy ? sizeof(struct xaga_pq_input) : size);
}

static inline void xaga_pq_param_out(struct xaga_mml_pq_param *dst,
	const struct mml_pq_param *src)
{
	/* Video metadata grew in the middle of the native param, before user_info. */
	memcpy(dst, src, offsetof(struct xaga_mml_pq_param, video_param));
	memcpy(&dst->video_param, &src->video_param, sizeof(dst->video_param));
	dst->user_info = src->user_info;
}

static inline int xaga_pq_job_out(void __user *user, bool tile, u32 id,
	const struct mml_frame_info *info, const struct mml_frame_size *frame_out,
	const struct mml_pq_param *param)
{
	union {
		struct xaga_pq_tile_job tile;
		struct xaga_pq_readback_job readback;
	} out = {0};
	struct xaga_mml_pq_param *dst;
	int i;

	/* Both jobs share the header through info. */
	out.tile.new_job_id = id;
	xaga_mml_from_native(&out.tile.info, info);
	out.tile.info.layer_id = param[0].layer_id;
	if (tile) {
		memcpy(out.tile.dst, frame_out, sizeof(out.tile.dst));
		dst = out.tile.param;
	} else {
		dst = out.readback.param;
	}
	for (i = 0; i < MML_MAX_OUTPUTS; i++)
		xaga_pq_param_out(&dst[i], &param[i]);
	/* Keep the caller's input result pointer and ID intact. */
	return copy_to_user((u8 __user *)user + sizeof(struct xaga_pq_input),
		(u8 *)&out + sizeof(struct xaga_pq_input),
		(tile ? sizeof(out.tile) : sizeof(out.readback)) - sizeof(struct xaga_pq_input));
}

static inline int xaga_pq_tile_result_in(struct mml_pq_tile_init_result *dst,
	const void __user *user, bool legacy)
{
	memset(dst, 0, sizeof(*dst));
	return copy_from_user(dst, user, legacy ?
		sizeof(struct xaga_mml_pq_tile_init_result) : sizeof(*dst));
}

static inline int xaga_pq_comp_result_in(struct mml_pq_comp_config_result *dst,
	const void __user *user, bool legacy)
{
	int ret;

	memset(dst, 0, sizeof(*dst));
	ret = copy_from_user(dst, user, legacy ?
		sizeof(struct xaga_mml_pq_comp_config_result) : sizeof(*dst));
	if (legacy) {
		/* These new flags occupy padding bytes in the old layout. */
		dst->is_clarity_need_readback = false;
		dst->is_dc_need_readback = false;
	}
	return ret;
}
#endif
