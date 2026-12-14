# Using the 9600 GT backend

How to run each workload that works on the GeForce 9600 GT (512 MB, sm_11, NVIDIA 340) with the ggml-tesla backend,
with the flags that were measured to work. Measurements are in [RESULTS.md](RESULTS.md).

## Environment

Every process needs the 340 driver libraries and the old-glibc execstack tunable:

```sh
export LD_LIBRARY_PATH=/path/to/nvidia-340/lib:<build>/bin
export GLIBC_TUNABLES=glibc.rtld.execstack=2
```

Select the card with `-dev TESLA0` and offload with `-ngl`. The card has 512 MB: a model plus its KV cache and compute
buffers must fit, so 0.5B-class models fit whole, 1-1.7B models only partly (see the table below).

## Chat and completion (llama-server / llama-completion)

```sh
llama-server -m model.gguf -ngl 99 -dev TESLA0 -fa on -t 4 -c 2048
```

- Use `-fa on`: flash attention runs on the card for head sizes 32, 64 and 128.
- Weight types on the card: F32, F16, Q4_0, Q5_0, Q8_0, Q3_K, Q4_K, Q5_K, Q6_K. Other types (Q4_1, Q5_1, Q2_K, IQ*) run
  their matmuls on the CPU.
- Large-vocabulary models (Llama-3.2, OLMo-2, Qwen3.5) need `-b 64 -ub 64` or the compute buffer does not fit.
- Layers that fit 512 MB at `-c 256` (pp64 / tg32 tokens per second, card vs CPU):

| Model | `-ngl` | card | CPU |
|---|---|---|---|
| LFM2.5-350M Q4_K_M | 99 | (pp128 87.6, tg ~37) | |
| gemma-3-270m-it Q4_K_M | 99 | 109.2 / 15.0 | 19.3 / 11.8 |
| qwen2.5-0.5b-instruct Q4_K_M (imatrix) | 99 | 43.0 / 11.4 | 5.5 / 4.5 |
| Qwen3-0.6B Q5_K_M | 20 | 13.8 / 7.3 | 5.8 / 4.3 |
| rStar-Coder-Qwen3-0.6B Q8_0 | 16 | 27.0 / 14.4 | 18.5 / 9.9 |
| Qwen3.5-0.8B Q8_0 | 8 | 17.9 / 7.1 | 15.8 / 7.1 |
| MiniCPM5-1B Q8_0 | 9 | 15.4 / 7.6 | 12.5 / 7.3 |
| LFM2.5-1.2B Q4_K_M | 9 | 4.6 / 3.9 | 2.7 / 2.3 |
| Llama-3.2-1B Q4_K_M | 6 | 3.9 / 3.2 | 2.9 / 2.3 |
| Qwen2.5-1.5B Q3_K_S-hq4 | 16 | 4.6 / 2.2 | 2.9 / 2.2 |
| Qwen3-1.7B Q3_K_S-hq4 | 12 | 3.7 / 2.2 | 2.7 / 1.9 |
| gemma-3-1b-it Q8_0 | does not fit | | 11.9 / 6.2 |

### Models that fit only partly: keep the output projection on the CPU

The output projection (embedding size x vocabulary) is the largest single tensor, and on the card a Q6_K one is
stored expanded for speed (about 280 MB for Llama-3.2-1B). Keeping it and the token embeddings on the CPU frees room
for many more layers, which is worth far more than running the projection on the card. For Q4_K_M / Q4_K_S models
that do not fit whole, add (llama-server, llama-completion, llama-cli; `llama-bench` separates overrides with `;`):

```sh
-ot "token_embd.weight=CPU,output.weight=CPU"
```

For the most layers also set `GGML_TESLA_Q6K_LAYOUT=packed` (the compact Q6_K layout: slightly slower per call, but
more layers fit). Then raise `-ngl` to the highest value that loads. Measured on p95 (2026-12-11), generation
tokens per second at 1024 tokens of context (`llama-bench -b 64 -ub 64 -p 0 -n 32 -d 1024`), highest `-ngl` that fits:

