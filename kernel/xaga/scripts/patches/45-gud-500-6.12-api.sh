#!/bin/bash
# XAGA-PORT: gud-500-6.12-api -- GUD 500 MobiCoreDriver: timespec64/freezer/get_user_pages/vm_flags/strscpy/MAX_PAGE_ORDER/get_task_exe_file。
# 幂等：文件已含标记则直接退出。
set -euo pipefail
WS=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
cd "$WS"
MARKER='XAGA-PORT: gud-500-6.12-api'
if grep -q "$MARKER" "kernel/kernel_device_modules-6.12/drivers/tee/gud/500/MobiCoreDriver/nq.c"; then
	echo "已打过补丁: gud-500-6.12-api"
	exit 0
fi
patch -p1 --forward --batch <<'PATCH'
diff --git a/kernel/kernel_device_modules-6.12/drivers/tee/gud/500/MobiCoreDriver/client.c b/kernel/kernel_device_modules-6.12/drivers/tee/gud/500/MobiCoreDriver/client.c
index 040e99c41..d535ef768 100644
--- a/kernel/kernel_device_modules-6.12/drivers/tee/gud/500/MobiCoreDriver/client.c
+++ b/kernel/kernel_device_modules-6.12/drivers/tee/gud/500/MobiCoreDriver/client.c
@@ -171,7 +171,7 @@ static int cbuf_map(struct vm_area_struct *vmarea, uintptr_t addr, u32 len,
 		return ret;
 	}
 
