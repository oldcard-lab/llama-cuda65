#!/bin/bash
# Load the modules build-module.sh made, by hand, for a first test. Nothing is installed to load at boot: a reboot
# comes back without them. NVIDIA's user-space libraries and nvidia-smi are copied from YOUR extracted NVIDIA
# package (the build directory) to /opt/nvidia-340, outside the system library path. Needs root.
#   sudo driver/load-test.sh <build dir from build-module.sh>
set -euo pipefail
D=${1:?build directory from build-module.sh}
OPT=${OPT:-/opt/nvidia-340}
[ -f "$D/kernel/nvidia.ko" ] || { echo "load-test: $D/kernel/nvidia.ko missing"; exit 1; }

if [ ! -x "$OPT/bin/nvidia-smi" ]; then
  mkdir -p "$OPT/lib" "$OPT/bin"
  for l in libcuda.so.340.108 libnvidia-ml.so.340.108 libnvidia-opencl.so.340.108 libOpenCL.so.1.0.0 \
           libnvidia-compiler.so.340.108; do
    [ -f "$D/$l" ] && install -m 0755 "$D/$l" "$OPT/lib/"
  done
  ln -sfn libcuda.so.340.108 "$OPT/lib/libcuda.so.1"; ln -sfn libcuda.so.1 "$OPT/lib/libcuda.so"
  ln -sfn libnvidia-ml.so.340.108 "$OPT/lib/libnvidia-ml.so.1"
  install -m 0755 "$D/nvidia-smi" "$OPT/bin/"
fi

# nouveau must not own an NVIDIA GPU (blacklist it and reboot if it does).
for dev in /sys/bus/pci/drivers/nouveau/0000:*; do
  [ -e "$dev" ] && { echo "load-test: nouveau is bound to ${dev##*/}; blacklist nouveau and reboot first"; exit 1; }
done
[ -d /sys/module/nouveau ] && modprobe -r nouveau
[ -d /sys/module/nvidia ] || insmod "$D/kernel/nvidia.ko"
[ -d /sys/module/nvidia_uvm ] || insmod "$D/kernel/uvm/nvidia-uvm.ko"
lsmod | grep -E '^nvidia'

# Device nodes (normally made by nvidia-modprobe, which this package does not install).
[ -e /dev/nvidiactl ] || mknod -m 666 /dev/nvidiactl c 195 255
[ -e /dev/nvidia0 ] || mknod -m 666 /dev/nvidia0 c 195 0
uvm_major=$(awk '$2 == "nvidia-uvm" {print $1}' /proc/devices)
[ -n "$uvm_major" ] && [ ! -e /dev/nvidia-uvm ] && mknod -m 666 /dev/nvidia-uvm c "$uvm_major" 0
LD_LIBRARY_PATH=$OPT/lib timeout 60 "$OPT/bin/nvidia-smi" -L || echo "load-test: nvidia-smi rc=$?"
dmesg | grep -i -E 'nvrm|nvidia' | tail -5
echo "load-test: for llama.cpp, export LD_LIBRARY_PATH=$OPT/lib and GLIBC_TUNABLES=glibc.rtld.execstack=2"
