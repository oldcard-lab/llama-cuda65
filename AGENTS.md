# llama-cuda65 repository guidance

This repository contains a public llama.cpp patch series that adds the ggml-tesla backend for NVIDIA GPUs of compute
capability 1.x (G80/G9x) with the CUDA 6.5 toolkit and the NVIDIA 340 driver.

## Public-content rule

Only write content suitable for publication. Do not include host names, user paths, private tracker details, IP
addresses, credentials, or private benchmark results. Use generic paths such as `/opt/cuda65` and `./work`. Use
American English, plain wording, and short sentences.

## Patch series

`patches/` contains three patches on llama.cpp v1.0.0 and `patches/MANIFEST.json` (patch hashes and the expected
tree). Regenerate them from the reviewed development branch; do not hand-edit patches.

Before each commit, run:

```bash
python3 scripts/check_series.py
bash scripts/scan-private.sh
```

The public repository is published through a gated release. Do not publish directly.
