# Setup: driver, toolkit, build

## Hardware and driver

The backend needs a compute-capability 1.0/1.1 NVIDIA GPU (tested: GeForce 9600 GT, 512 MB) and the NVIDIA 340.108
Linux driver, the last one that supports these GPUs. It talks to the driver through `libcuda.so.1` (the driver API)
and loads PTX at run time, so the CUDA runtime is not needed at run time.

- The 340 driver builds unmodified only against older kernels. For a current kernel, `driver/` rebuilds it from
  NVIDIA's own package (you download it) plus pinned community patches and our edits; see `driver/README.md`.
- Point the loader at the driver's libraries if they are not in the default path, and allow the driver's executable
  stack on current glibc:

```sh
export LD_LIBRARY_PATH=/path/to/nvidia-340/lib:<build>/bin
export GLIBC_TUNABLES=glibc.rtld.execstack=2
```

- `-dev TESLA0` selects the card in llama.cpp tools.

## CUDA 6.5 toolkit (build machine only)

nvcc 6.5 is used only to compile the kernels to PTX; it can run on any x86-64 Linux machine, not necessarily the one
with the card. It needs gcc 4.8, so [scripts/setup-cuda65.sh](../scripts/setup-cuda65.sh) installs it into an
Ubuntu 14.04 chroot and writes a `nvcc65` wrapper:

```sh
sudo debootstrap --variant=minbase --include=build-essential,gcc-4.8,g++-4.8,perl trusty /opt/cuda65/trusty \
    http://archive.ubuntu.com/ubuntu
sudo CH=/opt/cuda65/trusty RUN=/path/to/cuda_6.5.19_linux_64.run scripts/setup-cuda65.sh
```

Download `cuda_6.5.19_linux_64.run` from NVIDIA's CUDA toolkit archive yourself (the script checks its md5).

## Build

```sh
scripts/build.sh ./work
```

It verifies the series ([check_series.py](../scripts/check_series.py)), clones llama.cpp, checks out v1.0.0
(`b1b770d`), applies the patches, requires the tree recorded in `patches/MANIFEST.json`, runs
`ggml/src/ggml-tesla/build-device.sh` (PTX for sm_11 plus a ptxas resource report) and builds with
`-DGGML_TESLA=ON -DGGML_TESLA_PTX_DIR=...`. Set `CPU_FLAGS` to tune the CPU code for your machine.

## Checking a build on the card

```sh
test-backend-ops test -b TESLA0                  # every supported op against the CPU
ggml/src/ggml-tesla/test/test_mm  <ptx> --c92     # kernel harnesses: CPU reference, bit identity, timing
```

The harnesses are built from `ggml/src/ggml-tesla/test/*.c` with `cc -O2 -I. test/test_mm.c -ldl -lm`.
