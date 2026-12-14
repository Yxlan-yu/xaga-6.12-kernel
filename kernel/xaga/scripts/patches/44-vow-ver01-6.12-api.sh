#!/bin/bash
# XAGA-PORT: vow-ver01-6.12-api -- VOW ver01: audio_ipi 新签名、timespec64、kernel_write、compat ioctl 去 compat_alloc_user_space。
# 幂等：文件已含标记则直接退出。
set -euo pipefail
WS=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
cd "$WS"
MARKER='XAGA-PORT: vow-ver01-6.12-api'
if grep -q "$MARKER" "kernel/kernel_device_modules-6.12/drivers/misc/mediatek/vow/ver01/vow.c"; then
	echo "已打过补丁: vow-ver01-6.12-api"
	exit 0
fi
patch -p1 --forward --batch <<'PATCH'
diff --git a/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/vow/ver01/vow.c b/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/vow/ver01/vow.c
index 418a6f8e0..c1055b837 100644
--- a/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/vow/ver01/vow.c
+++ b/kernel/kernel_device_modules-6.12/drivers/misc/mediatek/vow/ver01/vow.c
@@ -5,6 +5,7 @@
  *  Copyright (c) 2020 MediaTek Inc.
  *  Author: Michael HSiao <michael.hsiao@mediatek.com>
  */
+/* XAGA-PORT: vow-ver01-6.12-api -- 6.12 audio/freezer/uaccess APIs. */
 
 /*****************************************************************************
  * Header Files
@@ -114,7 +115,6 @@ static bool vow_IPICmd_Send(uint8_t data_type,
 			    char *payload);
 static void vow_IPICmd_Received(struct ipi_msg_t *ipi_msg);
 static bool vow_IPICmd_ReceiveAck(struct ipi_msg_t *ipi_msg);
-static void vow_Task_Unloaded_Handling(void);
 #endif  /* #if IS_ENABLED(CONFIG_MTK_TINYSYS_SCP_SUPPORT) */
 static bool VowDrv_SetFlag(int type, unsigned int set);
 static int VowDrv_GetHWStatus(void);
@@ -213,11 +213,6 @@ static struct
  * DSP IPI HANDELER
  *****************************************************************************/
 #if IS_ENABLED(CONFIG_MTK_TINYSYS_SCP_SUPPORT)
-static void vow_Task_Unloaded_Handling(void)
-{
-	VOWDRV_DEBUG("%s()\n", __func__);
-}
-
 static bool vow_IPICmd_ReceiveAck(struct ipi_msg_t *ipi_msg)
 {
 	bool result = false;
@@ -498,13 +493,14 @@ static void vow_service_Init(void)
 	unsigned int vow_ipi_buf[1];
 
 	VOWDRV_DEBUG("%s():%x\n", __func__, init_flag);
-	audio_load_task(TASK_SCENE_VOW);
+	/* 6.12 audio_ipi no longer exports audio_load_task(); the task is
+	 * instantiated by audio_task_register_callback() below.
+	 */
 	if (init_flag != 1) {
 
 		/*register IPI handler*/
 		audio_task_register_callback(TASK_SCENE_VOW,
-					     vow_IPICmd_Received,
-					     vow_Task_Unloaded_Handling);
+					     vow_IPICmd_Received);
 		/*Initialization*/
 		VowDrv_Wait_Queue_flag = 0;
 		VoiceData_Wait_Queue_flag = 0;
@@ -603,26 +599,31 @@ static void vow_service_Init(void)
 #endif  /* #if IS_ENABLED(CONFIG_MTK_TINYSYS_SCP_SUPPORT) */
 }
 
-int vow_service_GetParameter(unsigned long arg)
+static int vow_service_SetParameter(const unsigned long *info)
 {
-	if (copy_from_user((void *)(&vowserv.vow_info_apuser[0]),
-			   (const void __user *)(arg),
-			   sizeof(vowserv.vow_info_apuser))) {
-		VOWDRV_DEBUG("vow get parameter fail\n");
-		return -EFAULT;
-	}
-	VOWDRV_DEBUG("vow get parameter: %lu %lu %lu %lu %lu %lu %lu\n",
+	memcpy(vowserv.vow_info_apuser, info, sizeof(vowserv.vow_info_apuser));
+	VOWDRV_DEBUG("vow parameter: %lu %lu %lu %lu %lu %lu\n",
 		     vowserv.vow_info_apuser[0],
 		     vowserv.vow_info_apuser[1],
 		     vowserv.vow_info_apuser[2],
 		     vowserv.vow_info_apuser[3],
 		     vowserv.vow_info_apuser[4],
-		     vowserv.vow_info_apuser[5],
-		     vowserv.vow_info_apuser[6]);
+		     vowserv.vow_info_apuser[5]);
 
 	return 0;
 }
 