| Model | default | output on CPU | output on CPU + packed |
|---|---|---|---|
| Llama-3.2-1B Q4_K_M | 2.25 (ngl 5) | 3.29 (12) | **3.75 (14), +67%** |
| granite-4.0-1b Q4_K_M | 1.41 (10) | 1.67 (22) | **1.74 (24), +23%** |
| LFM2.5-1.2B Q4_K_M | 3.58 (9) | 4.19 (12) | **4.20 (12), +17%** |
| TinyLlama-1.1B Q4_K_M | 3.61 (14) | 4.06 (18) | **4.47 (20), +24%** |
| OLMo-2-1B Q4_K_S | 2.31 (6) | **2.95 (11), +28%** | 2.95 (11) |
| Qwen3-0.6B Q5_K_M | 4.03 (18) | **4.58 (99), +14%** | 4.29 (99) |

Do **not** use it for the 3-bit `hq4` models: their extra layers are slow Q3_K work and generation gets slower
(Qwen3-1.7B 2.20 -> 1.59, granite-4.0-h-1b 1.86 -> 1.67 tokens per second at short context). Models that already fit
whole gain nothing. Checked with `llama-completion -c 2048 -b 64 -ub 64` (2026-12-11): Llama-3.2-1B 2.98 -> 4.52
tokens per second with the same greedy text as the default and as the CPU; TinyLlama 4.75 -> 5.61.

**Longer context: `-ctk q8_0`** (K cache in 8 bits, V stays f16; measured with `-fa on`, also runs with `-fa off`)
fits about a third more context for models that fill the card (Qwen3-0.6B Q8_0 at `-b/-ub 64`: 768 -> 1024 tokens) at no measurable accuracy
cost on the card (perplexity +0.07% Qwen3, -0.4% LFM2.5) and ~12% less speed. Other quantized cache types (`-ctk q4_0`,
`-ctv q8_0`) are not supported on the card and stop at load; leave them unset.

## Embeddings

```sh
llama-embedding -m bge-small-en-v1.5-q8_0.gguf -ngl 99 -dev TESLA0 -t 4 -f sentences.txt \
    --embd-separator $'\n' --embd-normalize 2 --embd-output-format json
```

64 sentences in one batch: bge-small 2.6 s (CPU 3.2 s), embeddinggemma-300M 12.3 s (CPU 14.9 s); cosine vs CPU >= 0.9995.

## Reranking

```sh
llama-server -m bge-reranker-v2-m3-Q8_0.gguf -ngl 99 -dev TESLA0 -t 4 --reranking --pooling rank
```

Same order as the CPU, 1.23x faster. Classifier-style models use the same `--pooling rank` head.

## Tool calls

```sh
llama-server -m functiongemma-270m-it-Q8_0.gguf -ngl 99 -dev TESLA0 -t 4 -fa off -c 2048 -ub 128 --jinja
llama-server -m granite-4.0-350m-Q8_0.gguf      -ngl 99 -dev TESLA0 -t 4 -c 2048 --jinja
```

FunctionGemma needs the included parser (patch 0003; upstream has none) and does function calls only. granite needs flash
attention on (the default) to fit `-c 2048`.

## Vision (LFM2.5-VL-450M)

```sh
llama-mtmd-cli -m LFM2.5-VL-450M-Q8_0.gguf --mmproj mmproj-LFM2.5-VL-450m-Q8_0.gguf -ngl 99 -dev TESLA0 -t 4 \
    --no-mmproj-offload -c 1024 -ub 256 --image-max-tokens 256 --image chart.png -p "..."
```

The projector's 100 MB buffer does not fit next to the model at the default context: keep the projector on the CPU
(`--no-mmproj-offload`) and use `-c 1024 -ub 256`. 7.8 s vs CPU 13.2 s on the test chart.

