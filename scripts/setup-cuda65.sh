#!/bin/bash
# Install the CUDA 6.5.19 toolkit (the last one that targets sm_1x) inside an Ubuntu 14.04 chroot, so nvcc gets the
# gcc 4.8 host compiler it supports, and write the wrapper /usr/local/bin/nvcc65. Toolkit only: no driver, no samples.
#
#   sudo CH=/opt/cuda65/trusty RUN=/path/to/cuda_6.5.19_linux_64.run TMPBASE=/var/tmp ./setup-cuda65.sh
#
# Needs: the chroot (debootstrap --variant=minbase --include=build-essential,gcc-4.8,g++-4.8,perl trusty "$CH"
# http://archive.ubuntu.com/ubuntu) and NVIDIA's runfile, downloaded by you from NVIDIA's CUDA archive under NVIDIA's
# license (md5 74014042f92d3eade43af0da5f65935e). Result: "$CH/usr/local/cuda-6.5" and /usr/local/bin/nvcc65.
set -euo pipefail
CH=${CH:-/opt/cuda65/trusty}
RUN=${RUN:?set RUN to the path of cuda_6.5.19_linux_64.run}
TMPBASE=${TMPBASE:-/var/tmp}
[ "$(id -u)" = 0 ] || { echo "run as root"; exit 1; }
[ -x "$CH/usr/bin/gcc-4.8" ] || { echo "no trusty chroot with gcc-4.8 at $CH"; exit 1; }

if [ ! -x "$CH/usr/local/cuda-6.5/bin/nvcc" ]; then
  echo "74014042f92d3eade43af0da5f65935e  $RUN" | md5sum -c -
  mkdir -p "$TMPBASE"
  T=$(mktemp -d "$TMPBASE/cuda65.XXXX")
  sh "$RUN" -extract="$T" > /dev/null
  TK=$(ls "$T"/cuda-linux64-rel-6.5.*.run)
  # Its Perl installer loads InstallUtils.pm from ".", which Perl 5.26+ no longer searches.
  PERL_USE_UNSAFE_INC=1 sh "$TK" -noprompt -prefix="$CH/usr/local/cuda-6.5" > "$T/toolkit-install.txt" 2>&1 || {
    tail -20 "$T/toolkit-install.txt"; exit 1; }
  echo "toolkit extracted from $(basename "$TK"); temp dir $T"
fi
ln -sfn cuda-6.5 "$CH/usr/local/cuda"
chroot "$CH" gcc --version | head -1

# nvcc runs AS THE CALLING USER (chroot --userspec), so its output files are already theirs; the wrapper never
# changes ownership of anything.
cat > /usr/local/bin/nvcc65 <<EOF
#!/bin/bash
# nvcc 6.5 (sm_1x capable) from the trusty chroot at $CH. The current directory is bind-mounted at the same path
# inside the chroot, so paths under it work. Needs sudo for mount and chroot.
set -euo pipefail
CH=$CH
EOF
cat >> /usr/local/bin/nvcc65 <<'EOF'
D=$(pwd -P)
case "$D" in /|/home|/root|/opt|/var|/usr|"$CH"*) echo "nvcc65: refusing to bind-mount $D; cd to a build directory"; exit 2;; esac
if getent passwd | cut -d: -f6 | grep -qxF "$D"; then
  echo "nvcc65: refusing to bind-mount a home directory ($D); cd to a build directory"; exit 2
fi
U=${SUDO_UID:-$(id -u)}; G=${SUDO_GID:-$(id -g)}
sudo mkdir -p "$CH$D"
mountpoint -q "$CH$D" || sudo mount --bind "$D" "$CH$D"
trap 'sudo umount "$CH$D" 2>/dev/null || true' EXIT
q=(); for a in "$@"; do q+=("$(printf '%q' "$a")"); done
sudo chroot --userspec="$U:$G" "$CH" /bin/bash -c "cd $(printf '%q' "$D") && HOME=/tmp PATH=/usr/local/cuda/bin:\$PATH nvcc ${q[*]}"
EOF
chmod 0755 /usr/local/bin/nvcc65
(cd /tmp && nvcc65 --version | tail -2)