+int vow_service_GetParameter(unsigned long arg)
+{
+	unsigned long info[MAX_VOW_INFO_LEN];
+
+	if (copy_from_user(info, (const void __user *)arg, sizeof(info))) {
+		VOWDRV_DEBUG("vow get parameter fail\n");
+		return -EFAULT;
+	}
+	return vow_service_SetParameter(info);
+}
+
 #if IS_ENABLED(CONFIG_MTK_TINYSYS_SCP_SUPPORT)
 static int vow_service_CopyModel(int slot)
 {
@@ -794,7 +795,16 @@ static bool vow_service_ReleaseSpeakerModel(int id)
 	return ret;
 }
 
+static bool vow_service_SetSpeakerModelKernel(void);
+
 static bool vow_service_SetSpeakerModel(unsigned long arg)
+{
+	if (vow_service_GetParameter(arg))
+		return false;
+	return vow_service_SetSpeakerModelKernel();
+}
+
+static bool vow_service_SetSpeakerModelKernel(void)
 {
 	bool ret = false;
 	int I;
@@ -806,7 +816,6 @@ static bool vow_service_SetSpeakerModel(unsigned long arg)
 	if (I == -1)
 		return false;
 
-	vow_service_GetParameter(arg);
 #if IS_ENABLED(CONFIG_MTK_TINYSYS_SCP_SUPPORT)
 	vowserv.vow_speaker_model[I].model_ptr =
 	   (void *)(scp_get_reserve_mem_virt(VOW_MEM_ID))
@@ -917,18 +926,26 @@ static void vow_deregister_vendor_feature(int uuid)
 #endif
 }
 
