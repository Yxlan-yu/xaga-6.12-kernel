#!/bin/bash
# XAGA-PORT: gud-510-6.12-api -- GUD 510 MobiCoreDriver: pin_user_pages 6.12 签名与 strscpy。
# 幂等：文件已含标记则直接退出。
set -euo pipefail
WS=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
cd "$WS"
MARKER='XAGA-PORT: gud-510-6.12-api'
if grep -q "$MARKER" "kernel/kernel_device_modules-6.12/drivers/tee/gud/510/MobiCoreDriver/mmu.c"; then
	echo "已打过补丁: gud-510-6.12-api"
	exit 0
fi
patch -p1 --forward --batch <<'PATCH'
diff --git a/kernel/kernel_device_modules-6.12/drivers/tee/gud/510/MobiCoreDriver/client.c b/kernel/kernel_device_modules-6.12/drivers/tee/gud/510/MobiCoreDriver/client.c
index 9564a081e..a2e056d67 100644
--- a/kernel/kernel_device_modules-6.12/drivers/tee/gud/510/MobiCoreDriver/client.c
+++ b/kernel/kernel_device_modules-6.12/drivers/tee/gud/510/MobiCoreDriver/client.c
@@ -306,7 +306,7 @@ struct tee_client *client_create(bool is_from_kernel, const char *vm_id)
 	mutex_init(&client->cwsm_release_lock);
 	INIT_LIST_HEAD(&client->cwsms);
 	INIT_LIST_HEAD(&client->operations);
-	strlcpy(client->vm_id, vm_id, sizeof(client->vm_id));
+	strscpy(client->vm_id, vm_id, sizeof(client->vm_id));
 	/* Add client to list of clients */
 	mutex_lock(&client_ctx.clients_lock);
 	list_add_tail(&client->list, &client_ctx.clients);
diff --git a/kernel/kernel_device_modules-6.12/drivers/tee/gud/510/MobiCoreDriver/mmu.c b/kernel/kernel_device_modules-6.12/drivers/tee/gud/510/MobiCoreDriver/mmu.c
index 7fa77856b..1e241f8a0 100644
--- a/kernel/kernel_device_modules-6.12/drivers/tee/gud/510/MobiCoreDriver/mmu.c
+++ b/kernel/kernel_device_modules-6.12/drivers/tee/gud/510/MobiCoreDriver/mmu.c
@@ -12,6 +12,7 @@
  * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
  * GNU General Public License for more details.
  */
+/* XAGA-PORT: gud-510-6.12-api -- pin_user_pages 6.12 signature. */
 
 #include <asm/pgtable.h>
 #include <linux/semaphore.h>
@@ -159,7 +160,7 @@ static inline long gup_local(struct mm_struct *mm, uintptr_t start,
 	if (write)
 		gup_flags |= FOLL_WRITE;
 
-	return pin_user_pages(start, nr_pages, gup_flags, pages, NULL);
+	return pin_user_pages(start, nr_pages, gup_flags, pages);
 }
 #endif
 
diff --git a/kernel/kernel_device_modules-6.12/drivers/tee/gud/510/MobiCoreDriver/vlx_fe.c b/kernel/kernel_device_modules-6.12/drivers/tee/gud/510/MobiCoreDriver/vlx_fe.c
index 91b395d39..1d4c75dda 100644
--- a/kernel/kernel_device_modules-6.12/drivers/tee/gud/510/MobiCoreDriver/vlx_fe.c
+++ b/kernel/kernel_device_modules-6.12/drivers/tee/gud/510/MobiCoreDriver/vlx_fe.c
@@ -476,7 +476,7 @@ static void vlx_fe_start(void *cookie)
 
 	/* Set the cmd for the BE with the FE's name*/
 	vlx_fe->pfe.fe2be_data->cmd = TEE_CONNECT;
-	strlcpy(vlx_fe->pfe.fe2be_data->server_name,
+	strscpy(vlx_fe->pfe.fe2be_data->server_name,
 		vlx_fe->vm_info->callback_channel_name,
 		sizeof(vlx_fe->pfe.fe2be_data->server_name));
 	vlx_fe->pfe.fe2be_data->server_name[
diff --git a/kernel/kernel_device_modules-6.12/drivers/tee/gud/510/MobiCoreDriver/xen_be.c b/kernel/kernel_device_modules-6.12/drivers/tee/gud/510/MobiCoreDriver/xen_be.c
index 211313db6..77daacca0 100644
--- a/kernel/kernel_device_modules-6.12/drivers/tee/gud/510/MobiCoreDriver/xen_be.c
+++ b/kernel/kernel_device_modules-6.12/drivers/tee/gud/510/MobiCoreDriver/xen_be.c
@@ -607,7 +607,7 @@ static int xen_be_early_init(int (*probe)(void), int (*start)(void))
 	if (IS_ERR(be_vm_id))
 		return PTR_ERR(be_vm_id);
 
-	strlcpy(l_ctx.vm_id, be_vm_id, sizeof(l_ctx.vm_id));
+	strscpy(l_ctx.vm_id, be_vm_id, sizeof(l_ctx.vm_id));
 	kfree(be_vm_id);
 	return 0;
 };
PATCH
echo "已应用补丁: gud-510-6.12-api"
