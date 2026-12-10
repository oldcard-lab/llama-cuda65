# NVIDIA 340.108 driver on a current Linux kernel

The GeForce 9600 GT (and every other compute-capability 1.x GPU) needs the NVIDIA 340.108 legacy driver, which NVIDIA
stopped updating in 2019. It does not build against current kernels. These scripts rebuild it for one: they take
**NVIDIA's own driver package, which you download from NVIDIA**, apply pinned community patches, then our edits.

**This repository contains no NVIDIA files.** `apply-edits.py` holds our replacement text and, to find each place to
edit, the single line or call it replaces (a few one-line fragments of the driver source), the way any patch names its
target. Your use of the NVIDIA driver is governed by NVIDIA's license, which is inside the
package you download (`LICENSE` after extraction); read it. The kernel module keeps NVIDIA's own license tag
(`NVIDIA`) and uses no GPL-only kernel symbols; the build fails if it would.

## What we tested

- Built and loaded on Ubuntu 26.04.1 LTS, kernel `7.0.0-44-generic`, gcc 15.2, with a GeForce 9600 GT 512 MB. Every
  result in `docs/RESULTS.md` ran on this driver.
- Other kernels may need other changes. `build-module.sh` fails rather than guess: on a mismatch, a missing symbol or a
  GPL-only symbol it stops.

## Steps

```sh
driver/fetch-sources.sh                    # pinned git checkouts into work/driver-sources
# download NVIDIA-Linux-x86_64-340.108-no-compat32.run from NVIDIA into work/driver-sources (fetch-sources prints the URL)
OUT=work/nv340 driver/build-module.sh      # builds nvidia.ko and nvidia-uvm.ko for the running kernel; installs nothing
sudo driver/load-test.sh work/nv340        # loads them by hand; a reboot undoes it
```

Install the kernel headers first (`linux-headers-$(uname -r)` on Ubuntu) and blacklist `nouveau`. `KVER=` builds for a
kernel other than the running one. `load-test.sh` copies NVIDIA's user-space libraries from your extracted package
to `/opt/nvidia-340` and makes the device nodes; making the driver load at boot is left to you.

## What goes in, in order

| Step | Source | Pinned by |
|---|---|---|
| NVIDIA 340.108 package (`-no-compat32`) | NVIDIA, downloaded by you | BLAKE2b-512 (the same value as the AUR package) |
| Patches 0001-0019 (kernels 5.7 to 6.15, gcc 14/15) | AUR `nvidia-340xx`, https://aur.archlinux.org/nvidia-340xx.git | commit `09154c494dba` |
| Our edits (`apply-edits.py`, below) | this repository | SHA-256 of each file before and after |
| CVE-2022-34670 (2 patches), CVE-2022-34674 (1) backports | https://github.com/megvadulthangya/nvidia-340xx-utils | commit `84fd18db3e0b` and SHA-256 of each patch |

None of these patches is copied here; `fetch-sources.sh` clones them from their authors. Credit for 0001-0019 and the
CVE backports belongs to their authors.

## Our edits (kernel 7.0)

`apply-edits.py` makes 10 edits in 7 files, and checks every file's hash before and after.

- **conftest flags** (`conftest.sh`, `uvm/conftest.sh`): kernel 7.0 headers need `-fms-extensions` and the forced
  includes Kbuild normally adds; without them every feature probe fails and the driver picks wrong code paths.
- **`in_irq()` to `in_hardirq()`** (`os-interface.c`): the old name was removed; same test.
- **No `screen_info`** (`nv.c`, `os-interface.c`): the kernel no longer exports it to modules. *Behaviour change:* the
  driver skips its check for a firmware framebuffer on the primary VGA device, and reports the EFI framebuffer query
  as not supported. Run the card headless or with a text console.
- **License tag** (`nv-frontend.c`): AUR patch 0010 relabels the module `GPL`, which would let it use GPL-only kernel
  symbols. We put NVIDIA's own tag back, and replace the two GPL-only calls the module would otherwise need:
  - `vm_flags_clear()` (`nv-mmap.c`): uses `nv_vm_flags_clear()` from AUR 0019 on a mapping that is still being set up.
  - `acpi_fetch_acpi_dev()` (`nv-acpi.c`): *behaviour change:* the NVIF ACPI methods (laptop hotkey and display-switch
    events) are disabled. Desktop boards do not use them.

## Known messages

- `WARNING: Flushing system-wide workqueues will be prohibited in near future`, with a call trace through
  `os_flush_work_queue` / `rm_disable_adapter`, each time a program closes the GPU. It is a kernel deprecation
  warning about how the 2019 driver shuts down; the card keeps working. It taints the kernel with `W`.
- `resource sanity check: requesting [mem 0x000c0000-0x000fffff]` / `mapping multiple BARs` when the driver maps the
  legacy VGA ROM area. Harmless.

## Security

340.108 is end-of-life and gets no fixes from NVIDIA. Only the two CVEs named above are backported; NVIDIA's later
security bulletins for other branches were not reviewed against this driver. See `SECURITY.md`.
