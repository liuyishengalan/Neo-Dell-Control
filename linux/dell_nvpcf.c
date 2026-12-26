// SPDX-License-Identifier: GPL-2.0-only
/*
 * Opt-in companion to the matched 18 Plus Intel override. Only replace the
 * in-memory NVCT method. Replaying NvdTable from an earlier boot would also
 * replay the firmware's SystemMemory addresses for VBOR, SGOP and NOPR.
 * There is no user-supplied AML, user-selectable wattage or EC write.
 */
#include <linux/acpi.h>
#include <linux/dmi.h>
#include <linux/module.h>
#include <linux/pci.h>
#if __has_include(<linux/hex.h>)
#include <linux/hex.h>
#endif
#include <linux/security.h>
#include <crypto/sha2.h>

#if defined(CONFIG_X86_64) && defined(CONFIG_ACPI) && IS_ENABLED(CONFIG_CRYPTO_LIB_SHA256) && defined(CONFIG_PCI)

#define DBD5_SHA "3a99750eff73dda109417066dca26e062f707c4c8783fa2cecab278b7c84b6e5"
#define DBD6_SHA "ad33d06aa394379c55a093f98764a0eb205449a971070a63980df285c943aeda"
#define DBD7_SHA "4ad61a99dddd741dae0438a7ef258f01a8a5b5fbc9e46887f8bd27797c75fe31"
#define NVIDIA_SHA "0ec23425f37917b7aafb841318be82fe5ef1762d6ae666b9d25c104081ccf5cb"
#define NVIDIA_SIZE 17596
#define NVCT_START 0x1100
#define NVCT_END 0x13f6
#define NVCT_PATH "\\_SB.PC00.RP09.PXSX.NVCT"

static bool enabled;
module_param(enabled, bool, 0444);
MODULE_PARM_DESC(enabled, "Use the MB18250 NVPCF offsets on a verified 18 Plus policy boot");

/*
 * Read the cached integers copied by NPCF GET. Never call the DSM, NVCT or
 * a GPU register here. A successful method installation is not evidence that
 * a consumer has queried the new AC policy.
 */
static int cached_offsets(char *buf, const struct kernel_param *param)
{
	static char * const fields[] = {
		"\\_SB.NPCF.ACBT", "\\_SB.NPCF.ATPP", "\\_SB.NPCF.AMAT",
		"\\_SB.NPCF.AMIT", "\\_SB.NPCF.DBAC",
	};
	unsigned long long values[ARRAY_SIZE(fields)];
	acpi_object_type type;
	acpi_handle handle;
	int i;

	for (i = 0; i < ARRAY_SIZE(fields); i++) {
		if (ACPI_FAILURE(acpi_get_handle(NULL, fields[i], &handle)) ||
		    ACPI_FAILURE(acpi_get_type(handle, &type)) || type != ACPI_TYPE_INTEGER ||
		    ACPI_FAILURE(acpi_evaluate_integer(handle, NULL, NULL, &values[i])))
			return -ENODATA;
	}
	return sysfs_emit(buf, "%d %d %d %d %d\n", (s16)values[0], (s16)values[1],
			  (s16)values[2], (s16)values[3], (s16)values[4]);
}

static const struct kernel_param_ops offset_ops = {
	.get = cached_offsets,
};
module_param_cb(ac_offsets, &offset_ops, NULL, 0444);
MODULE_PARM_DESC(ac_offsets, "Last cTGP, TPP, maximum, minimum in 1/8 W and AC disable flag");

static bool __init matches(const void *data, size_t size, const char *expected)
{
	u8 actual[SHA256_DIGEST_SIZE], wanted[SHA256_DIGEST_SIZE];

	sha256(data, size, actual);
	return !hex2bin(wanted, expected, sizeof(wanted)) &&
		!memcmp(actual, wanted, sizeof(actual));
}

static u8 __init checksum(const u8 *bytes, size_t size)
{
	u8 sum = 0;

	while (size--)
		sum += *bytes++;
	return sum;
}

/* Normalize only the six relocated DWORDs for the comparison. None of these
 * fields are installed. Reject any difference in the AML, including NVPU,
 * NVCT, the NPCF response layout or the GPU generation checks.
 */