+static bool vow_service_SetModelStatusKernel(bool enable,
+					     struct vow_model_start_t model_start);
+
 static bool vow_service_SetModelStatus(bool enable, unsigned long arg)
 {
-	bool ret = false;
-	int slot;
 	struct vow_model_start_t model_start;
 
-	if (copy_from_user((void *)&model_start,
-			   (const void __user *)(arg),
-			   sizeof(struct vow_model_start_t))) {
+	if (copy_from_user(&model_start, (const void __user *)arg,
+			   sizeof(model_start))) {
 		VOWDRV_DEBUG("vow get vow_model_start data fail\n");
 		return false;
 	}
+	return vow_service_SetModelStatusKernel(enable, model_start);
+}
+
+static bool vow_service_SetModelStatusKernel(bool enable,
+					     struct vow_model_start_t model_start)
+{
+	bool ret = false;
+	int slot;
 
 	slot = vow_service_SearchSpeakerModelWithId(model_start.handle);
 	if (slot < 0) {
@@ -971,36 +988,36 @@ static bool vow_service_SetModelStatus(bool enable, unsigned long arg)
 	return ret;
 }
 
-static bool vow_service_SetApAddr(unsigned long arg)
+static bool vow_service_SetApAddrKernel(void)
 {
-	unsigned long vow_info[MAX_VOW_INFO_LEN];
-
-	if (copy_from_user((void *)(&vow_info[0]), (const void __user *)(arg),
-			   sizeof(vowserv.vow_info_apuser))) {
-		VOWDRV_DEBUG("vow check parameter fail\n");
-		return false;
-	}
-
 	/* add return condition */
-	if ((vow_info[2] == 0) || (vow_info[3] != VOW_VBUF_LENGTH) ||
-	    (vow_info[4] == 0)) {
+	if ((vowserv.vow_info_apuser[2] == 0) ||
+	    (vowserv.vow_info_apuser[3] != VOW_VBUF_LENGTH) ||
+	    (vowserv.vow_info_apuser[4] == 0)) {
 		VOWDRV_DEBUG("vow SetVBufAddr:addr_%x, size_%x, addr_%x\n",
-		 (unsigned int)vow_info[2],
-		 (unsigned int)vow_info[3],
-		 (unsigned int)vow_info[4]);
+		 (unsigned int)vowserv.vow_info_apuser[2],
+		 (unsigned int)vowserv.vow_info_apuser[3],
+		 (unsigned int)vowserv.vow_info_apuser[4]);
 		return false;
 	}
 
-	vowserv.voicedata_user_addr = vow_info[2];
-	vowserv.voicedata_user_size = vow_info[3];
-	vowserv.voicedata_user_return_size_addr = vow_info[4];
+	vowserv.voicedata_user_addr = vowserv.vow_info_apuser[2];
+	vowserv.voicedata_user_size = vowserv.vow_info_apuser[3];
+	vowserv.voicedata_user_return_size_addr = vowserv.vow_info_apuser[4];
 
 	return true;
 }
 
-static bool vow_service_SetVBufAddr(unsigned long arg)
+static bool vow_service_SetApAddr(unsigned long arg)
 {
-	if (!(vow_service_SetApAddr(arg)))
+	if (vow_service_GetParameter(arg))
+		return false;
+	return vow_service_SetApAddrKernel();
+}
+
+static bool vow_service_SetVBufAddrKernel(void)
+{
+	if (!(vow_service_SetApAddrKernel()))
 		return false;
 
 	VOWDRV_DEBUG("vow SetVBufAddr:addr_%x, size_%x\n",
@@ -1031,6 +1048,13 @@ static bool vow_service_SetVBufAddr(unsigned long arg)
 	}
 }
 
+static bool vow_service_SetVBufAddr(unsigned long arg)
+{
+	if (vow_service_GetParameter(arg))
+		return false;
+	return vow_service_SetVBufAddrKernel();
+}
+
 static bool vow_service_Enable(void)
 {
 	bool ret = false;
@@ -1497,7 +1521,7 @@ static void vow_service_CloseDumpFile(void)
 
 static void vow_service_OpenDumpFile_internal(void)
 {
-	struct timespec curr_tm;
+	struct timespec64 curr_tm;
 	char string_time[16];
 #if IS_ENABLED(CONFIG_MTK_VOW_BARGE_IN_SUPPORT)
 	char string_input_pcm[16] = "input_pcm.pcm";
@@ -1511,15 +1535,15 @@ static void vow_service_OpenDumpFile_internal(void)
 	char path_recog[64];
 
 	VOWDRV_DEBUG("+%s()\n", __func__);
-	memset(&curr_tm, 0, sizeof(struct timespec));
-	getnstimeofday(&curr_tm);
+	memset(&curr_tm, 0, sizeof(struct timespec64));
+	ktime_get_real_ts64(&curr_tm);
 
 	memset(string_time, '\0', 16);
-	sprintf(string_time, "%.2lu_%.2lu_%.2lu_%.3lu",
-		(8 + (curr_tm.tv_sec / 3600)) % (24),
-		(curr_tm.tv_sec / 60) % (60),
-		(curr_tm.tv_sec % 60),
-		(curr_tm.tv_nsec % 1000));
+	sprintf(string_time, "%.2lld_%.2lld_%.2lld_%.3lld",
+		(long long)((8 + (curr_tm.tv_sec / 3600)) % (24)),
+		(long long)((curr_tm.tv_sec / 60) % (60)),
+		(long long)(curr_tm.tv_sec % 60),
+		(long long)(curr_tm.tv_nsec % 1000));
 #if IS_ENABLED(CONFIG_MTK_VOW_BARGE_IN_SUPPORT)
 	sprintf(path_input_pcm, "%s/%s_%s",
 		DUMP_PCM_DATA_PATH, string_time, string_input_pcm);
@@ -1640,7 +1664,6 @@ static int vow_pcm_dump_kthread(void *data)
 	uint8_t current_idx = 0;
 	struct pcm_dump_t *pcm_dump = NULL;
 	struct dump_package_t *dump_package = NULL;
-	mm_segment_t old_fs;
 
 	struct sched_param param = {.sched_priority = 85 };
 
@@ -1702,13 +1725,10 @@ static int vow_pcm_dump_kthread(void *data)
 			while (size > 0) {
 				if (file_bargein_pcm_input_open &&
 				    !IS_ERR(file_bargein_pcm_input)) {
-					old_fs = get_fs();
-					set_fs(KERNEL_DS);
-					ret = vfs_write(file_bargein_pcm_input,
-					    (char __user *)out_buf,
+					ret = kernel_write(file_bargein_pcm_input,
+					    out_buf,
 					    writedata,
 					    &file_bargein_pcm_input->f_pos);
-					set_fs(old_fs);
 					if (!ret) {
 						VOWDRV_DEBUG(
 						"[Bargein]vfs write failed\n");
@@ -1727,13 +1747,10 @@ static int vow_pcm_dump_kthread(void *data)
 			while (size > 0) {
 				if (file_bargein_pcm_input_open &&
 				    !IS_ERR(file_bargein_pcm_input)) {
-					old_fs = get_fs();
-					set_fs(KERNEL_DS);
-					ret = vfs_write(file_bargein_pcm_input,
-					    (char __user *)pcm_dump->decode_pcm,
+					ret = kernel_write(file_bargein_pcm_input,
+					    pcm_dump->decode_pcm,
 					    writedata,
 					    &file_bargein_pcm_input->f_pos);
-					set_fs(old_fs);
 					if (!ret) {
 						VOWDRV_DEBUG(
 						"[Bargein]vfs write failed\n");
@@ -1753,13 +1770,10 @@ static int vow_pcm_dump_kthread(void *data)
 			while (size > 0) {
 				if (file_bargein_echo_ref_open &&
 				    !IS_ERR(file_bargein_echo_ref)) {
-					old_fs = get_fs();
-					set_fs(KERNEL_DS);
-					ret = vfs_write(file_bargein_echo_ref,
-					    (char __user *)pcm_dump->decode_pcm,
+					ret = kernel_write(file_bargein_echo_ref,
+					    pcm_dump->decode_pcm,
 					    writedata,
 					    &file_bargein_echo_ref->f_pos);
-					set_fs(old_fs);
 					if (!ret) {
 						VOWDRV_DEBUG(
 						"[Bargein]vfs write failed\n");
@@ -1774,23 +1788,20 @@ static int vow_pcm_dump_kthread(void *data)
 			    !IS_ERR(file_bargein_delay_info)) {
 				uint32_t *ptr32;
 
-				old_fs = get_fs();
-				set_fs(KERNEL_DS);
 				ptr32 = &vowserv.dump_frm_cnt;
-				ret = vfs_write(file_bargein_delay_info,
-					    (char __user *)ptr32,
+				ret = kernel_write(file_bargein_delay_info,
+					    ptr32,
 					    sizeof(uint32_t),
 					    &file_bargein_delay_info->f_pos);
 				if (!ret)
 					VOWDRV_DEBUG("vfs write failed\n");
 				ptr32 = &vowserv.voice_sample_delay;
-				ret = vfs_write(file_bargein_delay_info,
-					    (char __user *)ptr32,
+				ret = kernel_write(file_bargein_delay_info,
+					    ptr32,
 					    sizeof(uint32_t),
 					    &file_bargein_delay_info->f_pos);
 				if (!ret)
 					VOWDRV_DEBUG("vfs write failed\n");
-				set_fs(old_fs);
 				bargein_dump_info_flag = false;
 			}
 		}
@@ -1815,13 +1826,10 @@ static int vow_pcm_dump_kthread(void *data)
 			while (size > 0) {
 				if (file_recog_data_open &&
 				    !IS_ERR(file_recog_data)) {
-					old_fs = get_fs();
-					set_fs(KERNEL_DS);
-					ret = vfs_write(file_recog_data,
-					    (char __user *)out_buf,
+					ret = kernel_write(file_recog_data,
+					    out_buf,
 					    writedata,
 					    &file_recog_data->f_pos);
-					set_fs(old_fs);
 					if (!ret) {
 						VOWDRV_DEBUG(
 						"[Recog]vfs write failed\n");
@@ -1840,13 +1848,10 @@ static int vow_pcm_dump_kthread(void *data)
 			while (size > 0) {
 				if (file_recog_data_open &&
 				    !IS_ERR(file_recog_data)) {
-					old_fs = get_fs();
-					set_fs(KERNEL_DS);
-					ret = vfs_write(file_recog_data,
-					    (char __user *)pcm_dump->decode_pcm,
+					ret = kernel_write(file_recog_data,
+					    pcm_dump->decode_pcm,
 					    writedata,
 					    &file_recog_data->f_pos);
-					set_fs(old_fs);
 					if (!ret) {
 						VOWDRV_DEBUG(
 						"[Recog]vfs write failed\n");
@@ -2554,6 +2559,28 @@ static int VowDrv_release(struct inode *inode, struct file *fp)
 	return 0;
 }
 
+static void vow_service_GetEngineInfo(unsigned int cmd,
+				      const struct vow_engine_version_t *ver)
+{
+	unsigned int length = VOW_ENGINE_INFO_LENGTH_BYTE;
+
+	if (cmd == VOW_GET_ALEXA_ENGINE_VER) {
+		pr_debug("VOW_GET_ALEXA_ENGINE_VER = %s, %lu, %lu, %d",
+			 vowserv.alexa_engine_version,
+			 ver->data_addr, ver->return_size_addr, length);
+		copy_to_user((void __user *)ver->data_addr,
+			     vowserv.alexa_engine_version, length);
+	} else if (cmd == VOW_GET_GOOGLE_ARCH) {
+		pr_debug("VOW_GET_GOOGLE_ARCH = %s, %lu, %lu, %d",
+			 vowserv.google_engine_arch,
+			 ver->data_addr, ver->return_size_addr, length);
+		copy_to_user((void __user *)ver->data_addr,
+			     vowserv.google_engine_arch, length);
+	}
+	copy_to_user((void __user *)ver->return_size_addr, &length,
+		     sizeof(length));
+}
+
 static long VowDrv_ioctl(struct file *fp, unsigned int cmd, unsigned long arg)
 {
 	int ret = 0;
@@ -2707,33 +2734,10 @@ static long VowDrv_ioctl(struct file *fp, unsigned int cmd, unsigned long arg)
 	case VOW_GET_GOOGLE_ARCH:
 	case VOW_GET_ALEXA_ENGINE_VER: {
 		struct vow_engine_version_t engine_ver_temp;
-		unsigned int length = VOW_ENGINE_INFO_LENGTH_BYTE;
-
-		copy_from_user((void *)&engine_ver_temp,
-				 (const void __user *)arg,
-				 sizeof(struct vow_engine_version_t));
-		if ((unsigned int)cmd == VOW_GET_ALEXA_ENGINE_VER) {
-			pr_debug("VOW_GET_ALEXA_ENGINE_VER = %s, %lu, %lu, %d",
-				 vowserv.alexa_engine_version,
-				 engine_ver_temp.data_addr,
-				 engine_ver_temp.return_size_addr,
-				 length);
-			copy_to_user((void __user *)engine_ver_temp.data_addr,
-				 vowserv.alexa_engine_version,
-				 length);
-		} else if ((unsigned int)cmd == VOW_GET_GOOGLE_ARCH) {
-			pr_debug("VOW_GET_GOOGLE_ARCH = %s, %lu, %lu, %d",
-					 vowserv.google_engine_arch,
-					 engine_ver_temp.data_addr,
-					 engine_ver_temp.return_size_addr,
-					 length);
-			copy_to_user((void __user *)engine_ver_temp.data_addr,
-					 vowserv.google_engine_arch,
-					 length);
-		}
-		copy_to_user((void __user *)engine_ver_temp.return_size_addr,
-				 &length,
-				 sizeof(unsigned int));
+
+		copy_from_user(&engine_ver_temp, (const void __user *)arg,
+			       sizeof(engine_ver_temp));
+		vow_service_GetEngineInfo(cmd, &engine_ver_temp);
 	}
 		break;
 	default:
@@ -2771,68 +2775,78 @@ static long VowDrv_compat_ioctl(struct file *fp,
 		break;
 	case VOW_MODEL_START:
 	case VOW_MODEL_STOP: {
-		struct vow_model_start_kernel_t __user *data32;
-		struct vow_model_start_t __user *data;
-		int err;
-		compat_size_t l;
-
-		data32 = compat_ptr(arg);
-		data = compat_alloc_user_space(sizeof(*data));
+		struct vow_model_start_kernel_t __user *data32 = compat_ptr(arg);
+		struct vow_model_start_t data;
+		compat_size_t h, c;
 
-		err  = get_user(l, &data32->handle);
-		err |= put_user(l, &data->handle);
-		err |= get_user(l, &data32->confidence_level);
-		err |= put_user(l, &data->confidence_level);
+		if (get_user(h, &data32->handle) ||
+		    get_user(c, &data32->confidence_level))
+			return -EFAULT;
+		data.handle = h;
+		data.confidence_level = c;
 
-		ret = fp->f_op->unlocked_ioctl(fp, cmd, (unsigned long)data);
+		ret = vow_service_SetModelStatusKernel(
+			cmd == VOW_MODEL_START, data) ? 0 : -EFAULT;
 	}
 		break;
 	case VOW_READ_VOICE_DATA:
 	case VOW_SET_SPEAKER_MODEL:
 	case VOW_SET_APREG_INFO: {
-		struct vow_model_info_kernel_t __user *data32;
-		struct vow_model_info_t __user *data;
-		int err;
+		struct vow_model_info_kernel_t __user *data32 = compat_ptr(arg);
+		unsigned long info[MAX_VOW_INFO_LEN] = {0};
 		compat_size_t l;
-		compat_uptr_t p;
-
-		data32 = compat_ptr(arg);
-		data = compat_alloc_user_space(sizeof(*data));
-
-		err  = get_user(l, &data32->id);
-		err |= put_user(l, &data->id);
-		err |= get_user(l, &data32->keyword);
-		err |= put_user(l, &data->keyword);
-		err |= get_user(l, &data32->addr);
-		err |= put_user(l, &data->addr);
-		err |= get_user(l, &data32->size);
-		err |= put_user(l, &data->size);
-		err |= get_user(l, &data32->return_size_addr);
-		err |= put_user(l, &data->return_size_addr);
-		err |= get_user(l, &data32->uuid);
-		err |= put_user(l, &data->uuid);
-		err |= get_user(p, (compat_uptr_t *)&data32->data);
-		err |= put_user(p, (compat_uptr_t *)&data->data);
-
-		ret = fp->f_op->unlocked_ioctl(fp, cmd, (unsigned long)data);
+
+		if (get_user(l, &data32->id))
+			return -EFAULT;
+		info[0] = l;
+		if (get_user(l, &data32->keyword))
+			return -EFAULT;
+		info[1] = l;
+		if (get_user(l, &data32->addr))
+			return -EFAULT;
+		info[2] = l;
+		if (get_user(l, &data32->size))
+			return -EFAULT;
+		info[3] = l;
+		if (get_user(l, &data32->return_size_addr))
+			return -EFAULT;
+		info[4] = l;
+		if (get_user(l, &data32->uuid))
+			return -EFAULT;
+		info[5] = l;
+
+		if (vow_service_SetParameter(info))
+			return -EFAULT;
+		if (cmd == VOW_READ_VOICE_DATA) {
+			if (!vow_service_SetApAddrKernel())
+				ret = -EFAULT;
+			if ((vowserv.recording_flag == true) &&
+			    (vowserv.firstRead == true)) {
+				vowserv.firstRead = false;
+				VowDrv_SetFlag(VOW_FLAG_DEBUG, true);
+			}
+			vow_service_ReadVoiceData();
+		} else if (cmd == VOW_SET_SPEAKER_MODEL) {
+			ret = vow_service_SetSpeakerModelKernel() ? 0 : -EFAULT;
+		} else {
+			ret = vow_service_SetVBufAddrKernel() ? 0 : -EFAULT;
+		}
 	}
 		break;
 	case VOW_GET_GOOGLE_ARCH:
 	case VOW_GET_ALEXA_ENGINE_VER: {
-		struct vow_engine_version_kernel_t __user *data32;
-		struct vow_engine_version_t __user *data;
-		int err;
+		struct vow_engine_version_kernel_t __user *data32 = compat_ptr(arg);
+		struct vow_engine_version_t ver;
 		compat_size_t l;
 
-		data32 = compat_ptr(arg);
-		data = compat_alloc_user_space(sizeof(*data));
-
-		err  = get_user(l, &data32->return_size_addr);
-		err |= put_user(l, &data->return_size_addr);
-		err |= get_user(l, &data32->data_addr);
-		err |= put_user(l, &data->data_addr);
+		if (get_user(l, &data32->return_size_addr))
+			return -EFAULT;
+		ver.return_size_addr = l;
+		if (get_user(l, &data32->data_addr))
+			return -EFAULT;
+		ver.data_addr = l;
 
-		ret = fp->f_op->unlocked_ioctl(fp, cmd, (unsigned long)data);
+		vow_service_GetEngineInfo(cmd, &ver);
 	}
 		break;
 	default:
PATCH
echo "已应用补丁: vow-ver01-6.12-api"
