#!/bin/bash
# Build the NVIDIA 340.108 kernel modules (nvidia.ko, nvidia-uvm.ko) for a current kernel, from NVIDIA's own
# package plus pinned community patches plus our edits. Builds only: nothing is installed or loaded.
#
#   driver/fetch-sources.sh            # once; then download NVIDIA's package as it tells you
#   OUT=work/nv340 driver/build-module.sh
#
# SRC (default work/driver-sources) holds the NVIDIA package and the two git checkouts fetch-sources.sh makes.
# KVER defaults to the running kernel; its headers must be installed (/lib/modules/$KVER/build).
# Order: extract -> AUR nvidia-340xx 0001-0019 -> apply-edits.py -> CVE-2022-34670 (2) + CVE-2022-34674 (1).
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=${SRC:-work/driver-sources}; OUT=${OUT:?set OUT to a new build directory}; KVER=${KVER:-$(uname -r)}
JOBS=${JOBS:-2}
RUN=$SRC/NVIDIA-Linux-x86_64-340.108-no-compat32.run
B2=6538bbec53b10f8d20977f9b462052625742e9709ef06e24cf2e55de5d0c55f1620a4bb21396cfd89ebc54c32f921ea17e3e47eaa95abcbc24ecbd144fb89028
[ -f "$RUN" ] || { echo "build-module: $RUN missing; run driver/fetch-sources.sh"; exit 1; }
echo "$B2  $RUN" | b2sum -c --quiet -
[ "$(git -C "$SRC/aur-nvidia-340xx" rev-parse HEAD)" = 09154c494dbaa6368bf85c24d1d07956a4bf789a ]
[ "$(git -C "$SRC/nvidia-340xx-utils" rev-parse HEAD)" = 84fd18db3e0be27b8a7f873fff2c8bee957037d4 ]
[ -d "/lib/modules/$KVER/build" ] || { echo "build-module: no kernel headers for $KVER"; exit 1; }
[ -e "$OUT" ] && { echo "build-module: $OUT exists; use a new build directory"; exit 1; }
SRC=$(cd "$SRC" && pwd)

sh "$RUN" --extract-only --target "$OUT" > /dev/null
OUT=$(cd "$OUT" && pwd)
cd "$OUT"
for p in "$SRC"/aur-nvidia-340xx/00*.patch; do patch -s -Np1 --no-backup-if-mismatch -i "$p"; done
python3 "$HERE/apply-edits.py" "$OUT"
cd kernel
for p in cve-2022-34670-nv-h-IS-OFFSET cve-2022-34670-nv-c-usage-count-overflow cve-2022-34674-vma-size; do
  patch -s -Np1 --no-backup-if-mismatch -i "$SRC/nvidia-340xx-utils/$p.patch"
done

check_log() {  # log: fail on build errors and on any use of a GPL-only kernel symbol
  if grep -E '^ERROR|GPL-only|GPL-incompatible' "$1"; then echo "build-module: see $1"; exit 1; fi
}
make SYSSRC="/lib/modules/$KVER/build" module -j"$JOBS" > "$OUT/build.txt" 2>&1 || {
  grep -E 'error|ERROR' "$OUT/build.txt" | head -20; exit 1; }
check_log "$OUT/build.txt"
( cd uvm && make SYSSRC="/lib/modules/$KVER/build" -j"$JOBS" > "$OUT/uvm-build.txt" 2>&1 ) || {
  grep -E 'error|ERROR' "$OUT/uvm-build.txt" | head -20; exit 1; }
check_log "$OUT/uvm-build.txt"

# The license tags NVIDIA's 340.108 source gives each module (AUR 0010 relabels nvidia.ko; apply-edits.py undoes it).
for pair in "kernel/nvidia.ko NVIDIA" "kernel/uvm/nvidia-uvm.ko MIT"; do
  set -- $pair; ko=$OUT/$1
  lic=$(modinfo -F license "$ko")
  [ "$lic" = "$2" ] || { echo "build-module: $ko license is '$lic', expected $2"; exit 1; }
  echo "$ko: $(modinfo -F version "$ko"), license $lic, $(modinfo -F vermagic "$ko")"
done
echo "build-module: OK. Load with: sudo driver/load-test.sh $OUT"
