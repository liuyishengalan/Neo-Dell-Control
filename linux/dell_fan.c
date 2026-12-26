// SPDX-License-Identifier: GPL-2.0-only
/* Dell LegacyDiags via ACPI WMI. One open file owns the whole fan session. */
#include <linux/acpi.h>
#include <linux/capability.h>
#include <linux/delay.h>
#include <linux/dmi.h>
#include <linux/miscdevice.h>
#include <linux/module.h>
#include <linux/mutex.h>
#include <linux/suspend.h>
#include <linux/uaccess.h>
#include <linux/workqueue.h>

#define DIAG_GUID "F1DDEE52-063C-4784-A11E-8A06684B9B01"
#define LEASE (6 * HZ)

struct request {
	u32 op, fan, value, result;
};
#define DELL_CTL _IOWR('D', 1, struct request)
enum operation { STATE, SPEED, NOMINAL, TEMP, TAKE, LEVEL, RPM, BEAT, AUTO, WATTS };

static DEFINE_MUTEX(lock);
static bool opened, active, suspended, restore_pending;
static unsigned long expires;
static void timeout(struct work_struct *work);
static DECLARE_DELAYED_WORK(watchdog, timeout);

/* Execute takes four 4-byte aligned length/value pairs. Reject short replies. */
static int execute(u32 ax, u32 bx, u32 cx, u32 *regs)
{
	u32 payload[] = { 4, ax, 4, bx, 4, cx, 4, 0 };
	struct acpi_buffer in = { sizeof(payload), payload };
	struct acpi_buffer out = { ACPI_ALLOCATE_BUFFER, NULL };
	union acpi_object *obj;
	int i, ret = -EIO;

	if (ACPI_FAILURE(wmi_evaluate_method(DIAG_GUID, 0, 1, &in, &out)))
		return -EIO;
	obj = out.pointer;
	if (!obj || obj->type != ACPI_TYPE_BUFFER || obj->buffer.length < 32)
		goto done;
	for (i = 0; i < 4; i++) {
		u32 size;
		u8 *p = obj->buffer.pointer + 8 * i;

		memcpy(&size, p, 4);
		if (size != 4)
			goto done;
		memcpy(&regs[i], p + 4, 4);
	}
	if (regs[0] != ax && (regs[0] & 0xffff) != 0xffff)
		ret = 0;
done:
	kfree(obj);
	return ret;
}

static int mode(u32 command)
{
	u32 r[4];

	if (execute(command, 0, 0, r) || (s32)r[0] < 0)
		return -EIO;
	return 0;
}

static int restore(void)
{
	int i;

	active = false;
	restore_pending = true;
	for (i = 0; i < 3; i++) {
		if (!mode(0x31a3) || !mode(0x35a3)) {
			restore_pending = false;
			return 0;
		}
		msleep(250);
	}
	pr_err("dell_fan: BIOS auto restore unconfirmed! Check cooling immediately\n");
	return -EIO;
}

static void timeout(struct work_struct *work)
{
	mutex_lock(&lock);
	if (active) {
		long left = expires - jiffies;

		if (left > 0)
			mod_delayed_work(system_wq, &watchdog, left);
		else
			restore();
	}
	mutex_unlock(&lock);
}