**Documents with numbers:** LFM2.5-VL drops digits on a dense page (CER 0.022: wrong serial and model numbers,
$36.25 for $236.25). On the same page (`--image-max-tokens 512`, projector on the CPU, `-c 1536 -ub 256`)
VisionPsy2-490M Q4_K_M reads it with CER 0.002 in 110 s (CPU 138 s); LightOnOCR-2-1B and HunyuanOCR (Q4_K_M) read it
exactly but take 230 s and 523 s, and GLM-OCR in 204 s, most of it their image encoders on the CPU. Use VisionPsy2-490M for text with
numbers, LFM2.5-VL for quick descriptions. VisionPsy2-490M's 114 MB projector also fits on the card with the model
fully offloaded at `-c 1536 -ub 256` (drop `--no-mmproj-offload`): image encoding 28 s -> 11 s, the page 115 -> 92 s,
same text.

## Whisper

Build whisper.cpp v1.9.5 with `WHISPER_USE_SYSTEM_GGML=ON` against this ggml (install the llama.cpp build with
`cmake --install` and pass `-Dggml_DIR=<prefix>/lib/cmake/ggml`), then run
with the llama build's `bin` on `LD_LIBRARY_PATH`:

```sh
whisper-cli -m ggml-small.en-q8_0.bin -f clip.wav -t 4 -bs 1 -bo 1
```

small.en q8_0: 15.6 s vs CPU 27.8 s on the 11 s JFK clip (WER 0); base.en 5.2 s vs 7.9 s. The first run after a new build
is slower in total time (cold start).

## Speech generation (llama-tts, Soprano-1.1-80M)

`llama-tts` takes a backbone and an `-mm` decoder. Soprano-1.1-80M (ggml-org GGUFs, Apache-2.0, English) fits easily:

```sh
llama-tts -m Soprano-1.1-80M-Q8_0.gguf -mm mmproj-Soprano-1.1-80M-F16.gguf -ngl 99 -dev TESLA0 -t 4 --temp 0 \
    -p "Text to speak." -o out.wav
```

6.9 s of audio in 2.8 s on the card (2.4x real time; 4.1 s before p106) vs 12.3 s on a Phenom II X4 CPU (0.6x).

## Image generation (stable-diffusion.cpp, SDXS-512)

Build stable-diffusion.cpp in upstream-ggml mode (`SD_USE_SYSTEM_GGML=ON`, `SD_USE_UPSTREAM_GGML=ON`) against a second
build of this ggml configured with `-DGGML_MAX_NAME=160` (stable-diffusion.cpp requires it, and it changes the ggml ABI,
so llama.cpp keeps its own libraries). Then:

```sh
sd-cli -m sdxs-512-tinySDdistilled_Q8_0.gguf -p "a red vintage car on a cobblestone street" \
    --cfg-scale 1.0 --steps 1 -W 512 -H 512 --sampling-method euler_a -t 4 --backend TESLA0 \
    --conv-direct on -o out.png
```

Add `--backend te=cpu,diffusion=TESLA0,vae=TESLA0`: the small text encoder is faster on the CPU, which brings
the image to about 17 s.

SDXS-512 (one step): about 22 s per 512x512 image vs 155 s on the CPU. Pass `--conv-direct on`: the card runs
convolutions directly (no im2col buffer), and stable-diffusion.cpp's `auto` only measures that on Vulkan, so it would
pick the im2col path (66 s). SD-Turbo and larger models do not fit 512 MB.

Pass `--flash-attn off` on this card: with `auto`, stable-diffusion.cpp first times flash attention on test shapes,
runs out of its time budget and switches it off anyway, which costs about 1.5 s per run (same image).

## Object detection (YOLOX via ggml)

A small ggml YOLOX detector (the whole graph on one backend) builds against this
ggml (`g++ ... -lggml -lggml-base`). YOLOX-Nano and YOLOX-Tiny (f32 GGUF), 416x416:

```sh
yolox-ggml -m yolox_nano-f32.gguf -i image.jpg -d gpu -b 1
```

