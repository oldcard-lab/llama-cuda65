#!/usr/bin/env python3
"""Apply the llama-cuda65 kernel-7.0 edits to an extracted NVIDIA 340.108 driver tree.

Run it on a tree that is NVIDIA-Linux-x86_64-340.108-no-compat32.run, extracted, with the AUR nvidia-340xx
patches 0001-0019 applied (build-module.sh does all of this in order). This repository ships no NVIDIA files:
this script holds our replacement text and the one-line strings it looks for, and it checks the SHA-256 of
every file before and after editing, so it either produces exactly the tree we built and tested or changes
nothing and fails.

    python3 apply-edits.py <extracted driver dir>
"""
import hashlib
import sys
from pathlib import Path

# SHA-256 of each file before (340.108 + AUR 0001-0019) and after our edits.
FILES = {
    "kernel/conftest.sh": (
        "7c0199318a9903099b795e7d4f20667d90ea022a88c7c4d09ba51d71a42bb608",
        "414b5b290910c098e9338f2a6aa968b489c8a48c04b975e22295f13148d58580"),
    "kernel/uvm/conftest.sh": (
        "e861e57b915367ef0fe954c85bffc9169e171ed2322966111fcc88a00cb3e5b5",
        "7ed46fee0090cf30809aa334efa58f8c182d2944e945313e5eaf65dcccec52f7"),
    "kernel/nv.c": (
        "e595249dd3057a99fa215385bcc8612133a95d71892509b7c44fb6bf5c68237c",
        "b8da8489d0a4b6301114902fa40626f7c9a9bfeddb7114dab50672e3c2125097"),
    "kernel/nv-frontend.c": (
        "83d649b4586f766fee2e5cfb00c33b6ed3073e7148b45ed60c089efa494e1b52",
        "4e3fa62a36c8b080f41a65bf07e62ef84ab6b4f8f486991d0c93f749fa13b0d9"),
    "kernel/os-interface.c": (
        "704caccd0ba061f7d147a4b8cedb4dcd81b892a610c1eb57ef4333e200f62f8e",
        "850ad88308f2b8dbc077bb4d6fbf621c07b6c445d28bd2426bfcf8b3a7896b1e"),
    "kernel/nv-mmap.c": (
        "d7de4775909399c416a1f63f3c14aeb039d31343dcf9afe5e9a90a47a04c854c",
        "2d40f815fa5a7da1a709a0695615af8b1bd3b387eb1a16a461695aba35cb5c2a"),
    "kernel/nv-acpi.c": (
        "103ada7c6dbd498a60f736a6f6ceb52b196011c441afe31623fd72ebecfb9b80",
        "10cd7cd4a3f3e04541e5a01ba6710bd596d1bd697e9abcab64d89b46423952ad"),
}

CFLAGS_ADD = ("-fms-extensions -include $SOURCES/include/linux/compiler-version.h "
              "-include $SOURCES/include/linux/kconfig.h -include $SOURCES/include/linux/compiler_types.h ")
CFLAGS_NOTE = "    # oldcard: kernel 7.0 needs -fms-extensions and the Kbuild forced includes\n"
NO_SCREEN_INFO = "oldcard: no screen_info export to modules on kernel 7.0"

