# Multimodal Models in the Browser (WebGPU or CPU)

> The record for the **Multimodal** category of
> [`taskTaxonomy.ts`](../../frontend/src/components/layout/taskTaxonomy.ts): which checkpoint each task
> uses, what was measured, and what was cut. The rules to follow when you edit the code are in
> [`modules/multimodal.md`](../modules/multimodal.md).

| Roadmap section | Route | Status |
|---|---|---|
| Image-Text-to-Text (§3.1) | [`/image-text-to-text`](../../frontend/src/routes/image-text-to-text.tsx) | **Shipped**: SmolVLM 256M / 500M, streaming ([#30](https://github.com/bthek1/model_playground/issues/30)) |
| Visual Question Answering (§3.2) | [`/visual-question-answering`](../../frontend/src/routes/visual-question-answering.tsx) | **Shipped**: the same engine, no new download ([#31](https://github.com/bthek1/model_playground/issues/31)) |
| Document Question Answering (§3.3) | none | **Cut**: shipped, then removed for size. 411 MB / 597 MB, one checkpoint ([#32](https://github.com/bthek1/model_playground/issues/32)) |
| Video-Text-to-Text (§3.4) | [`/video-text-to-text`](../../frontend/src/routes/video-text-to-text.tsx) | **Shipped**: SmolVLM2 256M Video, 189 MB, a frame sampler over §3.1 ([#33](https://github.com/bthek1/model_playground/issues/33)) |
| Audio-Text-to-Text (§3.5) | none | **Cut**: two live models, ~800 MB as planned ([#34](https://github.com/bthek1/model_playground/issues/34)) |
| Visual Document Retrieval (§3.6) | none | **Cut**: 953 MB, fp32-only, no `config.json` ([#35](https://github.com/bthek1/model_playground/issues/35)) |
| the four that stay on a server (§3.7) | none | **Done**: documented, with a reason each |

**Three of nine are built, and the category is complete as scoped.** The three share one engine and two
downloads. (The research began as issue [#4](https://github.com/bthek1/model_playground/issues/4).)

### What was cut, and why

| | Download | Why it went |
|---|---|---|
| `/document-question-answering` (§3.3) | **411 MB** WebGPU · **597 MB** WASM | one checkpoint, and no second is possible: the pipeline hardcodes Donut's prompt |
| `/audio-text-to-text` (§3.5) | ~**800 MB** combined, as planned | two models live at once, and it was blocked on NLP ([#5](https://github.com/bthek1/model_playground/issues/5)) |
| `/visual-document-retrieval` (§3.6) | **953.5 MB**, fp32 only | `colSmol-256M-ONNX` has no `config.json`, so no `Auto*` class can load it. The comparison also needs CLIP and Florence-2 live |

A vision-language model (VLM) pays twice: hundreds of image tokens per picture, then autoregressive
generation over them. The usual reference models are 2B to 7B on a 12 GB card, and a tab has perhaps a
tenth of that. SmolVLM at 256M and 500M is small enough and has maintained ONNX exports.

**WebGPU is required here.** Every shipped model is a decoder, and a decoder on WASM takes seconds per
token. Every entry declares `backends: ["webgpu"]`, so `useBackendProbe` disables the row without an
adapter and says why.

**The gate is `shader-f16`, not "has a GPU".** Without that feature the weights load, the page reports
`ready`, and the first operator of every run fails:

```
Non-zero status code returned while running Gather node. Name:'/Gather'
Status Message: shader_helper.cc:401 GenerateSourceCode
  Program Gather requires f16 but the device does not support it.
```

`supportsShaderF16()` in [`model/backend.ts`](../../frontend/src/model/backend.ts) is the probe. Chromium's
SwiftShader, which a runner with no `/dev/dri` gets, lacks the feature.

`just fe-e2e-models` re-checks every shipped id, its q4f16 graphs and the quoted sizes.

---

## The feasibility bar this file is filtered by

The two tests are in [`modules/audio.md`](../modules/audio.md#the-feasibility-bar). On the first, this
category is WebGPU-only by catalogue declaration. On the second, §3.3 is the page that failed.

---

## 1. The core stack

`@huggingface/transformers` 4.2.0. It registers `idefics3`, `smolvlm`, `qwen2_vl` and `qwen3_vl`,
exports `TextStreamer`, and `DATA_TYPES` includes `q4f16`.

### There is no `image-text-to-text` pipeline

`SUPPORTED_TASKS` has 25 entries and `image-text-to-text` is not one. A VLM page drives
`AutoModelForImageTextToText` + `AutoProcessor` directly. **Check `SUPPORTED_TASKS` before you plan a
page around a pipeline.** The other two pages this caught are in
[`modules/cut-routes.md`](../modules/cut-routes.md#findings-that-outlive-the-routes).

### `q4f16`, via `vlmLoadOpts()`

```ts
vlmLoadOpts("webgpu")  // { device: "webgpu", dtype: "q4f16" }
vlmLoadOpts("wasm")    // { device: "wasm",   dtype: "q4"    }
```

WASM drops the `f16` half because fp16 activations are a GPU format. That path exists to be *typed*, not
used. Measured over every graph each repo publishes:

| | q4f16 | fp16 | saving |
|---|---|---|---|
| SmolVLM-256M | **189 MB** | 514 MB | 2.7x |
| SmolVLM-500M | **358 MB** | 1017 MB | 2.8x |
| Qwen3-VL-2B | 1373 MB | 3380 MB | 2.5x |

### A q4f16 size estimate is wrong, and not by a rounding error

SmolVLM-256M's `embed_tokens_q4f16.onnx` is **56.8 MB, the same as its fp16 build**. The embedding table
is not 4-bit quantized, and it is 30% of the download. So entries carry **measured `bytes`**.
`BYTES_PER_PARAM` uses 0.55 for `q4` and `q4f16`, not 0.5, because an export leaves embeddings, norms and
biases at higher precision.

### Two other size claims that did not survive

- **Qwen3-VL-2B keeps its weights in external `.onnx_data` files.** The `.onnx` stubs alone measure a
  1373 MB model at 1.2 **MB**.
- **Qwen2-VL-2B is 2668 MB at q4f16**, not ~1.1 GB. Qwen3-VL is the better heavy model.

---

## 2. The shape of a VLM page

### The input is a conversation, not a value

Each checkpoint has its own image placeholder and turn markers. A hand-built prompt gives output that is
**degraded, not obviously broken**.

```ts
const text = processor.apply_chat_template(
  [{ role: "user", content: [{ type: "image" }, { type: "text", text: prompt }] }],
  { add_generation_prompt: true },
);
const inputs = await processor(text, [image]);
```

The three silent traps in this call are in
[`modules/multimodal.md`](../modules/multimodal.md#prompting).

### The output streams, and the first token is slow

Image encoding finishes before a single token exists, and that takes seconds.

```
LOAD:  idle -> loading -> ready           (Machine A, untouched)
RUN:   encoding -> generating -> done     (inside one run)
```

The split is **not a fifth status**. It travels on the `partial` variant in
[`model/types.ts`](../../frontend/src/model/types.ts):

```ts
export type ModelResponse<TResult, TPartial = never> =
  | { type: "progress"; progress: ModelProgress }
  | { type: "ready"; model: string; backend: LoadOpts["device"] }
  | { type: "partial"; id: number; partial: TPartial }   // ← in-run progress
  | { type: "result"; id: number; result: TResult }
  | { type: "error"; id?: number; error: string };
```

`TPartial` defaults to `never`, so a worker that does not stream needs no change. `useModelWorker` exposes
it as `partial`, and clears it when a run starts and when its result or error lands. `/text-generation`
uses the same variant.

### Image tokens are the budget, and 512 is not a round number

SmolVLM's `preprocessor_config.json` declares `size.longest_edge: 2048`,
`max_image_size.longest_edge: 512` and **`do_image_splitting: true`**. The processor resizes up to 2048,
cuts the picture into **512px tiles**, and adds a global view. A 2048px input is up to a 4x4 grid:
seventeen encodes for one question. `MAX_INFERENCE_SIDE = 512` gives **one** tile, about 64 image tokens
instead of over a thousand.

This caps the **source**. `AutoProcessor` still does the real resize and normalisation.

---

## 3. Task by task

### 3.1 Image-Text-to-Text — **shipped**

[`src/multimodal/`](../../frontend/src/multimodal/)

| Browser model | q4f16 | Notes |
|---|---|---|
| `HuggingFaceTB/SmolVLM-256M-Instruct` | **189 MB** | the default. Loads in seconds and is visibly the weaker |
| `HuggingFaceTB/SmolVLM-500M-Instruct` | **358 MB** | noticeably better answers |
| `onnx-community/Qwen3-VL-2B-Instruct-ONNX` | 1373 MB | **not shipped**, see below |
| `Xenova/nanoLLaVA`, `onnx-community/Qwen2-VL-2B-Instruct` | ~1 GB / 2668 MB | older |
| `OpenGVLab/InternVL3-2B-hf`, `google/gemma-3-4b-it` | none | no export |

Both shipped entries are `idefics3` (`Idefics3ForConditionalGeneration`) and publish a `chat_template`.

**Qwen3-VL-2B is absent on purpose.** 1373 MB is past the ~1 GB ceiling in
[`adding-a-task-page.md`](../guides/adding-a-task-page.md) §0 and the budget in `model/size.test.ts`. It
needs its own plan.

The page says, next to the output, that a small VLM answers confidently whether or not it can see what you
asked about.

### 3.2 Visual Question Answering — **shipped** ([`/visual-question-answering`](../../frontend/src/routes/visual-question-answering.tsx))

§3.1's engine behind its own route, with **no new download, worker or catalogue**. The classical models
(`dandelin/vilt-b32-finetuned-vqa`, `Salesforce/blip-vqa-base`) have no ONNX export, so classifying over
3129 answers is not possible in a tab.

The page is [`multimodal/prompt.ts`](../../frontend/src/multimodal/prompt.ts). `composePrompt(question,
{ terse })` returns the exact string to send and its token cap:

| Toggle | Prompt | Cap |
|---|---|---|
| off | the question as typed | 128 |
| on | the question plus `Answer in one word.` | 16 |

Why the cap is 16, and the other prompt rules, are in
[`modules/multimodal.md`](../modules/multimodal.md#visual-question-answering). A route test, a mocked E2E
spec and the `@slow` spec each assert that flipping the toggle runs nothing.

### 3.3 Document Question Answering — **built, then cut for size**

`Xenova/donut-base-finetuned-docvqa` was the pipeline's own default model. The
`document-question-answering` pipeline works in 4.2.0, and its registry maps one entry:
`vision-encoder-decoder → VisionEncoderDecoderModel`. The section stays because most of it is about the
runtime.

| | |
|---|---|
| download | **410.7 MB fp16** (WebGPU) · **596.7 MB** (WASM), measured |
| graphs | `encoder_model` + `decoder_model_merged` |
| backends | **both**, ungated: an encoder plus a short extractive decode is usable on CPU |

**Sum the graphs the entry declares, not the repo.** The repo totals ~4 GB at fp32 because it publishes
three *alternative* decoders, and only the merged one loads.

#### The WASM decoder must stay fp32, and the ORT bug is not ASR-specific

A uniform q8 cannot open a session in the browser:

```
Can't create a session. ERROR_CODE: 1, ERROR_MESSAGE: qdq_actions.cc:137
TransposeDQWeightsForMatMulNBits Missing required scale:
decoder.model.decoder.embed_tokens.weight_merged_0_scale
```

This is the bug `asrLoadOpts` works around. The rule for new entries is in
[`modules/cut-routes.md`](../modules/cut-routes.md#findings-that-outlive-the-routes). The cost here was
**596.7 MB on WASM instead of 218.7 MB**. WebGPU stayed at fp16: `q4f16` would have cut it to 241.0 MB,
but nobody measured its accuracy, and quantization error lands on small print.

#### The resolution control was wrong, and the opposite is right

`preprocessor_config.json` is `do_resize` + `do_thumbnail` + `do_pad` at a fixed
`{ height: 2560, width: 1920 }`, and `thumbnail()` in 4.2.0 **never upscales**. The encoder always sees
2560x1920, so inference cost is constant and a smaller source is padded. A resolution slider would lose
legibility and save nothing. `MAX_SOURCE_SIDE = 2560` was a memory bound at the processor's own size, to
keep a 12-megapixel photo out of a structured clone.

#### `answer` can be null, and nothing errors

The pipeline extracts with `decoded.match(/<s_answer>(.*?)<\/s_answer>/)` and returns `[{ answer: null }]`
on a miss. That happens on the hardest documents. Pass `null` through and render it. Do not flatten it to
`""`.

#### Two things the page has to say

- **Privacy:** it answers questions about payslips and medical letters without the image leaving the device.
- **The answer is extracted, not reasoned.** Donut copies a span. It cannot add a column or compare
  figures.

The alternatives do not build: `impira/layoutlm-document-qa` needs OCR boxes as *input*, and
`stepfun-ai/GOT-OCR-2.0-hf` has no export. **OCR has no page.**

### 3.4 Video-Text-to-Text — **shipped** ([`/video-text-to-text`](../../frontend/src/routes/video-text-to-text.tsx))

`HuggingFaceTB/SmolVLM2-256M-Video-Instruct`, `model_type: smolvlm`. In 4.2.0
`SmolVLMForConditionalGeneration extends Idefics3ForConditionalGeneration` with the same processor, so it
is a catalogue entry on the existing engine. The 500M video variant (357.6 MB) has the same structure and is
the possible second entry.

| | |
|---|---|
| download | **189.2 MB** q4f16 (WebGPU) · 264.2 MB q4 (WASM, not offered) |
| graphs | `embed_tokens` + `vision_encoder` + `decoder_model_merged` |
| backends | **WebGPU only**, `shader-f16` gated |
| frames | 1–8, default 4 |

- **It is a frame sampler plus an image model**, and the page says so. SmolVLM2 has no temporal attention.
- **`VlmRun.images` is an ordered list**, and `useVlm.run` takes `RawImage | RawImage[]`.
- **N frames cost 64N image tokens before the question** (`image_seq_len: 64` in `processor_config.json`).
- **[`multimodal/frames.ts`](../../frontend/src/multimodal/frames.ts)** holds `uniformFrameTimes(duration,
  count)`. The decode is `sampleVideo` with a `times` option.
- **[`useVideoPick`](../../frontend/src/hooks/useVideoPick.ts)** caches the decode, because extraction is a
  seek per frame.
- **Reversing the frames often does not change the answer.** A small video VLM describes a picture and does
  not read a sequence. That is the page's finding.

The sampling, tile and caching rules are in
[`modules/multimodal.md`](../modules/multimodal.md#video-text-to-text).

### 3.5 Audio-Text-to-Text — **cut** ([#34](https://github.com/bthek1/model_playground/issues/34) closed)

The plan was a cascade: `onnx-community/whisper-base` into a small text-generation model. It was cut for two
reasons:

1. It was blocked on a text-generation worker.
2. It needs two models live at once, about 800 MB with `Qwen3-0.6B` (569.8 MB on its own).

**Reason 1 no longer holds.** `/text-generation` has shipped, and its default, SmolLM2-360M-Instruct, is
272.7 MB on WebGPU ([`nlp.md`](nlp.md) §3.8). The plan said to reopen this if NLP shipped something
materially smaller than 0.6B. Nobody has reopened or re-measured it.

If it is built, the page's point is **what the cascade cannot hear**: laughter, a raised voice, a second
speaker. Show the transcript beside the answer, and note the two-live-models exception in the code.

`ibm-granite/granite-speech-3.3-2b` has no export, and `Qwen/Qwen2-Audio-7B-Instruct` is not a browser model
in any quantization.

### 3.6 Visual Document Retrieval — **cut** ([#35](https://github.com/bthek1/model_playground/issues/35) closed)

`onnx-community/colSmol-256M-ONNX` ships one `onnx/model.onnx` at **fp32 only, 953.5 MB**, and **no
`config.json`**. Every `Auto*` class reads the architecture from that file, so Transformers.js cannot load
the repo. It would be a bare-ONNX route (`adding-a-model.md` §9), and `vlmLoadOpts()` would not apply.

Reopen it if a quantized ColPali export appears. The page would compare three retrievers over dropped-in
page images: colSmol for late interaction, `Xenova/clip-vit-base-patch32` as the single-vector control, and
Florence-2 `<OCR>` + BM25 as the lexical baseline. MaxSim over patch vectors is not a dot product, and a
wrong reduction axis still ranks plausibly.

### 3.7 The four that stay on a server

| Taxonomy task | Why not in a tab |
|---|---|
| Image Text to Image | InstructPix2Pix, MagicBrush, ControlNet: all SD 1.5 derivatives. Multi-gigabyte weights, tens of denoising steps |
| Image Text to Video | AnimateDiff + SparseCtrl, LTX-Video. The same problem with a frame count on top |
| Any to Any | `onnx-community/Janus-Pro-1B-ONNX` exists (~1 GB at q4f16) but only its **understanding half** ports. The generation half is a diffusion decoder |
| the native half of Audio Text to Text | Qwen2-Audio-7B is not a browser model in any quantization |

**Any to Any is the closest call.** A Janus-understanding page is legitimate only *if it is labelled for what
it is*. Do not ship a page called "Any to Any" that does one direction.

Rule of thumb: **if the output is text, there is probably a page. If it is pixels or audio, there is not.**

---

## 4. Feasibility summary

| Taxonomy task | In-browser? | Recommended model | Backend | If not |
|---|---|---|---|---|
| **Image Text to Text** | **Shipped** | SmolVLM-256M / 500M | WebGPU only | Qwen3-VL-2B past the size ceiling |
| **Visual Question Answering** | **Shipped**, via a VLM | the §3.1 engine | WebGPU only | ViLT and BLIP-VQA have no export |
| **Document Question Answering** | **Cut**: 411/597 MB, one checkpoint | `Xenova/donut-base-finetuned-docvqa` | | LayoutLM, GOT-OCR to server |
| **Video Text to Text** | **Shipped**, sampled frames | `HuggingFaceTB/SmolVLM2-256M-Video-Instruct` | WebGPU only | long-video understanding to server |
| **Audio Text to Text** | **Cut**: two live models | Whisper-base + a small LLM | | native audio LLMs to server |
| **Visual Document Retrieval** | **Cut**: bare ONNX, fp32 only, 953 MB, no `config.json` | `onnx-community/colSmol-256M-ONNX` | | full ColQwen2 to server |
| **Any-to-Any** | Understanding half only | `onnx-community/Janus-Pro-1B-ONNX` | WebGPU | generation half to server |
| **Image Text to Image** | No | | | server API |
| **Image Text to Video** | No | | | server API |

---

## 5. Memory and performance notes

The audio and vision rules apply, plus these. The reasons are in
[`modules/multimodal.md`](../modules/multimodal.md).

- Use `q4f16` on WebGPU through `vlmLoadOpts()`, and quote measured bytes.
- Downscale to the model's own tile size (512 for SmolVLM). A new page reads its number from its
  processor's config.
- Cap video at 4–8 frames. A 32-frame clip breaks the page.
- Keep one VLM live at a time.
- **State the cost and download nothing before the click.** Every shipped entry's larger backend size is
  past `LARGE_MODEL_BYTES`, so the picker warns on all of them. An E2E spec asserts zero Hub requests first.

---

## 6. Testing

Unit tests mock the network and the runtime, so they **cannot catch a broken chat template**.

| Command | What it covers |
|---|---|
| `just fe-test` | the engine, the catalogue, the hook, and the route's §8 checklist |
| `just fe-e2e` | the mocked shell, and **zero Hub requests before the click** |
| `just fe-e2e-models` | every id resolves, every entry publishes its three q4f16 graphs, and the quoted sizes match the Hub |
| `just fe-e2e-vlm` | a real SmolVLM-256M generation with a **known answer on a known image**, and §3.2's terse toggle: a materially shorter answer, in words |
| `just fe-e2e-videovlm` | the **multi-image** template: a known answer about a known clip, the frame count reaching the model, and a reversed run being a second inference |

The last two need a real GPU with `shader-f16`. On SwiftShader the model loads in 29 s and then every run
fails on the first Gather.

---

## 7. Reference

- **Transformers.js**: `AutoModelForImageTextToText`, `AutoProcessor.apply_chat_template`, `TextStreamer`.
- **Image helpers**: [`vision.md`](vision.md) §2 (`useImagePick`, `ImageSourcePanel`, `downscale`,
  `toPayload`/`fromPayload`). **Audio helpers**: [`audio.md`](audio.md) §2.
- **Page construction**: [`adding-a-task-page.md`](../guides/adding-a-task-page.md) and
  [`model-page-pattern.md`](../standards/model-page-pattern.md).
- **Recipes**: [`adding-a-model.md`](../guides/adding-a-model.md) §8 (Transformers.js), §9 (a bare ONNX
  graph), §10 (a chat-templated VLM).