static u8 *__init reviewed_nvidia(struct acpi_table_header *table)
{
	static const u16 offsets[] = { 0xa38, 0xa3d, 0xaa5, 0xaaa, 0xb11, 0xb16 };
	u8 *copy;
	int i;

	if (table->length != NVIDIA_SIZE)
		return NULL;
	copy = kmemdup(table, NVIDIA_SIZE, GFP_KERNEL);
	if (!copy)
		return NULL;
	if (checksum(copy, NVIDIA_SIZE))
		goto invalid;
	for (i = 0; i < ARRAY_SIZE(offsets); i++)
		memcpy(copy + offsets[i], "\xaa\x55\xaa\x55", 4);
	copy[9] -= checksum(copy, NVIDIA_SIZE);
	if (matches(copy, NVIDIA_SIZE, NVIDIA_SHA))
		return copy;
invalid:
	kfree(copy);
	return NULL;
}

/*
 * ACPICA accepts one absolute MethodOp in a temporary SSDT. Keep the entire
 * original serialized NVCT body and append the following guarded ASL only.
 * NVCT calls NVPU for the non-performance profiles before reaching this code.
 * The two named integers are consumed by NPCF function 2 on its next query.
 *
 * If ((BMID == Zero) && CondRefOf (\_SB.ODV0)) {
 *     Local0 = NDID
 *     If (Local0 == 0x2C39 || Local0 == 0x2C38 || Local0 == 0x2C2C) {
 *         If (OACB == 0x0118) { OATP = 0x01D0 }
 *         ElseIf (OACB == Zero) { OACB = 0xF0 }
 *     } ElseIf (Local0 == 0x2F38) {
 *         If (OACB == 0x28) { OATP = 0x0208 }
 *         ElseIf (OACB == Zero) { OATP = 0x0190 }
 *     } ElseIf (Local0 == 0x2DB8 || Local0 == 0x2D39 || Local0 == 0x2D2C) {
 *         If (OACB == 0x28) { OATP = 0x0220 }
 *         ElseIf (OACB == Zero) { OATP = 0x01D0 }
 *     }
 * }
 */
static const u8 policy[] __initconst = {
	0xa0, 0x47, 0x0b, 0x90, 0x93, 'B', 'M', 'I', 'D', 0x00,
	0x5b, 0x12, 0x5c, 0x2e, '_', 'S', 'B', '_', 'O', 'D', 'V', '0', 0x00,
	0x70, 'N', 'D', 'I', 'D', 0x60, 0xa0, 0x35, 0x91, 0x91,
	0x93, 0x60, 0x0b, 0x39, 0x2c, 0x93, 0x60, 0x0b, 0x38, 0x2c,
	0x93, 0x60, 0x0b, 0x2c, 0x2c, 0xa0, 0x11,
	0x93, 'O', 'A', 'C', 'B', 0x0b, 0x18, 0x01,
	0x70, 0x0b, 0xd0, 0x01, 'O', 'A', 'T', 'P',
	0xa1, 0x10, 0xa0, 0x0e, 0x93, 'O', 'A', 'C', 'B', 0,
	0x70, 0x0a, 0xf0, 'O', 'A', 'C', 'B',
	0xa1, 0x44, 0x06, 0xa0, 0x29, 0x93, 0x60, 0x0b, 0x38, 0x2f,
	0xa0, 0x10, 0x93, 'O', 'A', 'C', 'B', 0x0a, 0x28,
	0x70, 0x0b, 0x08, 0x02, 'O', 'A', 'T', 'P',
	0xa1, 0x11, 0xa0, 0x0f, 0x93, 'O', 'A', 'C', 'B', 0,
	0x70, 0x0b, 0x90, 0x01, 'O', 'A', 'T', 'P',
	0xa1, 0x37, 0xa0, 0x35, 0x91, 0x91,
	0x93, 0x60, 0x0b, 0xb8, 0x2d, 0x93, 0x60, 0x0b, 0x39, 0x2d,
	0x93, 0x60, 0x0b, 0x2c, 0x2d,
	0xa0, 0x10, 0x93, 'O', 'A', 'C', 'B', 0x0a, 0x28,
	0x70, 0x0b, 0x20, 0x02, 'O', 'A', 'T', 'P',
	0xa1, 0x11, 0xa0, 0x0f, 0x93, 'O', 'A', 'C', 'B', 0,
	0x70, 0x0b, 0xd0, 0x01, 'O', 'A', 'T', 'P',
};

