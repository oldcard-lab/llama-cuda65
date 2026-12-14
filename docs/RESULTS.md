# Results

Measured on a GeForce 9600 GT (G94, 512 MB, 8 SMs, compute capability 1.1) with the NVIDIA 340.108 driver, in an
AMD Phenom II X4 desktop (CPU comparisons use 4 threads on that CPU). Throughput is from `llama-bench` unless stated;
"pp" is prompt processing, "tg" token generation (decode), both in tokens per second. Each change below was gated by
`test-backend-ops` (every supported op against the CPU) and batch and single-token (`-ub 1`) perplexity on five
models, which stayed identical to the previous build unless noted.

## Correctness reference

The card's perplexity matches the production CUDA backend on newer GPUs (LFM2.5-350M Q4_K_M: 103.58 vs 103.60). The
CPU backend is not a valid reference for every model: on LFM2.5 it scores 9-23% higher than both GPU backends. Where
card and CPU greedy text drift apart, perplexity was compared: gemma-3-270m card 40.60 vs CPU 40.99, Qwen2.5-1.5B
3-bit 4.50 vs 4.55, Qwen3-1.7B 3-bit 9.48 vs 9.58 (6 chunks, context 256).

## Workloads

| Workload | Card | Phenom II CPU | Notes |
|---|---|---|---|
| bge-small-en-v1.5 Q8_0 embeddings, 64 sentences | 2.62 s | 3.23 s | cosine vs CPU >= 0.9998 |
| embeddinggemma-300M Q8_0, 64 sentences | 12.33 s | 14.90 s | cosine >= 0.9995 |
| bge-reranker-v2-m3 Q8_0, 5 documents | 2.86 s | 3.53 s | same order |
| LFM2.5-VL-450M, chart image | 7.8 s | 13.2 s | projector on the CPU |
| whisper.cpp small.en q8_0, 11 s clip | 13.9 s | 27.8 s | WER 0 on both |
| whisper.cpp base.en q8_0 | 4.8-5.2 s | 7.9 s | WER 0 |
| FunctionGemma-270M / granite-4.0-350m tool calls | proper `tool_calls` | | `--jinja` |

## Models (largest offload that fits 512 MB at context 256; pp64 / tg32)

| Model | Layers on card | Card | CPU |
|---|---|---|---|
| gemma-3-270m-it Q4_K_M | all | 109.2 / 15.0 | 19.3 / 11.8 |
| qwen2.5-0.5b-instruct Q4_K_M (imatrix, Q5_0 inside) | all | 43.0 / 11.4 | 5.5 / 4.5 |
| Qwen3-0.6B Q5_K_M | 20 of 29 | 13.8 / 7.3 | 5.8 / 4.3 |
| rStar-Coder-Qwen3-0.6B Q8_0 | 16 | 27.0 / 14.4 | 18.5 / 9.9 |
| Qwen3.5-0.8B Q8_0 | 8 | 17.9 / 7.1 | 15.8 / 7.1 |
| MiniCPM5-1B Q8_0 | 9 | 15.4 / 7.6 | 12.5 / 7.3 |
| LFM2.5-1.2B-Instruct Q4_K_M | 9 | 4.6 / 3.9 | 2.7 / 2.3 |
| Llama-3.2-1B-Instruct Q4_K_M | 6 | 3.9 / 3.2 | 2.9 / 2.3 |
| OLMo-2-0425-1B Q4_K_S | 7 | 3.6 / 3.1 | 2.5 / 2.0 |
| granite-4.0-1b Q4_K_M | 10 | 2.3 / 2.0 | 1.9 / 1.6 |
| Qwen2.5-1.5B-Instruct Q3_K_S | 16 | 4.6 / 2.2 | 2.9 / 2.2 |
| Qwen3-1.7B Q3_K_S | 12 | 3.7 / 2.2 | 2.7 / 1.9 |
| LFM3-1.7B Q3_K_M | 12 | 3.5 / 2.2 | 2.3 / 1.8 |
| granite-4.0-h-1b Q3_K_S (hybrid Mamba) | 20 | 4.1 / 1.9 | 2.9 / 2.2 |
| gemma-3-1b-it Q8_0 | does not fit | | 11.9 / 6.2 |

Partly offloaded models stay CPU-bound for decode; the Phenom II's quantized dot products are slow (no SSSE3), which
is why even a few layers on the card help.

## Prompt processing and decode (fully offloaded)

| Model | pp128 | tg | Notes |
|---|---|---|---|
| LFM2.5-350M Q8_0 | 111.7 | ~31 | 128-thread Q8_0 prompt tile |
| LFM2.5-350M Q4_K_M | 93.5 | 37.3 (depth 0), 24.2 at depth 4096 | pp512 at ub512: 97.9 |
| Qwen2.5-0.5B-Instruct Q8_0 | 62.0 | ~13.6 at depth 512 | |
| Qwen3-0.6B Q8_0 | 42.8 | 13.6 | |

## What each kernel change gained

