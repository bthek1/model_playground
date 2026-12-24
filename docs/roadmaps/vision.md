# Computer Vision Models in the Browser (WebGPU or CPU)

> The **Computer Vision** category of `components/layout/taskTaxonomy.ts`, task by task: what runs on
> the user's GPU (WebGPU) or CPU (WebAssembly), which checkpoint to use, and which tasks stay on a
> server.

This file is the record: models, measured sizes, what shipped and what was cut. The rules for editing
the code are in [`docs/modules/vision.md`](../modules/vision.md). The procedure for a new page is
[`adding-a-task-page.md`](../guides/adding-a-task-page.md).

**Thirteen of twenty tasks are built**: §3.1 to §3.8, §3.10, §3.11 and §3.13 to §3.15.

- The other seven are not in the sidebar (#59). §3.12 says why six stay on a server. §3.9 records the
  seventh, Image to Text, which shipped and was cut for size.
- The count is twenty and not nineteen because `/background-removal` added a row the Hub does not
  have (§3.13).
- Two routes are partial by design, and their pages say so. Image to Image ships super-resolution and
  not editing. Image to 3D ships depth-to-cloud and not reconstruction.
- §3.12 keeps its number because source comments cite it. Later pages were appended after it.

The category splits in two. The **discriminative half** is single-pass, mostly 20 MB to 200 MB, and
almost all of it has an official ONNX export. The **generative half** does not run in a tab: latent
diffusion needs multi-gigabyte weights and tens of denoising steps.

Every model id was checked against the Hugging Face API. Re-check with `just fe-e2e-models`.

---

## The feasibility bar this file is filtered by

A recommended model clears two tests
([`adding-a-task-page.md`](../guides/adding-a-task-page.md) §0). Rows that fail are kept, with the
measured number.

1. **It runs client-side**, on WebGPU or on the WASM provider. A CPU-only path is fine.
2. **Its cheapest usable checkpoint is under ~500 MB**, measured off the Hub's blob listing. Sum only
   the graphs the page loads: `encoder_model` + `decoder_model_merged`, never the alternative
   `decoder_model` / `decoder_with_past_model`.

Test 2 is about the floor, not the ceiling. A heavy entry may sit behind a gate beside a cheap
default. A page whose every option is heavy fails
([`cut-routes.md`](../modules/cut-routes.md)).

---

## 1. The core stack

Vision adds no runtime. It uses `@huggingface/transformers` and `onnxruntime-web`, and imports the
shared backend and precision logic:

```ts
import { pickBackend, loadOpts } from "@/model/backend";
```

The size-before-load guardrail is [`model/size.ts`](../../frontend/src/model/size.ts). A catalogue
entry can override the precision per backend (`VisionModel.dtypes`). MobileNetV4, Swin2SR, DINOv3 and
`segformer_b2_clothes` do.

Hold one large model live at a time, and free it before you load the next. A WebGPU context can run
the tab out of memory.

---

## 2. The shipped module (`src/vision/`)

A new plain-pipeline page adds a catalogue, a hook and a route, and nothing else.

| File | What it is |
|---|---|
| [`image.ts`](../../frontend/src/vision/image.ts) | Decoding and capture: `fromFile` / `fromUrl` / `fromVideo` / `openCamera`, `downscale`, and the worker transport (`toPayload` / `fromPayload`) |
| [`draw.ts`](../../frontend/src/vision/draw.ts) | Canvas overlays: `drawBoxes`, `drawHeatmap`, `drawMasks`, `drawPixels`, `scaleDetections`, `colorForLabel`, `RAMP_CSS` |
| [`types.ts`](../../frontend/src/vision/types.ts) | `VisionTask`, the `VisionModel` catalogue shape, the worker envelope |
| [`engine.ts`](../../frontend/src/vision/engine.ts) | The pure message handler: one model live, warm-up before `ready`, unit-tested with a fake factory |
| [`model/serialize.ts`](../../frontend/src/model/serialize.ts) | `toCloneable`: flattens a result so `postMessage` accepts it |
| [`vision.worker.ts`](../../frontend/src/vision/vision.worker.ts) | Thin wrapper: wires the engine to `self` and supplies the real Transformers.js factory |
| [`samples.ts`](../../frontend/src/vision/samples.ts) | Bundled demo images |
| [`useVisionPipeline`](../../frontend/src/hooks/useVisionPipeline.ts) | The hook that task hooks wrap |
| [`useLiveFrames`](../../frontend/src/hooks/useLiveFrames.ts) | The camera frame pump, plus `useCamera` |
| [`useCameraFrames`](../../frontend/src/hooks/useCameraFrames.ts) | The wiring: open, grab, `downscale`, hand over one frame at a time |
| [`useImagePick`](../../frontend/src/hooks/useImagePick.ts) | File / drop / sample decoding, and the object-URL lifecycle |
| [`components/vision/`](../../frontend/src/components/vision/) | `ImageSourcePanel` (the RUN slot's input surface) and `OverlayCanvas` (a canvas at source resolution, painted by a callback) |

The rules for these files (transport, preprocessing, frame queues, canvases, picking) are in
[`docs/modules/vision.md`](../modules/vision.md). Before you write a drawing helper, check
[`components/viz/`](../../frontend/src/components/viz/) and
[`model-visualization.md`](../standards/model-visualization.md).

---

## 3. Task by task

Sizes are read off the Hub's blob listing, as WebGPU · WASM.

### 3.1 Depth Estimation — **shipped** at [`/depth`](../../frontend/src/routes/depth.tsx)

| Model | Download (WebGPU · WASM) | Role |
|---|---|---|
| `onnx-community/depth-anything-v2-small` | 47 MB fp16 · 26 MB q8 | relative depth, 25M params, the default |
| `Xenova/depth-anything-small-hf` | 48 MB fp16 · 26 MB q8 | the older mirror, equivalent |
| `onnx-community/DepthPro-ONNX` | **1009 MB q8**, WebGPU only | metric depth plus focal length. **Cut**: twenty times either shipped entry |
| `Intel/zoedepth-nyu-kitti` | none | no export |

- **There is no metric-depth path in the browser** now that Depth Pro is cut. Its fp16 export is
  1.8 GB, so it was pinned to q8 and gated, and 1009 MB was still too much.
- **The gate survives as a size threshold** (`isHeavy`, `HEAVY_MODEL_BYTES`), not a model id. The next
  heavy entry is gated automatically.
- **The output is relative depth on a scale fitted to each image.** Two frames cannot be compared. The
  page says so beside the colour bar.
- `depthDims()` reads `[1, h, w]` and `[h, w]` alike. Swapping height and width turns the map into
  diagonal streaks and does not fail.

```ts
const depth = await pipeline("depth-estimation", "onnx-community/depth-anything-v2-small",
                             loadOpts(backend));
const { predicted_depth, depth: asImage } = await depth(image);
// predicted_depth is the raw tensor -> drawHeatmap()
// asImage is an already-normalised RawImage if you just want a picture
```

### 3.2 Image Classification — **shipped** at [`/image-classification`](../../frontend/src/routes/image-classification.tsx)

| Model | Download (WebGPU · WASM) | Role |
|---|---|---|
| `Xenova/vit-base-patch16-224` | 173 MB fp16 · 88 MB q8 | the transformer baseline, and the default |
| `Xenova/resnet-50` | 51 MB fp16 · 26 MB q8 | the CNN baseline, close behind on accuracy |
| `onnx-community/mobilenetv4_conv_small.e2400_r224_in1k` | 7.6 MB fp16 · **15 MB fp32** | near-instant load, and the accuracy floor |

- **MobileNetV4 runs at fp32 on WASM**, because its q8 export is wrong
  ([catalogue rules](../modules/vision.md#catalogue-entries)). The params estimate would quote 3.8 MB
  for a 15 MB download, so `bytes` is measured.
- **`Xenova/mobilevitv2-1.0-imagenet1k-256` is not offered.** It publishes one fp32 `model.onnx`, so
  `loadOpts()` finds no file for either backend.
- **The page shows the top five, never the argmax.** It prints the margin between first and second,
  and says so in words when the margin is under 0.10.

```ts
const clf = await pipeline("image-classification", "Xenova/vit-base-patch16-224",
                           loadOpts(backend));
const preds = await clf(image, { top_k: 5 });      // [{ label, score }, ...]
```

`just fe-e2e-vision` loads MobileNetV4 and asserts that the tiger sample is a tiger.

### 3.3 Object Detection — **shipped** at [`/object-detection`](../../frontend/src/routes/object-detection.tsx)

| Model | Download (WebGPU · WASM) | Role |
|---|---|---|
| `onnx-community/dfine_n_coco-ONNX` | 7.5 MB fp16 · 4.3 MB q8 | nano, the default, and the one for a webcam |
| `onnx-community/dfine_s_coco-ONNX` | 20 MB fp16 · 11 MB q8 | better localisation, still live-capable |
| `Xenova/yolos-small` | 59 MB fp16 · 54 MB q8 | a plain ViT that detects |
| `onnx-community/rtdetr_r50vd` | 84 MB fp16, WebGPU only | the r18 variant has no export |
| `Xenova/detr-resnet-50` | 80 MB fp16 · 41 MB q8 | the set-prediction original, slow |
| `Roboflow/rf-detr-*` | none | no ONNX export |

```ts
const det = await pipeline("object-detection", "onnx-community/dfine_n_coco-ONNX",
                           loadOpts(backend));
const out = await det(image, { threshold: 0.4, percentage: false });
drawBoxes(ctx, out);
```

The route asks the model once at `MODEL_THRESHOLD = 0.05`, and the slider filters that list. The box
coordinate rules are in [Coordinates](../modules/vision.md#coordinates).

### 3.4 Image Segmentation — **shipped** at [`/segmentation`](../../frontend/src/routes/segmentation.tsx)

Semantic segmentation ports cleanly. For instance and panoptic, only the DETR panoptic head has an
export. The page states which of the three it is doing.

| Model | Class space | Download (WebGPU · WASM) |
|---|---|---|
| `Xenova/segformer-b0-finetuned-ade-512-512` | 150 ADE20K scene classes | 7.6 MB fp16 · 4.2 MB q8, the default |
| `Xenova/face-parsing` | 19 face parts | 164 MB fp16 · 85 MB q8 |
| `mattmdjaga/segformer_b2_clothes` | 18 garment/body classes | **105 MB fp32, both backends** |
| `Xenova/detr-resnet-50-panoptic` | COCO things + stuff | 83 MB fp16 · 42 MB q8 |
| `shi-labs/oneformer_*`, `tue-mps/eomt-*`, Mask2Former | - | no export |

- **`segformer_b2_clothes` publishes only `onnx/model.onnx`.** Without
  `dtypes: { webgpu: "fp32", wasm: "fp32" }` the load 404s. The params estimate would quote 55 MB.
- Each mask is a single-channel `RawImage`, **one per class present**, not an indexed label map.
  `drawMasks` composites them into one canvas.
- `visibleMasks()` paints the smallest class last, so the sky does not bury a 2% class.

```ts
const seg = await pipeline("image-segmentation", "Xenova/segformer-b0-finetuned-ade-512-512",
                           loadOpts(backend));
const masks = await seg(image);   // [{ label, score, mask: RawImage }, ...]
```

### 3.5 Zero-Shot Image Classification — **shipped** at [`/zero-shot-image-classification`](../../frontend/src/routes/zero-shot-image-classification.tsx)

| Model | Scoring | Download (WebGPU · WASM) |
|---|---|---|
| `Xenova/clip-vit-base-patch32` | softmax over your labels | 289 MB fp16 · 147 MB q8, the default |
| `Xenova/siglip-base-patch16-224` | independent sigmoid | 388 MB fp16 · 201 MB q8 |
| `onnx-community/siglip2-base-patch16-224-ONNX` | independent sigmoid | 751 MB fp16 · 378 MB q8. **Cut for size**. Its constants are kept in `zeroShot.ts` |
| `laion/CLIP-ViT-B-32-laion2B-*` | - | no usable export |

```ts
const zs = await pipeline("zero-shot-image-classification", "Xenova/clip-vit-base-patch32",
                          loadOpts(backend));
const out = await zs(image, ["a photo of a cat", "a photo of a dog", "an empty room"],
                     { hypothesis_template: "{}" });
```

**The page scores two prompt templates side by side.** Each template is its own call and its own
softmax. One call with both prompt sets would make the wordings compete. Without
`hypothesis_template: "{}"` the pipeline adds its own template on top, and the first run measured that
bug as a finding (bare 0.860, "templated" 0.842).

**The route owns its engine** (`src/vision/zeroshot/`), so it can cache the label embeddings. It drives
`CLIPTextModelWithProjection` and `CLIPVisionModelWithProjection`, or `SiglipTextModel` and
`SiglipVisionModel`. The rules are in the
[module page](../modules/vision.md#zero-shot-image-classification).

| Family | Text output | Tokenizer padding | Final step |
|---|---|---|---|
| CLIP | `text_embeds` | to the longest prompt | `softmax(scale · cos)` |
| SigLIP | `pooler_output` | **`max_length`** | `sigmoid(scale · cos + bias)` |

SigLIP's position embeddings assume the full width. Padding to the longest prompt returns different
embeddings.

The constants are read out of the published weights
([`zeroshot/scoring.ts`](../../frontend/src/vision/zeroshot/scoring.ts) applies them):

| Model | `exp(logit_scale)` | `logit_bias` | Source |
|---|---|---|---|
| CLIP ViT-B/32 | 100.000006 | - | `openai/clip-vit-base-patch32`, `pytorch_model.bin` (raw value 4.605170) |
| SigLIP base/16 | 117.330795 | -12.932437 | `google/siglip-base-patch16-224`, `model.safetensors` |
| SigLIP 2 base/16 | 112.668907 | -16.771725 | `google/siglip2-base-patch16-224`, `model.safetensors` |

**`just fe-e2e-zeroshot` pins this arithmetic.** It runs the full pipeline and the shipped split-tower
path on the same checkpoint, image and prompts, and compares every score.

- It also recovers the scale. A softmax is shift-invariant, so
  `ln(p_i) − ln(p_j) = scale · (cos_i − cos_j)`. Measured from the pipeline's own probabilities:
  100.00017 and 100.00045. A plain agreement check would let a scale of 90 through as a small offset.
- It runs at fp32 (~1.2 GB). At fp32 the paths agree to six decimals. At q8 they disagree (0.812
  against 0.886 on one label), because `model.onnx` and `text_model.onnx` / `vision_model.onnx` are
  separately quantized.
- Reading a failure: one consistent wrong scale is a wrong constant. Inconsistent scales (93.8 and 142.3 at
  q8) mean the embeddings differ.
- The route runs q8 on WASM, so its numbers do not match a q8 pipeline run. Neither is the reference,
  and the ranking is unaffected on well-posed prompts.

The UI reports the saving (`encode-cost`): image milliseconds on every run, label milliseconds only on
a cache miss.

### 3.6 Zero-Shot Object Detection — **shipped** at [`/zero-shot-object-detection`](../../frontend/src/routes/zero-shot-object-detection.tsx)

| Model | Queries read as | Download (WebGPU · WASM) |
|---|---|---|
| `Xenova/owlv2-base-patch16-ensemble` | candidate labels | 308 MB fp16 · 155 MB q8, the default. **The q8 export does not open on WASM** |
| `Xenova/owlvit-base-patch32` | candidate labels | 307 MB fp16 · 155 MB q8 |
| `onnx-community/grounding-dino-tiny-ONNX` | free-text phrases | 360 MB fp16 · 204 MB q8 |
| `iSEE-Laboratory/llmdet_tiny` | - | no export |

**Known bug:** the OWLv2 session fails on WASM with `Could not find an implementation for Cast(13)
node with name '/class_head/Cast'`. The entry declares no `backends`, so the page still offers a CPU
download that cannot run ([`rl.md`](rl.md) §3.6).

```ts
const owl = await pipeline("zero-shot-object-detection", "Xenova/owlv2-base-patch16-ensemble",
                           loadOpts(backend));
const out = await owl(image, ["a person", "a car"], { threshold: 0.02, percentage: false });
```

- **The pipeline tokenizes `candidate_labels` verbatim.** The text on screen is what the model is
  asked, so the defaults keep their articles. Do not template here.
- **The slider starts at 0.1, not 0.4.** An open-vocabulary model spreads its probability, so a
  closed-detector default shows an empty canvas over correctly found objects.
- **A query that found nothing keeps its row.** Grounding DINO can answer with a fragment of the query,
  so an unasked-for label gets its own heading (`groupByQuery`).
- All three pass `LARGE_MODEL_BYTES` on WebGPU, and the picker warns before a download.

The `@slow` spec asserts that `"a cat"` finds boxes on the cats sample and `"a purple giraffe"` finds
none.

### 3.7 Mask Generation — **shipped** at [`/mask-generation`](../../frontend/src/routes/mask-generation.tsx)

SAM encodes once and decodes many times. The vision encoder runs once per picture, on the first
GENERATE. Each later GENERATE decodes from the cached embedding in milliseconds. A click only places a
point.

| Model | Graphs | Download (WebGPU · WASM) |
|---|---|---|
| `Xenova/slimsam-77-uniform` | `vision_encoder` + `prompt_encoder_mask_decoder` | 21 MB fp16 · 14 MB q8, the default |
| `onnx-community/sam2.1-hiera-tiny-ONNX` | same split, external weights | 78 MB fp16 · 62 MB q8 |
| `syscv-community/sam-hq-vit-base`, `facebook/sam3` | - | no export |

Sizes sum both graphs and SAM 2.1's `.onnx_data` sidecars. The decoder alone would understate SlimSAM
by 60% and SAM 2.1 by 85%.

```ts
// once per image: `get_image_embeddings` runs vision_encoder alone
const inputs = await processor(image);
const embeddings = await model.get_image_embeddings(inputs);

// once per decode: passing the embeddings in makes `forward` skip the encoder
const input_points = processor.reshape_input_points([[[x, y]]],
                       inputs.original_sizes, inputs.reshaped_input_sizes);
const input_labels = new Tensor("int64", BigInt64Array.from([1n]), [1, 1, 1]);
const { pred_masks, iou_scores } = await model({ ...embeddings, input_points, input_labels });
const masks = await processor.post_process_masks(pred_masks,
                 inputs.original_sizes, inputs.reshaped_input_sizes);
```

- **Always pass `image_embeddings` in.** Without them `SamModel.forward` re-encodes silently. The masks
  stay correct, at full encoder cost on every decode, so no output check catches it.
- **The encode is its own id-correlated `run` request, not a progress event.** A progress event has no
  failure path. As a request, a failed encode leaves the model loaded, and the id stops a decode from
  resolving against an old encode.
- **The page shows the encoding state separately from LOAD**, and the decode time beside each mask.
- **`input_labels` is int64** (`BigInt64Array`). A `Float32Array` fails in ONNX Runtime with a shape
  error that names neither the tensor nor the cause.
- **All three candidate masks are offered.** One point is ambiguous: the wheel, the door or the car.
- **Point markers are input**, so they are drawn in the RUN slot through `ImageSourcePanel`'s `preview`
  override. Only this route uses it.
- The `@slow` spec asserts a coverage band, because a broken coordinate space gives ~0% or ~100%.

### 3.8 Image Feature Extraction — **shipped** at [`/image-features`](../../frontend/src/routes/image-features.tsx)

The page is a similarity search. It embeds a twelve-picture gallery in the tab, embeds the query and
shows the nearest neighbours. The index stays in memory.

| Model | Vector | Download (WebGPU · WASM) |
|---|---|---|
| `Xenova/dinov2-small` | CLS or mean of patches, 384-d | 44 MB fp16 · 24 MB q8, the default |
| `onnx-community/dinov3-vits16-pretrain-lvd1689m-ONNX` | CLS or mean, 384-d | 22 MB q8 on **both** backends |
| `Xenova/dinov2-base` | CLS or mean, 768-d | 173 MB fp16 · 91 MB q8 |
| `Xenova/clip-vit-base-patch32` | one projected 512-d vector | 176 MB fp16 · 89 MB q8 (vision tower only) |

```ts
const feat = await pipeline("image-feature-extraction", "Xenova/dinov2-small", loadOpts(backend));
const tokens = await feat(image);            // Tensor [1, 1 + patches, dim]
```

- **The option is `pool`, a boolean.** `{ pooling, normalize }` belongs to the text pipeline. This one
  returns `last_hidden_state` when `pool` is falsy and `pooler_output` when it is true. It never
  normalises, so `model/similarity.ts` does, and the page shows the norm before normalising.
- **The pooling toggle re-ranks and does not re-embed.** `poolEmbedding` derives CLS and the patch mean
  from one pass. Only a new checkpoint invalidates the index.
- **CLIP offers no pooling choice.** `AutoModelForImageFeatureExtraction` resolves it to
  `CLIPVisionModelWithProjection`, which loads `vision_model.onnx` and emits `image_embeds` alone.
- **DINOv3 publishes no fp16 export** (fp32, q4 and q8 only), so it is pinned to q8 on both backends.

The gallery is chosen as clusters, because a set with no near neighbours has nothing to show. The
`@slow` spec queries with the tiger, which is not in the gallery, and asserts that the top neighbour is
an animal. A mis-pooled or unnormalised vector breaks that order and still fills the list.

### 3.9 Image to Text — **built, then cut for size**

The first two rows were the whole catalogue, with nothing lighter to fall back on
([`cut-routes.md`](../modules/cut-routes.md)).

| Model | Modes | Download (WebGPU · WASM) |
|---|---|---|
| `onnx-community/Florence-2-base-ft` | caption · detailed caption · OCR · grounding | 544 MB fp16 · 275 MB q8, the default, **WebGPU only** |
| `Xenova/vit-gpt2-image-captioning` | caption | 482 MB fp16 · 246 MB q8 |
| `HuggingFaceTB/SmolVLM-256M-Instruct` | - | needs a chat template, so it [shipped as Image-Text-to-Text](multimodal.md#31-image-text-to-text--shipped) |
| `Salesforce/blip-*` | - | the only mirror ships `split_0/1.onnx`, not the transformers.js layout |
| `stepfun-ai/GOT-OCR-2.0-hf` | - | no export |

The findings below are about Florence-2 and the runtime. `TEXT_SAMPLES` survived for the VLM pages.

**`pipeline("image-to-text")` cannot run Florence-2.** The pipeline has nowhere to put a task token. It
also resolves through `AutoModelForVision2Seq`, whose registry (`vision-encoder-decoder`, `idefics3`,
`smolvlm`) has no `florence2`. Use `Florence2ForConditionalGeneration`:

```ts
const prompts = processor.construct_prompts("<OCR>");   // → "What is the text in the image?"
const inputs = await processor(image, prompts);
const ids = await model.generate({ ...inputs, max_new_tokens: 512 });
const text = processor.batch_decode(ids, { skip_special_tokens: false })[0];
const answer = processor.post_process_generation(text, "<OCR>", [image.width, image.height]);
```

Four details are silent when wrong:

- **`skip_special_tokens: false`.** Box answers are special tokens (`<loc_412>`). Stripping them deletes
  the boxes without an error.
- **`image_size` is `[width, height]`**, although the JSDoc says "height x width".
  `inputs.original_sizes` is `[height, width]` and transposes every box on a non-square picture. Use
  `RawImage.size`.
- **Send the prompt from `construct_prompts`, not the raw token.** The raw token is read as literal
  characters, and the answer is fluent and unrelated.
- **An unknown task token does not error.** It gives a confident wrong sentence, so carry per-model
  capability flags and reset an unsupported mode on a model change.

Its spec asserted `coca|cola` read off the bundled advertisement, because a model given mis-normalised
pixels still writes fluent text.

### 3.10 Keypoint Detection — **shipped** at [`/pose`](../../frontend/src/routes/pose.tsx)

Top-down pose is two models: detect people, then run the pose model on each crop. This page holds both
live, the exception to §5.

| Pair | Combined download (WebGPU · WASM) |
|---|---|
| `onnx-community/dfine_n_coco-ONNX` + `onnx-community/vitpose-base-simple` | 180 MB fp16 · 92 MB q8, the default, and the live one |
| `onnx-community/rtdetr_r50vd` + `onnx-community/vitpose-base-simple` | 260 MB fp16, **WebGPU only**, still images only |
| `facebook/sapiens2-pose-0.4b` | 308 keypoints, no export |
| `magic-leap-community/superpoint`, `ETH-CVG/lightglue_superpoint` | interest points and matching stay server-side |

The size warning fires on the sum. The RT-DETR pair is 88 MB plus 172 MB, each under
`LARGE_MODEL_BYTES` and over it together.

```ts
const detections = await detector(image, { threshold: 0.05, percentage: false });
const boxes = personBoxes(detections, { threshold, maxPeople })
  .map((d) => cropBox(d.box, image.width, image.height));   // COCO [x, y, w, h]
const crops = await Promise.all(boxes.map(([x, y, w, h]) => image.crop([x, y, x + w, y + h])));
const { heatmaps } = await poseModel(await processor(crops));
const poses = processor.post_process_pose_estimation(heatmaps, boxes.map((b) => [b]));
```

**`post_process_pose_estimation` never adds the box's origin:**

```js
const xScale = bbox.at(-2) / width;                    // box *width* / heatmap width
const keypoint = [(xScale * xWeightedSum) / sum, …];   // …and no origin
```

Upstream's example passes the whole image, where the origin is (0, 0) and the omission is invisible.
With a crop, every joint is offset by the crop's corner. `pose.ts` adds it back.

- **Both models load together** (`Promise.all`), so the progress bar has both sizes from the start.
- **The threshold and the people cap change the work, not the view.** Filtering later would run the
  expensive pose pass on people the user excluded.
- **A low-confidence joint is dimmed, never hidden.** A heatmap always has a maximum, so an occluded
  ankle still returns a guess. A limb is drawn at the lower of its two joints' confidences.

Progress keying and teardown are in
[Engines and models in memory](../modules/vision.md#engines-and-models-in-memory).

### 3.11 Video Classification — **shipped** at [`/video-classification`](../../frontend/src/routes/video-classification.tsx), **as a frame-level baseline**

The page samples frames, scores each with CLIP zero-shot, and pools over a sliding window. The model
sees single frames only. That limit is in the page description and beside the result, and an E2E spec
asserts it.

| Model | Role |
|---|---|
| `Xenova/clip-vit-base-patch32` and the rest of §3.5's catalogue | scores each sampled frame |
| VideoMAE · TimeSformer · X-CLIP · V-JEPA 2 | no export. A real temporal model stays server-side |

- **The label embeddings are encoded once per label edit**, through §3.5's cache, not once per frame.
- **The pooling window re-derives** (`pool.ts`). It does not re-score the clip.
- **Sampling seeks and does not play.** It sets `currentTime` and awaits `seeked`.
- **Two caps, both on screen.** The rate is the cost dial. The count (`MAX_FRAMES`) is the hard stop,
  because a ten-minute video would hang the tab.
- **Frames are sampled at half-step offsets.** The first frame of a clip is often black.
- **The clip verdict uses the unpooled series.** Averaging an averaged series would weight the middle
  more than the ends.

### 3.12 The tasks that stay on a server

Six tasks have no route and no sidebar row. Image to Image and Image to 3D ship their single-pass part,
and their generative part stays here.

| Taxonomy task | Why not in a tab |
|---|---|
| Text to Image | SD 1.5 is 1.7 GB at fp16 before the text encoder, and needs 20 to 50 UNet passes. SDXL-Turbo cuts the steps but not the weights |
| Image to Image | same weights as above. **Super-resolution ships** (§3.14, [#22](https://github.com/bthek1/model_playground/issues/22)) |
| Image to Video | SVD and LTX are multi-gigabyte, and decode a 3-D VAE per clip |
| Unconditional Image Generation | DDPM at 1000 steps is a server job even at 32x32. Consistency models are the only part that comes close |
| Text to Video | at the edge of a 12 GB card |
| Text to 3D | Shap-E is a diffusion model plus a NeRF decoder |
| Image to 3D | Zero123++ is SD-derived. **Depth-to-point-cloud ships** (§3.15, [#23](https://github.com/bthek1/model_playground/issues/23)) |
| Video to Video | per-frame diffusion: the cost of Image to Image times the frame count |
| Grounded SAM, OneFormer, RF-DETR | no export yet. These are missing *variants*, not missing tasks |

Background removal (§3.13, [#24](https://github.com/bthek1/model_playground/issues/24)) also came out of
this list.

### 3.13 Background Removal — **shipped** at [`/background-removal`](../../frontend/src/routes/background-removal.tsx)

| Model | Licence | Download (WebGPU · WASM) | Notes |
|---|---|---|---|
| `Xenova/modnet` | Apache-2.0 | 13 MB fp16 · 6.6 MB q8 | 6.5M params, portrait matting, **the default** |
| `briaai/RMBG-1.4` | `bria-rmbg-1.4`, non-commercial | 88 MB fp16 · 44 MB q8 | 44M params, general-purpose, a better edge on hair and fur |

- **The licence decided the default.** RMBG-1.4 is Creative Commons for non-commercial use, and
  commercial use needs a paid agreement with BRIA. This repo is MIT. The browser fetches the weights
  from the Hub, so nothing is redistributed, but most downstream users could not use that default.
- **The taxonomy row is deliberate.** The Hub has no `background-removal` task. Transformers.js invented
  the pipeline as a subclass of image segmentation. An unlisted route is one nobody finds.
- **The soft matte is not guaranteed by the pipeline.** Both entries reach the `!subtask` branch of
  `ImageSegmentationPipeline` and return a real 0 to 255 matte. An entry with a
  `SegformerImageProcessor` config would be hard-thresholded and still look plausible.
- **The page offers the raw matte as a view**, and downloads a PNG for the alpha channel. The unit test
  that matters asserts that a mid-alpha pixel blends. A hard threshold passes the fully opaque and fully
  transparent cases.
- **MODNet measured 0.2% coverage on the beetle photograph.** An empty matte looks like a page that has
  not run. The `@slow` spec asserts a coverage band on a portrait.

---

### 3.14 Super Resolution — **shipped** at [`/super-resolution`](../../frontend/src/routes/super-resolution.tsx), as the Image to Image carve-out

`Xenova/swin2SR-classical-sr-x2-64`: 12M params, Apache-2.0 upstream, 32 MB fp16 · 54 MB fp32. It is one
forward pass per tile with no sampling loop, so it fits a tab. The tiling rules are in the
[module page](../modules/vision.md#super-resolution).

`just fe-e2e-superres` upscales a 320x320 crop to 640x640 and scores it by PSNR against the crop it was
downscaled from:

| WASM precision | model | bicubic | per tile |
|---|---|---|---|
| fp32 | **27.80 dB** | 27.55 dB | 32–40 s |
| q8 | 27.39 dB | 27.55 dB | 24.2 s |

At q8 the model loses to bicubic, for 25% less time and a smaller download. Dense regression puts int8
error straight into the picture. The spec runs on WASM, so WebGPU is not covered.

- **The comparison is the output.** `CompareSlider` puts the result under a split against a bicubic
  upscale of the same input. It reveals with `clip-path`, so neither half is resampled.
- **`MAX_SOURCE_SIDE` is 512.** Tiles grow with area: 512 px is 4 to 9 tiles, and 1024 px is about 35.
- **The page quotes the time first and offers Stop.** `MS_PER_TILE.wasm` is 35,000, the middle of the
  measured range. `MS_PER_TILE.webgpu` (1,500) is still a guess.
- **`useSuperRes` derives `{done, total}` from its loop**, and its `running` covers the whole sequence.
  The pipeline's own inflight count drops to zero between tiles and would flicker the transport.

---

### 3.15 Image to 3D — **shipped** at [`/image-to-3d`](../../frontend/src/routes/image-to-3d.tsx), as the depth-to-point-cloud carve-out

The route adds no model. It unprojects §3.1's Depth Anything V2 and draws the cloud with hand-written
WGSL. How the two runtimes coexist is in
[`webgpu-inference.md`](../explanations/webgpu-inference.md), and the geometry and rendering rules are in
the [module page](../modules/vision.md#image-to-3d).

- **The focal length is a slider.** Its default is 0.8x the long side, about a 64° horizontal field of
  view. The geometry is plausible and not metric, so two photos' clouds are not comparable.
- **`unproject` takes `inverse` as a flag** from the catalogue entry, so a metric model can plug in.
- **The far plane is floored at `MIN_INVERSE = 0.1`**, a 10:1 depth range. Without it a zero pixel makes
  the reciprocal unbounded, and the visible scene shrinks to a speck.
- **Points are offset in clip space and scaled by `w`**, so they keep a constant size on screen. Without
  depth testing the back paints over the front and the result looks like fog.
- **Orbiting rewrites 48 bytes of uniform**, not the multi-megabyte cloud.
- **Without a GPU the route shows the depth map** and says the 3-D view needs WebGPU. It warns in the
  LOAD slot before the download, and an E2E spec asserts that path.

---

## 4. Feasibility summary

| Taxonomy task | In-browser? | Recommended model | Best backend | If not |
|---|---|---|---|---|
| **Depth Estimation** | **Shipped**: `/depth` | `onnx-community/depth-anything-v2-small` | WebGPU | DepthPro cut: 1009 MB, so no metric depth |
| **Image Classification** | **Shipped**: `/image-classification` | `Xenova/vit-base-patch16-224` | WebGPU / WASM | - |
| **Object Detection** | **Shipped**: `/object-detection` | `onnx-community/dfine_n_coco-ONNX` | WebGPU | RF-DETR to server |
| **Image Segmentation** | **Shipped**: `/segmentation` (semantic) | `Xenova/segformer-b0-finetuned-ade-512-512` | WebGPU | Mask2Former / OneFormer to server |
| **Image to Text** | **Cut**: 482 MB at its cheapest | `onnx-community/Florence-2-base-ft` | - | GOT-OCR to server; SmolVLM is [Image-Text-to-Text](multimodal.md) |
| **Video Classification** | **Shipped**: `/video-classification`, frame-level baseline | CLIP over sampled frames | WebGPU / WASM | real video transformers to server |
| **Zero Shot Image Classification** | **Shipped**: `/zero-shot-image-classification` | `Xenova/clip-vit-base-patch32` | WebGPU / WASM | - |
| **Mask Generation** | **Shipped**: `/mask-generation` | `Xenova/slimsam-77-uniform` | WebGPU / WASM | SAM-HQ, SAM 3, Grounded SAM to server |
| **Zero Shot Object Detection** | **Shipped**: `/zero-shot-object-detection` | `Xenova/owlv2-base-patch16-ensemble` | WebGPU (OWLv2 has no working WASM path) | LLMDet to server |
| **Image Feature Extraction** | **Shipped**: `/image-features` | `Xenova/dinov2-small` | WebGPU / WASM | - |
| **Keypoint Detection** | **Shipped**: `/pose` | `dfine_n_coco` + `vitpose-base-simple` | WebGPU / WASM | Sapiens2, SuperPoint to server |
| **Image to Image** | **Shipped**: `/super-resolution`, SR only | `Xenova/swin2SR-classical-sr-x2-64` | WebGPU / WASM | editing / img2img diffusion to server |
| **Image to 3D** | **Shipped**: `/image-to-3d`, depth-to-cloud only | Depth Anything V2 plus WGSL | WebGPU | Zero123++ and full reconstruction to server |
| **Background Removal** | **Shipped**: `/background-removal` | `Xenova/modnet` (Apache-2.0) | WebGPU / WASM | RMBG-1.4 offered, non-commercial licence |
| **Text to Image** | No | - | - | server API |
| **Image to Video** | No | - | - | server API |
| **Unconditional Image Generation** | No | - | - | server API |
| **Text to Video** | No | - | - | server API |
| **Text to 3D** | No | - | - | server API |
| **Video to Video** | No | - | - | server API |

Rule of thumb: every "no" is a diffusion model, and every "yes" has no sampling loop. The number of
inferences is not the test, because `/super-resolution` runs one pass per tile.

---

## 5. Memory and performance notes

- **One model live at a time.** `/pose` is the exception (§3.10). Null the reference, then
  `await model.dispose()`. There is no `torch.cuda.empty_cache()`, so disposing is the whole mechanism.
- **Resolution is the throttle, not the model.** Downscale the frame before inference, and draw the
  boxes on the full-size canvas.
- **Encode once, decode many.** Three routes do it: `/zero-shot-image-classification`
  (`src/vision/zeroshot/`, §3.5), `/mask-generation` (`src/vision/sam/`, §3.7) and
  `/video-classification`, which reuses the zero-shot text cache (§3.11).
- **Warm up on load.** The first inference compiles WebGPU shaders. On a detector that takes 2 to 4
  seconds.
- **Weights cache after the first download.** `model/cache.ts` probes that cache, so the picker can say
  the model is cached. The page still waits for a click on LOAD.
- Frame queues, backend gating and re-deriving controls are in
  [`docs/modules/vision.md`](../modules/vision.md).

---

## 6. Reference

- **Transformers.js pipelines used here**: `depth-estimation`, `image-classification`,
  `object-detection`, `image-segmentation`, `zero-shot-object-detection`, `image-feature-extraction`,
  `background-removal`, `image-to-image`. `/zero-shot-image-classification`, `/video-classification`,
  `/mask-generation` and `/pose` use an engine with model classes instead.
- **Raw WGSL** for one thing: `/image-to-3d`'s point cloud (`webgpu/shaders/points.wgsl` and
  `webgpu/pointRenderer.ts`), the only render pipeline in the repo.
- **Standards**: [`model-page-pattern.md`](../standards/model-page-pattern.md),
  [`model-visualization.md`](../standards/model-visualization.md) and
  [`adding-a-model.md`](../guides/adding-a-model.md) §8.
- Model recommendations come from a companion collection of Python notebooks, a separate project and not
  a dependency of this repo.
