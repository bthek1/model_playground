# Vision-language models (`src/multimodal/`)

Routes: `/image-text-to-text`, `/visual-question-answering`, `/video-text-to-text`.

`engine.ts` is pure, `vlm.worker.ts` wraps it, `client.ts` talks to it, and `useVlm` sits over
`useModelWorker`. The shared engine rules are in [`audio.md`](audio.md). Model tables and
measurements are in [`roadmaps/multimodal.md`](../roadmaps/multimodal.md).

## One engine, three routes

- The routes share one worker, one `engine.ts`, one `useVlm` and one `VlmRun` envelope. They are
  separate because the Hub has separate tags.
- **A change one page needs goes in the shared hook, and the other two get it.** A diff of two route
  files should show only how the question is shaped.
- **One VLM live at a time, with no exception.** A leaked session ends the tab. Null the reference
  first, then dispose.

## Loading and precision

- **There is no `image-text-to-text` pipeline in 4.2.0.** The worker drives
  `AutoModelForImageTextToText` and `AutoProcessor` directly.
- **Use `vlmLoadOpts()` for `q4f16`, never a literal in a worker.** `loadOpts()`'s fp16 is 514 MB for
  SmolVLM-256M, against 189 MB.
- **Give every new `Dtype` a `BYTES_PER_PARAM` entry.** Without one, the page shows **"NaN MB"** and
  nothing fails.
- **Every VLM entry carries measured `bytes`.** A q4f16 estimate is wrong, and worse for a smaller
  model: SmolVLM-256M's `embed_tokens_q4f16.onnx` is 56.8 MB, the same as its fp16 build, and is 30%
  of the download. `just fe-e2e-models` re-checks the numbers.
- **Count external `.onnx_data` files.** Qwen3-VL keeps its weights there. The `.onnx` stubs alone
  measure a 1373 MB model at 1.2 **MB**.
- **The gate is `shader-f16`, not "has a GPU".** An adapter without it loads `q4f16` weights, reports
  `ready`, then fails on the **first operator** of every run (`Program Gather requires f16 but the
  device does not support it`). The user has already paid for the download.
  `useBackendProbe({ requireShaderF16: true })` disables the row first. The page names the missing
  feature, because "resolved to wasm" misleads on a machine that has a GPU.

## Prompting

- **A wrong chat template raises no error.** The output is a fluent sentence that does not answer the
  question. Three silent traps:
  - `{ type: "image" }` is a **slot**, filled by position from the image list.
  - `add_generation_prompt` makes the model answer instead of continuing the question.
  - `generate` returns **prompt + answer**. Slice off the prompt's tokens before decoding.
- **`VlmRun.images` is an ordered list.** Derive the slot count from its length. Do not pass a count
  beside it. A single-image run is a one-element list.
- **`MAX_INFERENCE_SIDE` is 512 because that is SmolVLM's tile size.** Its config sets
  `do_image_splitting: true` with `max_image_size.longest_edge: 512`, so a 2048px image becomes up to
  a 4x4 grid **plus a global view**: seventeen encodes. At 512 it is one tile, about 64 image tokens
  instead of over a thousand. A new page sets its own number from its model's config.

## Streaming and the page

- **Streaming uses the shared envelope's `partial` variant** (`ModelResponse<TResult, TPartial = never>`).
  Machine A stays `ready` and `running` stays an inflight count. A partial whose request has settled
  is **dropped**, so a late chunk cannot repaint a finished answer.
- **The encode has its own state in OUTPUT.** The pause before the first token is seconds, and an
  unlabelled pause looks like a hang.
- The question is held INPUT. Typing it, tapping a preset or picking an image runs nothing.
- **Label the answer with the question that was asked**, captured inside the run, so a later edit
  cannot relabel a result.
- Put a `data-testid` on a wrapper around `components/Markdown.tsx`, which drops it.

## `/visual-question-answering`

It downloads nothing new. `composePrompt(question, { terse })` in `multimodal/prompt.ts` returns the
exact string and its token cap: 128 as typed, or 16 with `Answer in one word.` added.

- **The terse cap is 16, not 1.** The instruction is the mechanism and the cap is a backstop. Cutting
  a word in half would look the same as obeying.
- **Do not instruct a question that already asks for brevity.** A small decoder told twice answers the
  instruction.
- **Show the composed prompt before the click, and label the answer with it after.**
- The toggle looks like a filter, but flipping it runs nothing.

## `/video-text-to-text`

- **The page says, beside the result, that it is a frame sampler plus an image model.** This is a
  correctness requirement, and an E2E spec asserts the copy.
- **Its model is in `VIDEO_VLM_MODELS`.** The pages share the worker and the type, not the list.
- **Frames multiply the tile cost.** A 640x360 frame is five tiles, so eight frames are forty encodes.
  `MAX_FRAME_SIDE` is 512, from the model's own `video_sampling.video_size.longest_edge`.
- **The frame count is capped at 8.** Each frame is 64 image tokens, attended over for every generated
  word. The config allows 64 frames, which is a number for a server.
- **Sample by count, not by rate.** `multimodal/frames.ts` takes the **centre of each of N equal
  slices**. Time 0 is often black and `duration` is past the last decodable frame, and both look like
  the model ignoring the video. `vision/video.ts`'s `frameTimes` samples at a fixed fps because its
  frames are independent passes.
- `sampleVideo` does the decode. Its `times` option is a **function of the duration**, which only the
  decoder knows.
- **Show the sampled frames in OUTPUT.** Otherwise nobody can explain a wrong answer.
- **The reverse toggle spends.** The model must see the other order, so flipping runs nothing and the
  next GENERATE is a second inference. The page says so first. At this size the answer usually does
  not change, so the spec asserts the **re-run**, not a different answer.
- **`useVideoPick` caches the decode on (clip, frame count), not on order.** It also owns the
  one-object-URL rule.

## Testing

- **`just fe-e2e-vlm` is the only guard on the single-image template**, and `just fe-e2e-videovlm` on
  the multi-image one. If N frames and N slots do not match, the model answers fluently about the
  wrong pictures.
- Both assert a **known answer on a known input**, and both need a real GPU with `shader-f16`. A
  runner with no `/dev/dri` gets SwiftShader, which lacks it.