| Change | Effect |
|---|---|
| F32/F16 GEMM for N >= 8 and flash attention at head size 32 | embeddings 20x faster (bge-small 54.1 -> 2.6 s) |
| Q8_0 64x32 register-blocked prompt tile | Q8_0 prompt +26-46%; whisper encode -19% |
| Q4_K / Q6_K 64x32 prompt tiles | Q4_K_M prompt +22% |
| Q5_0, Q5_K, Q3_K on the card (before: CPU) | imatrix Q4_K_M 0.5B prompt 6.4 -> 43; 3-bit 1.5-1.7B prompt +30-60% |
| Faster Q5_0 / Q5_K decodes | Q5 model decode +13-29% |
| Q8_0 128-thread prompt tile (8 warps per SM, 31 registers) | Q8_0 prompt +18-39%; whisper small.en encode 13.9 -> 12.1 s |
| K-quant weights dequantized once per matmul, then a 128-thread tile | Q6_K prompt GEMM 1.16-1.46x at N >= 128, Q4_K +8-12% at N = 512; LFM2.5 Q4_K_M pp128 +5%, pp512 +8% |
| Coalesced Q4_K staging (2.6x faster staging) | LFM2.5 Q4_K_M vs no staging: ub32 +3.9%, ub128 +6.7%, pp512 +8.8% |
| Coalesced Q6_K staging (2.0x faster staging) | Q6_K prompt GEMM at N = 32: 0.85-0.87x -> 1.05-1.11x vs the unstaged tile |
| Misaligned MUL_MAT operands repaired at dispatch; FA head-64 prompt kernel without local memory | no failures on odd-offset views; results and speed unchanged (whisper ~1% faster) |
| FA head-64 prompt kernel: 16 query rows per block (staging shared by twice the rows) | prompt attention -14%; whisper small.en encode 11.9 -> 11.5 s, transcripts identical |
| Unfused FA prompt path for head size 64 (F32 matrix multiplies + row softmax, sized to free VRAM), from 256 queries | attention -27%; whisper small.en encode 11.4 -> 10.6 s, base.en 3.7 -> 3.4 s; LLM pp512 +3.7% at depth 2048, short prompts unchanged |
| Q8_0 decode: faster kernel also at K = 640 | gemma-3-270m generation 15.5 -> 16.3 tok/s, same text |
| Tiled and split-KV flash-attention decode | LFM2.5 decode at depth 2048 26.2 -> 30.1 |
| In-place ops run where their memory is (backend admission + scheduler rule) | stable-diffusion.cpp and llama-tts run on the card; LLM results unchanged |
| NORM, GROUP_NORM, TANH, RELU, GELU_QUICK, 2-D IM2COL, f16 x f16 matrix multiply, nearest UPSCALE | SDXS-512 image 155 -> 70 s (diffusion 105 -> 25 s); whisper base.en encode 3.5 -> 2.7 s |
| Direct 2-D convolution (implicit GEMM, no im2col buffer; `--conv-direct on`) | SDXS-512 image 70 -> 22 s (decoder 38 -> 5 s); 7x the CPU |
| Speech decoder ops, stride-2 and 1x1 convolutions | Soprano 1.51x -> 1.66x real time; SDXS 22 -> 17 s |
| Depthwise convolution, pooling, SIGMOID, channel-broadcast ADD/MUL, tiled im2col | YOLOX-Nano 105 ms vs CPU 232 ms (Tiny 305 vs 501), same detections |
| CONV_2D through IM2COL + GEMM where that is faster, route chosen per shape | Face detection SCRFD 640 1.50 s vs CPU 2.37 s, ArcFace 492 vs 1018 ms (direct kernels: 2.78 s / 1.57 s); SDXS unchanged |
| 8-bit K cache (`-ctk q8_0`): cache write and flash attention read q8_0 K | Qwen3-0.6B Q8_0 fits 1024 tokens of context instead of 768 (+33%); perplexity unchanged on the card; ~12% slower |
| Float matrix multiplies and the convolution GEMM route on the fast SGEMM tile | f32 GEMM 34 -> 60 GFLOP/s, f16 17 -> 54; YOLOX-S 1036 -> 734 ms, ArcFace 492 -> 351 ms, SDXS card time 14.2 -> 12.6 s per image, Soprano TTS 1.66x -> 2.4x real time, same outputs |
| f16 flash attention without local memory (head 128) | Qwen3-0.6B generation at 256 / 512 tokens of context 10.3 -> 12.8 / 8.7 -> 11.9 t/s (+24% / +36%), same outputs |
| Convolutions with 28/56/88 input channels on the fast SGEMM tile (padded reduction) | SCRFD face detection 1473 -> 1025 ms per image, same outputs |
| Convolution output channels padded to the fast SGEMM tile | SCRFD face detection 1025 -> 857 ms per image (1473 ms before p108), same outputs |
| Large max-pool windows from shared memory | YOLOX-S detection 734 -> 702 ms per frame, same outputs |
| Convolution positions padded to the SGEMM tile when it pays | ArcFace face recognition 351 -> 333 ms per face, same outputs |
| SSE2 Q8_0 dot for host CPUs without SSSE3 (ggml-cpu) | Qwen generation +1.6-3.5% (output projection on the CPU), same text |
| Row copy for f32 copies with contiguous rows (attention head permutes) | SDXS sample 8.87 -> 8.69 s, same image |

## What did not work (kept for reference)

- In-budget flash-attention prompt kernels that spilled 64-128 B to local memory: whisper encode 65% slower.
- Three Q3_K decode rewrites: one wrong, one correct but with uncoalesced loads (0.89x), one with local memory.
- The 128-thread prompt tile for Q4_K: correct but 0.67x; Q4_K dequantization needs the reuse of 32 outputs per thread.
- More than two split-KV partitions next to the expanded Q6_K output projection: the projection slows 1.44x.

On sm_1x the rules that mattered: 0 B local memory, coalesced half-warp loads, and enough warps per SM to hide the
400-600 cycle memory latency.