static int dispatch(struct request *q)
{
	u32 r[4], id = q->fan, v = q->value;
	int err;

	if (suspended)
		return -EBUSY;
	if (id >= 16)
		return -EINVAL;
	if (active && q->op != AUTO && time_after_eq(jiffies, expires)) {
		restore();
		return -ETIMEDOUT;
	}
	switch (q->op) {
	case STATE:
		err = execute(0xa3, id, 0, r);
		break;
	case SPEED:
		err = execute(0x2a3, id, 0, r);
		break;
	case NOMINAL:
		if (v > 6)
			return -EINVAL;
		err = execute(0x4a3, id | (v << 8), 0, r);
		break;
	case TEMP:
		if (id >= 10)
			return -EINVAL;
		err = execute(0x10a3, id, 0, r);
		break;
	case WATTS:
		err = execute(0x24a3, 0x300, 0, r);
		break;
	case TAKE:
		if (active || restore_pending)
			return -EBUSY;
		if (mode(0x30a3) && mode(0x34a3)) {
			restore();
			return -EIO;
		}
		active = true;
		fallthrough;
	case BEAT:
		if (!active)
			return -EPIPE;
		expires = jiffies + LEASE;
		mod_delayed_work(system_wq, &watchdog, LEASE);
		return 0;
	case AUTO:
		return restore();
	case LEVEL:
	case RPM:
		if (!active)
			return -EPIPE;
		if (q->op == RPM) {
			if (v > 30000)
				return -EINVAL;
			err = execute(0x1a3, id | 0x8300, v, r);
			if (!err && r[0])
				err = -EIO;
		} else {
			if (v > 6)
				return -EINVAL;
			err = execute(0x1a3, id | (v << 8), 0, r);
			if (!err && (s32)r[0] < 0 &&
			    (execute(0xa3, id, 0, r) || (r[0] & 255) != v))
				err = -EIO;
		}
		if (err)
			restore();
		return err;
	default:
		return -EINVAL;
	}
	if (!err)
		q->result = r[0] & ((q->op == STATE || q->op == TEMP) ? 255 : 65535);
	return err;
}

static long control(struct file *file, unsigned int cmd, unsigned long arg)
{
	struct request q;
	void __user *ptr = (void __user *)arg;
	int ret;

	if (cmd != DELL_CTL)
		return -ENOTTY;
	if (!capable(CAP_SYS_ADMIN))
		return -EPERM;
	if (copy_from_user(&q, ptr, sizeof(q)))
		return -EFAULT;
	mutex_lock(&lock);
	ret = dispatch(&q);
	mutex_unlock(&lock);
	if (!ret && copy_to_user(ptr, &q, sizeof(q)))
		return -EFAULT;
	return ret;
}

static int start(struct inode *inode, struct file *file)
{
	u32 r[4];
	int i, ret = -ENODEV;

	if (!capable(CAP_SYS_ADMIN))
		return -EPERM;
	mutex_lock(&lock);
	if (opened || suspended) {
		ret = -EBUSY;
	} else {
		for (i = 0xfea3; i <= 0xffa3; i += 0x100)
			if (!execute(i, 0, 0, r) && r[0] == 0x44494147 &&
			    r[3] == 0x44454c4c) {
				opened = true;
				ret = 0;
				break;
			}
	}
	mutex_unlock(&lock);
	return ret;
}

static int finish(struct inode *inode, struct file *file)
{
	mutex_lock(&lock);
	if (active)
		restore();
	opened = false;
	mutex_unlock(&lock);
	return 0;
}

static int power_event(struct notifier_block *nb, unsigned long event, void *data)
{
	int err = 0;

	mutex_lock(&lock);
	switch (event) {
	case PM_SUSPEND_PREPARE:
	case PM_HIBERNATION_PREPARE:
	case PM_RESTORE_PREPARE:
		if (active || restore_pending)
			err = restore();
		suspended = !err;
		break;
	case PM_POST_SUSPEND:
	case PM_POST_HIBERNATION:
	case PM_POST_RESTORE:
		suspended = false;
		break;
	}
	mutex_unlock(&lock);
	return notifier_from_errno(err);
}

static struct notifier_block pm = { .notifier_call = power_event };
static const struct file_operations ops = {
	.owner = THIS_MODULE, .open = start, .release = finish,
	.unlocked_ioctl = control,
};
static struct miscdevice device = {
	.minor = MISC_DYNAMIC_MINOR, .name = "dell-fan", .mode = 0600, .fops = &ops,
};

static int __init setup_device(void)
{
	int ret;

	if (!dmi_match(DMI_SYS_VENDOR, "Dell Inc.") || !wmi_has_guid(DIAG_GUID))
		return -ENODEV;
	ret = register_pm_notifier(&pm);
	if (ret)
		return ret;
	ret = misc_register(&device);
	if (ret)
		unregister_pm_notifier(&pm);
	return ret;
}

static void __exit remove_device(void)
{
	misc_deregister(&device);
	unregister_pm_notifier(&pm);
	cancel_delayed_work_sync(&watchdog);
	if (restore_pending)
		restore();
}
module_init(setup_device);
module_exit(remove_device);
MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("Dell Control bounded LegacyDiags fan sessions");