# (file, anchor, find, replace, expected count). With an anchor, only the text from the anchor to the next
# "#endif" is searched. Every count must match exactly, or nothing is written.
EDITS = [
    # Kernel 7.0 headers need -fms-extensions and the forced includes Kbuild normally adds, or every conftest
    # probe fails and the driver picks the wrong code paths.
    ("kernel/conftest.sh", None,
     '    BASE_CFLAGS="-I${SCRIPTDIR} -std=gnu17 ',
     CFLAGS_NOTE + '    BASE_CFLAGS="-I${SCRIPTDIR} -std=gnu17 ' + CFLAGS_ADD, 1),
    ("kernel/uvm/conftest.sh", None,
     '    BASE_CFLAGS="-std=gnu17 ',
     CFLAGS_NOTE + '    BASE_CFLAGS="-std=gnu17 ' + CFLAGS_ADD, 1),
    # screen_info is no longer exported to modules: skip the primary-VGA fbdev check ...
    ("kernel/nv.c", None,
     "        if (nv->primary_vga && (screen_info.orig_video_isVGA != 0x01))\n",
     f"        /* {NO_SCREEN_INFO}; skip the fbdev check */\n        if (0)\n", 1),
    # ... and report the EFI framebuffer query as not supported.
    ("kernel/os-interface.c", "RM_STATUS NV_API_CALL os_get_efi_screen_info(",
     "#if !defined(NV_VMWARE) && (defined(NVCPU_X86) || defined(NVCPU_X86_64))\n",
     f"/* {NO_SCREEN_INFO}; report not supported */\n#if 0\n", 1),
    # in_irq() was removed; in_hardirq() is the same test.
    ("kernel/os-interface.c", None, "in_irq()", "in_hardirq()", 3),
    # AUR 0010 relabels the module "GPL"; we keep NVIDIA's own license tag and use no GPL-only symbols.
    ("kernel/nv-frontend.c", None,
     'MODULE_LICENSE("GPL");\n',
     'MODULE_LICENSE("NVIDIA");  /* oldcard: keep NVIDIA s own license tag */\n', 1),
    # vm_flags_clear() calls a GPL-only helper on 6.15+; AUR 0019 provides nv_vm_flags_clear() for a VMA that
    # is still being set up.
    ("kernel/nv-mmap.c", None,
     "            vm_flags_clear(vma, VM_WRITE);\n            vm_flags_clear(vma, VM_MAYWRITE);\n",
     "            /* oldcard: vm_flags_clear calls GPL-only __vma_start_write on 6.15+; the VMA is being set up */\n"
     "            nv_vm_flags_clear(vma, VM_WRITE);\n            nv_vm_flags_clear(vma, VM_MAYWRITE);\n", 1),
    # acpi_fetch_acpi_dev() is GPL-only. The NVIF methods it serves are laptop hotkey/display events, unused on
    # desktop boards: behave as if no ACPI device was found, and skip the matching uninstall.
    ("kernel/nv-acpi.c", None,
     "            device = acpi_fetch_acpi_dev(nvif_parent_gpu_handle);\n",
     "            /* oldcard: acpi_fetch_acpi_dev is GPL-only; the NVIF (laptop hotkey/display) methods are not\n"
     "               used on desktop boards, so behave as if no ACPI device was found. */\n"
     "            device = NULL;\n", 1),
    ("kernel/nv-acpi.c", None,
     "\n    device = acpi_fetch_acpi_dev(nvif_parent_gpu_handle);\n",
     "\n    device = NULL;  /* oldcard: see nv_acpi_methods_init; no notifier was installed */\n", 1),
    ("kernel/nv-acpi.c", None,
     "\n    nv_uninstall_notifier(device, nv_acpi_event);\n",
     "\n    if (device)\n        nv_uninstall_notifier(device, nv_acpi_event);\n", 1),
]


def sha(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def main() -> int:
    if len(sys.argv) != 2:
        print(__doc__.strip().splitlines()[-1].strip(), file=sys.stderr)
        return 2
    root = Path(sys.argv[1])
    text = {}
    for rel, (before, after) in FILES.items():
        data = (root / rel).read_bytes()
        h = sha(data)
        if h == after:
            print(f"apply-edits: {rel} is already edited; refusing to run twice", file=sys.stderr)
            return 1
        if h != before:
            print(f"apply-edits: {rel} is not 340.108 + AUR 0001-0019 (sha256 {h})", file=sys.stderr)
            return 1
        text[rel] = data.decode("latin-1")
    for rel, anchor, find, repl, count in EDITS:
        s = text[rel]
        start, end = 0, len(s)
        if anchor is not None:
            if s.count(anchor) != 1:
                print(f"apply-edits: {rel}: anchor not found once", file=sys.stderr)
                return 1
            start = s.index(anchor)
            end = s.index("#endif", start)
        n = s.count(find, start, end)
        if n != count:
            print(f"apply-edits: {rel}: expected {count} match(es) for {find.strip()[:40]!r}, found {n}",
                  file=sys.stderr)
            return 1
        text[rel] = s[:start] + s[start:end].replace(find, repl) + s[end:]
    for rel, (_, after) in FILES.items():
        h = sha(text[rel].encode("latin-1"))
        if h != after:
            print(f"apply-edits: {rel}: result does not match the tested tree (sha256 {h}); nothing written",
                  file=sys.stderr)
            return 1
    for rel in FILES:
        (root / rel).write_bytes(text[rel].encode("latin-1"))
    print(f"apply-edits: {len(EDITS)} edits in {len(FILES)} files, all hashes match")
    return 0


if __name__ == "__main__":
    sys.exit(main())