Nano 105 ms per frame on the card (9.5 fps) vs 232 ms on the CPU; Tiny 305 vs 501 ms; same detections and scores as
the CPU (raw outputs within 1e-4). YOLOX-S (640x640, official 0.1.1rc0 export) runs 734 ms (p106; 1036 before) vs 1751 ms on
the CPU with the same detections. Needs CONV_2D_DW, POOL_2D, SIGMOID and the channel-broadcast ADD (p103); with an
older build the graph fails on an unsupported op and the program prints garbage.

## Face detection and recognition (SCRFD + ArcFace via ggml)

A ggml port of InsightFace SCRFD `det_10g` (640x640) and ArcFace `w600k_r50` (112x112) runs on this ggml: SCRFD
1474 ms on the card vs 2367 ms on the CPU, ArcFace 351 vs 1018 ms (p106), outputs within 5e-6 of the CPU and face embeddings
cos 0.9998+ vs onnxruntime end to end. CONV_2D picks per shape between the direct kernels and an internal IM2COL + GEMM
route (p104); with p103 the card was slower than the CPU on these graphs.

## Switches

Each new kernel has an off switch that restores the previous path, for bisecting problems:
`GGML_TESLA_F32_GEMM=0`, `GGML_TESLA_FA_D32=0`, `GGML_TESLA_Q8_GEMM_BIG=0`, `GGML_TESLA_KQ_GEMM_BIG=0`,
`GGML_TESLA_Q5_0=0`, `GGML_TESLA_Q5_K=0`, `GGML_TESLA_Q3_K=0`, `GGML_TESLA_Q5_DECODE=old`,
`GGML_TESLA_Q5_0_DECODE=old`, `GGML_TESLA_FA_DECODE=old`, `GGML_TESLA_KQ_STAGE=0`, `GGML_TESLA_Q4K_SIDECAR=1` (opt in).
`GGML_TESLA_KQ_STAGE_MIN_N` (default 32) and `GGML_TESLA_KQ_STAGE_MB` (default 16) tune the K-quant staging;
`GGML_TESLA_KQ_STAGE_PRODUCER=old` selects the previous staging kernels (and a default of 64).
`GGML_TESLA_FA_UNFUSED=0` runs head-64 prompt attention (from 256 queries, or 128 with >= 1024 keys) in one kernel again, and `GGML_TESLA_FA_ROWS16=0` makes that
kernel use 8 query rows per block; `GGML_TESLA_FA_TRACE=1` prints the plan chosen for each unfused attention op.
`GGML_TESLA_Q8_K640=0` restores the previous Q8_0 decode kernel at K = 640.
`GGML_TESLA_CONV2D=gemm` / `=direct` forces one CONV_2D route for every convolution (default: chosen per shape;
direct for under 8 input channels, kernels other than 1x1 and 3x3, stride above 2, dilation, and the RGB output
conv of a large image; with `GGML_TESLA_SGEMM=0` also stride-1 convolutions with output channels a multiple of 64
on 16x16-tiled planes).
`GGML_TESLA_SGEMM=0` keeps float matrix multiplies and the convolution GEMM route on the older GEMM (p105 speed).
`GGML_TESLA_FA16_SHARED=0` keeps the f16 flash-attention kernels that spill to local memory (p106 speed); `=1` also uses
the new ones for head size 64 (default: head 128 only, where they are 24-36% faster at depth).
`GGML_TESLA_CONV_KPAD=0` runs convolutions whose reduction length is not a multiple of 16 on the older GEMM
(p107 speed).
`GGML_TESLA_CONV_OCPAD=0` keeps output channels beyond the last multiple of 32 on the older GEMM (p108 speed).
`GGML_TESLA_POOL=old` uses the previous POOL_2D kernel for large max-pool windows (p109 speed).
`GGML_TESLA_CONV_MPAD=0` keeps convolution position remainders on the older GEMM (p110 speed).
`GGML_TESLA_PROFILE=4` adds a per-launch table (kernel, calls, ms, SGEMM GFLOP/s) after the per-op table.
`GGML_TESLA_COPY_ROWS=0` keeps f32 copies with contiguous rows on the elementwise copy (p112 speed).
`GGML_TESLA_PROFILE=1` prints a per-op timing table at exit.
