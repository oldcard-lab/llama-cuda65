# llama-cuda65: llama.cpp on the GeForce 9600 GT (compute capability 1.1)

A patch series for [llama.cpp](https://github.com/ggml-org/llama.cpp) v1.0.0 that adds **ggml-tesla**, a ggml backend
for G80/G9x-class NVIDIA GPUs (compute capability 1.0/1.1), which current CUDA no longer supports. Developed and
measured on a **GeForce 9600 GT with 512 MB** in an AMD Phenom II X4 desktop, with the NVIDIA 340.108 legacy driver and
the CUDA 6.5 toolkit (the last one that compiles for sm_1x).

The kernels are written for this hardware: decode kernels tuned per weight type, register-blocked prompt GEMMs,
flash attention for head sizes 32/64/128, and no local memory in any hot kernel (on sm_1x local memory is uncached
DRAM). Every result that the patches change is checked against the unchanged path: perplexity is identical and the
standalone kernel harnesses compare bit for bit where the arithmetic order is kept.

## What runs on the card

| Workload | Status | Example (card vs the Phenom II CPU) |
|---|---|---|
| Chat / completion | works | LFM2.5-350M Q8_0 prompt 111.7 tokens/s (pp128); Q4_K_M decode ~37 tokens/s |
| Embeddings | works | bge-small, 64 sentences: 2.6 s vs 3.2 s |
| Reranking | works | bge-reranker-v2-m3: same order as the CPU, 1.23x faster |
| Tool calls | works | FunctionGemma (with the included parser) and granite-4.0-350m |
| Vision | works | LFM2.5-VL-450M with the projector on the CPU: 7.8 s vs 13.2 s |
| Speech (whisper.cpp) | works | small.en q8_0: 12.4 s vs 27.6 s on an 11 s clip, WER 0 |

Weight types with card kernels: F32, F16, Q4_0, Q5_0, Q8_0, Q3_K, Q4_K, Q5_K, Q6_K. Other types run their matrix
products on the CPU. 512 MB holds 0.5B-class models whole and 1-1.7B models partly; see
[docs/USAGE.md](docs/USAGE.md) for commands and a table of what fits.

## Build

1. A Linux system where the NVIDIA 340.108 driver loads. It builds unmodified only against older kernels; [driver/](driver/README.md)
   rebuilds it for a current kernel from NVIDIA's own package (tested on kernel 7.0).
2. The CUDA 6.5 toolkit in an Ubuntu 14.04 chroot: [scripts/setup-cuda65.sh](scripts/setup-cuda65.sh) (you download
   NVIDIA's runfile yourself).
3. `scripts/build.sh` clones llama.cpp v1.0.0, applies [patches/](patches/), checks the resulting tree against
   [patches/MANIFEST.json](patches/MANIFEST.json), compiles the kernels to PTX with nvcc 6.5 and builds llama.cpp
   with `-DGGML_TESLA=ON`.

[docs/SETUP.md](docs/SETUP.md) has the details; [scripts/check_series.py](scripts/check_series.py) verifies the series.

## Layout

| Path | What |
|---|---|
| `patches/` | three patches on llama.cpp v1.0.0: the backend, test cases, a FunctionGemma tool-call parser |
| `docs/RESULTS.md` | measurements and what each change gained |
| `docs/USAGE.md` | flags per workload, environment switches |
| `docs/SETUP.md` | driver, toolkit and build |
| `driver/` | rebuild the NVIDIA 340.108 kernel module for a current kernel (no NVIDIA files included) |
| `scripts/` | toolkit setup, build, series check |

## License

MIT (see [LICENSE](LICENSE) and [NOTICE](NOTICE)). No NVIDIA software and no model weights are included.