static int __init install_nvct(const u8 *body)
{
	static const u8 path[] = "\x5c\x2f\x05_SB_PC00RP09PXSXNVCT\x08";
	const int original = NVCT_END - NVCT_START;
	const int namesize = sizeof(path) - 1;
	const int pkg = 2 + namesize + original + sizeof(policy);
	struct acpi_table_header *header;
	acpi_handle handle;
	acpi_status status;
	acpi_object_type type;
	u8 *aml;

	if (ACPI_FAILURE(acpi_get_handle(NULL, NVCT_PATH, &handle)) ||
	    ACPI_FAILURE(acpi_get_type(handle, &type)) || type != ACPI_TYPE_METHOD)
		return -ENODEV;
	header = kzalloc(sizeof(*header) + 1 + pkg, GFP_KERNEL);
	if (!header)
		return -ENOMEM;
	memcpy(header->signature, ACPI_SIG_SSDT, 4);
	header->length = sizeof(*header) + 1 + pkg;
	header->revision = 2;
	aml = (u8 *)(header + 1);
	aml[0] = 0x14; /* MethodOp, two-byte PkgLength */
	aml[1] = 0x40 | (pkg & 0xf);
	aml[2] = pkg >> 4;
	memcpy(aml + 3, path, namesize);
	memcpy(aml + 3 + namesize, body, original);
	memcpy(aml + 3 + namesize + original, policy, sizeof(policy));
	header->checksum = -checksum((u8 *)header, header->length);
	status = acpi_install_method((u8 *)header);
	kfree(header);
	return ACPI_SUCCESS(status) ? 0 : -EIO;
}

/* The Intel table must be the one reviewed for this exact display group. */
static const char *__init expected_intel_table(void)
{
	struct pci_dev *gpu = NULL;
	acpi_handle pxsx;
	u16 device = 0;
	int count = 0;

	if (ACPI_FAILURE(acpi_get_handle(NULL, "\\_SB.PC00.RP09.PXSX", &pxsx)))
		return NULL;
	for_each_pci_dev(gpu) {
		if (gpu->vendor == PCI_VENDOR_ID_NVIDIA &&
		    gpu->subsystem_vendor == PCI_VENDOR_ID_DELL &&
		    gpu->subsystem_device == 0x0d12 && (gpu->class >> 16) == 0x03 &&
		    ACPI_HANDLE(&gpu->dev) == pxsx) {
			device = gpu->device;
			count++;
		}
	}
	if (count != 1)
		return NULL;
	switch (device) {
	case 0x2db8:
	case 0x2d39:
	case 0x2d2c:
		return DBD5_SHA;
	case 0x2f38:
		return DBD6_SHA;
	case 0x2c39:
	case 0x2c38:
	case 0x2c2c:
		return DBD7_SHA;
	default:
		return NULL;
	}
}

static int __init dell_nvpcf_init(void)
{
	struct acpi_table_header *table;
	u8 *nvidia = NULL;
	int i, ret = -ENODEV;
	bool intel = false;
	const char *expected;

	if (!enabled || security_locked_down(LOCKDOWN_ACPI_TABLES))
		return -EPERM;
	if (!dmi_match(DMI_SYS_VENDOR, "Dell Inc.") ||
	    !dmi_match(DMI_PRODUCT_NAME, "Dell Pro Max 16 Plus MB16250") ||
	    !dmi_match(DMI_PRODUCT_SKU, "0D12") ||
	    !(dmi_match(DMI_BIOS_VERSION, "3.3.2") ||
	      dmi_match(DMI_BIOS_VERSION, "3.5.2") ||
	      dmi_match(DMI_BIOS_VERSION, "3.7.0")))
		return -ENODEV;

	expected = expected_intel_table();
	if (!expected)
		return -ENODEV;

	for (i = 1; ; i++) {
		acpi_status status = acpi_get_table(ACPI_SIG_SSDT, i, &table);

		if (status == AE_NOT_FOUND)
			break;
		if (ACPI_FAILURE(status))
			goto out;
		if (!memcmp(table->oem_table_id, "PDatTabl", 8)) {
			if (intel || table->length != 29891 ||
			    !matches(table, table->length, expected))
				goto reject;
			intel = true;
		} else if (!memcmp(table->oem_table_id, "NvdTable", 8)) {
			if (nvidia)
				goto reject;
			nvidia = reviewed_nvidia(table);
			if (!nvidia)
				goto reject;
		}
		acpi_put_table(table);
	}
	if (intel && nvidia) {
		ret = install_nvct(nvidia + NVCT_START);
		if (!ret)
			pr_info("dell_nvpcf: MB18250 NVCT policy installed for this boot\n");
	}
	goto out;
reject:
	acpi_put_table(table);
out:
	kfree(nvidia);
	return ret;
}
#else
static int __init dell_nvpcf_init(void)
{
	return -ENODEV;
}
#endif

/* No unload. The original method returns on an ordinary boot. */
module_init(dell_nvpcf_init);
MODULE_LICENSE("GPL");
MODULE_VERSION("2");
MODULE_DESCRIPTION("Dell Pro Max 16 Plus experimental 18 Plus NVPCF companion");