-	vmarea->vm_flags |= VM_IO;
+	vm_flags_set(vmarea, VM_IO);
 	ret = remap_pfn_range(vmarea, vmarea->vm_start,
 			      page_to_pfn(virt_to_page(addr)),
 			      vmarea->vm_end - vmarea->vm_start,
@@ -408,7 +408,7 @@ struct tee_client *client_create(bool is_from_kernel, const char *vm_id)
 	mutex_init(&client->cwsm_release_lock);
 	INIT_LIST_HEAD(&client->cwsms);
 	INIT_LIST_HEAD(&client->operations);
-	strlcpy(client->vm_id, vm_id, sizeof(client->vm_id));
+	strscpy(client->vm_id, vm_id, sizeof(client->vm_id));
 	/* Add client to list of clients */
 	mutex_lock(&client_ctx.clients_lock);
 	list_add_tail(&client->list, &client_ctx.clients);
@@ -1155,7 +1155,7 @@ int client_cbuf_create(struct tee_client *client, u32 len, uintptr_t *addr,
 	}
 
 	order = get_order(len);
-	if (order > MAX_ORDER) {
+	if (order > MAX_PAGE_ORDER) {
 		ret = -ENOMEM;
 		mc_dev_err(ret, "Buffer size too large");
 		return ret;
diff --git a/kernel/kernel_device_modules-6.12/drivers/tee/gud/500/MobiCoreDriver/mcp.c b/kernel/kernel_device_modules-6.12/drivers/tee/gud/500/MobiCoreDriver/mcp.c
index 03d2ace1e..58e54c79c 100644
--- a/kernel/kernel_device_modules-6.12/drivers/tee/gud/500/MobiCoreDriver/mcp.c
+++ b/kernel/kernel_device_modules-6.12/drivers/tee/gud/500/MobiCoreDriver/mcp.c
@@ -244,7 +244,7 @@ int mcp_wait(struct mcp_session *session, s32 timeout)
 	mutex_unlock(&session->notif_wait_lock);
 	if (ret) {
 #ifdef CONFIG_FREEZER
-		if (ret == -ERESTARTSYS && system_freezing_cnt.counter == 1)
+		if (ret == -ERESTARTSYS && freezing(current))
 			mc_dev_devel("freezing session %x", session->sid);
 		else
 #endif
diff --git a/kernel/kernel_device_modules-6.12/drivers/tee/gud/500/MobiCoreDriver/mmu.c b/kernel/kernel_device_modules-6.12/drivers/tee/gud/500/MobiCoreDriver/mmu.c
index d77367380..95624d103 100644
--- a/kernel/kernel_device_modules-6.12/drivers/tee/gud/500/MobiCoreDriver/mmu.c
+++ b/kernel/kernel_device_modules-6.12/drivers/tee/gud/500/MobiCoreDriver/mmu.c
@@ -73,10 +73,11 @@ static inline long gup_local(struct mm_struct *mm, uintptr_t start,
 {
 	unsigned int gup_flags = 0;
 
+	(void)mm;
 	if (write)
 		gup_flags |= FOLL_WRITE;
 
-	return get_user_pages(start, nr_pages, gup_flags, pages, NULL);
+	return get_user_pages(start, nr_pages, gup_flags, pages);
 }
 
 static inline long gup_local_repeat(struct mm_struct *mm, uintptr_t start,
diff --git a/kernel/kernel_device_modules-6.12/drivers/tee/gud/500/MobiCoreDriver/nq.c b/kernel/kernel_device_modules-6.12/drivers/tee/gud/500/MobiCoreDriver/nq.c
index 6b0af6ada..ebb15623b 100644
--- a/kernel/kernel_device_modules-6.12/drivers/tee/gud/500/MobiCoreDriver/nq.c
+++ b/kernel/kernel_device_modules-6.12/drivers/tee/gud/500/MobiCoreDriver/nq.c
@@ -12,6 +12,7 @@
  * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
  * GNU General Public License for more details.
  */
+/* XAGA-PORT: gud-500-6.12-api -- timespec64/freezer/gup/vm_flags/strscpy. */
 
 #include <linux/debugfs.h>
 #include <linux/delay.h>
@@ -26,6 +27,7 @@
 #include <linux/sched.h>
 #include <linux/wait.h>
 #include <linux/sched/clock.h>	/* local_clock */
+#include <linux/timekeeping.h>
 
 #include "platform.h"			/* CPU-related information */
 
@@ -218,10 +220,10 @@ static inline bool nq_notifications_flush(void)
 
 static inline void nq_update_time(void)
 {
-	struct timespec tm1, tm2;
+	struct timespec64 tm1, tm2;
 
-	getnstimeofday(&tm1);
-	getrawmonotonic(&tm2);
+	ktime_get_real_ts64(&tm1);
+	ktime_get_raw_ts64(&tm2);
 	mutex_lock(&l_ctx.mcp_time_mutex);
 	l_ctx.time->wall_clock_seconds = tm1.tv_sec;
 	l_ctx.time->wall_clock_nsec    = tm1.tv_nsec;
diff --git a/kernel/kernel_device_modules-6.12/drivers/tee/gud/500/MobiCoreDriver/session.c b/kernel/kernel_device_modules-6.12/drivers/tee/gud/500/MobiCoreDriver/session.c
index 4e25df5f2..219e87d44 100644
--- a/kernel/kernel_device_modules-6.12/drivers/tee/gud/500/MobiCoreDriver/session.c
+++ b/kernel/kernel_device_modules-6.12/drivers/tee/gud/500/MobiCoreDriver/session.c
@@ -120,7 +120,8 @@ static void wsm_free(struct tee_session *session, struct tee_wsm *wsm)
 static int hash_path_and_data(struct task_struct *task, u8 *hash,
 			      const void *data, unsigned int data_len)
 {
-	struct file *exe_file;
+	struct mm_struct *mm;
+	struct file *exe_file = NULL;
 	struct crypto_shash *tfm;
 	struct shash_desc *desc;
 	size_t desc_size;
@@ -133,7 +134,20 @@ static int hash_path_and_data(struct task_struct *task, u8 *hash,
 	if (!buf)
 		return -ENOMEM;
 
-	exe_file = get_task_exe_file(task);
+	/* get_task_exe_file() is no longer exported on 6.12; pin mm and take
+	 * our own reference on exe_file for the duration of d_path().
+	 */
+	mm = get_task_mm(task);
+	if (!mm) {
+		ret = -EPERM;
+		goto end;
+	}
+	mmap_read_lock(mm);
+	exe_file = mm->exe_file;
+	if (exe_file)
+		get_file(exe_file);
+	mmap_read_unlock(mm);
+	mmput(mm);
 	if (!exe_file) {
 		ret = -ENOENT;
 		goto end;
@@ -184,6 +198,8 @@ static int hash_path_and_data(struct task_struct *task, u8 *hash,
 err_desc:
 	crypto_free_shash(tfm);
 end:
+	if (exe_file)
+		fput(exe_file);
 	free_page((unsigned long)buf);
 
 	return ret;
diff --git a/kernel/kernel_device_modules-6.12/drivers/tee/gud/500/MobiCoreDriver/xen_be.c b/kernel/kernel_device_modules-6.12/drivers/tee/gud/500/MobiCoreDriver/xen_be.c
index 3dfe488fd..a01ea0359 100644
--- a/kernel/kernel_device_modules-6.12/drivers/tee/gud/500/MobiCoreDriver/xen_be.c
+++ b/kernel/kernel_device_modules-6.12/drivers/tee/gud/500/MobiCoreDriver/xen_be.c
@@ -1156,7 +1156,7 @@ static int xen_be_early_init(int (*probe)(void), int (*start)(void))
 	if (IS_ERR(be_vm_id))
 		return PTR_ERR(be_vm_id);
 
-	strlcpy(l_ctx.vm_id, be_vm_id, sizeof(l_ctx.vm_id));
+	strscpy(l_ctx.vm_id, be_vm_id, sizeof(l_ctx.vm_id));
 	kfree(be_vm_id);
 	return 0;
 };
PATCH
echo "已应用补丁: gud-500-6.12-api"
