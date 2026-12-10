#!/bin/bash
# Fetch the third-party sources build-module.sh needs, at the exact commits we built and tested, into
# ${SRC:-work/driver-sources}. Checks every pin. NVIDIA's driver package itself is NOT downloaded here: get it
# from NVIDIA yourself (you accept NVIDIA's license by doing so), see README.md.
set -euo pipefail
SRC=${SRC:-work/driver-sources}
AUR_URL=https://aur.archlinux.org/nvidia-340xx.git
AUR_COMMIT=09154c494dbaa6368bf85c24d1d07956a4bf789a
UTILS_URL=https://github.com/megvadulthangya/nvidia-340xx-utils.git
UTILS_COMMIT=84fd18db3e0be27b8a7f873fff2c8bee957037d4
mkdir -p "$SRC"

fetch() {  # dir url commit
  [ -d "$SRC/$1/.git" ] || git clone -q "$2" "$SRC/$1"
  git -C "$SRC/$1" checkout -q "$3" || { echo "fetch-sources: commit $3 not found in $2"; exit 1; }
  echo "$1: $(git -C "$SRC/$1" rev-parse HEAD)"
}
fetch aur-nvidia-340xx "$AUR_URL" "$AUR_COMMIT"
fetch nvidia-340xx-utils "$UTILS_URL" "$UTILS_COMMIT"

# The three CVE backports we apply, pinned by content as well (the repository is one person's).
( cd "$SRC/nvidia-340xx-utils" && sha256sum -c - ) <<'EOF'
de1b745cc919c9f6c60c73f453523885f24fd111a976262dde41537e7d8c69ba  cve-2022-34670-nv-h-IS-OFFSET.patch
6775ad7a49e8d9c7a36548cc4ede551f0c6b07bb5f74133a6fbe28b849114a56  cve-2022-34670-nv-c-usage-count-overflow.patch
5522b5f3c5469a0fae8087b80e03b88e77deb0383e8e7cf5a1c0646ac3898da8  cve-2022-34674-vma-size.patch
EOF

RUN=$SRC/NVIDIA-Linux-x86_64-340.108-no-compat32.run
if [ -f "$RUN" ]; then
  echo "NVIDIA package present: $RUN"
else
  cat <<EOF
Now download NVIDIA's driver package yourself and put it at
  $RUN
from NVIDIA's legacy driver archive:
  https://us.download.nvidia.com/XFree86/Linux-x86_64/340.108/NVIDIA-Linux-x86_64-340.108-no-compat32.run
build-module.sh checks its BLAKE2b-512 checksum before using it.
EOF
fi
