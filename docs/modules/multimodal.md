# Vision-language models (`src/multimodal/`)

Routes: `/image-text-to-text`, `/visual-question-answering`, `/video-text-to-text`.

The third modality on the Transformers.js path, and the first **streaming** one. Same
shape as `src/audio/` and `src/vision/` — a pure `engine.ts` owing the same three
behaviours, a thin `vlm.worker.ts` around it, a `client.ts`, and `useVlm` over
`useModelWorker`. See [`docs/roadmaps/multimodal.md`](../roadmaps/multimodal.md).

- **There is no `image-text-to-text` pipeline in 4.2.0.** `SUPPORTED_TASKS` has 25 entries
  and that is not one, so the worker drives `AutoModelForImageTextToText` + `AutoProcessor`
  directly. This is the **third** page planned around a pipeline that could not carry it —
  MusicGen needed `MusicgenForConditionalGeneration`, Florence-2 needed
  `Florence2ForConditionalGeneration` because `image-to-text` resolves via
  `AutoModelForVision2Seq`, whose registry has no `florence2`. **Check `SUPPORTED_TASKS`
  before planning a page around a pipeline**, not after.
- **`q4f16` via `vlmLoadOpts()`, never a literal in a worker** (`asrLoadOpts` is the
  precedent). `loadOpts()`'s fp16 is 514 MB for SmolVLM-256M against 189 MB at q4f16.
  `Dtype` gained `q4f16`/`q4` and `BYTES_PER_PARAM` gained an entry for each — a widened
  `Dtype` without them renders **"NaN MB"** on a real page with nothing failing on the way
  there.
- **A q4f16 size estimate is wrong, and worse the smaller the model is.** SmolVLM-256M's
  `embed_tokens_q4f16.onnx` is 56.8 MB — *the same size as its fp16 build*, because the
  embedding table is not 4-bit quantized at all, and that is 30% of the download. Every VLM
  entry carries **measured `bytes`**, re-checked against the Hub by `just fe-e2e-models`.
  Two related traps: Qwen3-VL keeps its weights in external `.onnx_data` files (summing
  only the `.onnx` stubs measures a 1373 MB model at 1.2 **MB**), and the roadmap's
  Qwen2-VL-2B is 2668 MB at q4f16, not the ~1.1 GB it quoted.
- **`ModelResponse<TResult, TPartial = never>` gained a `partial` variant** — progress
  *inside* one run, correlated to the request id. Machine A stays `ready`, `running` stays
  an inflight count, and a partial whose request already settled is **dropped** so a late
  chunk cannot repaint a finished answer. The defaulted generic is what made it free: the
  arm is uninhabited for every non-streaming worker, so no existing engine, switch or test
  changed. It is in the shared envelope rather than a private protocol because NLP
  text-generation will need exactly the same thing.
- **`apply_chat_template` is not decoration, and getting it wrong has no error attached** —
  the output is a fluent, confident sentence that does not answer the question. Three
  silent traps: `{ type: "image" }` is a **slot** filled positionally from the image list;
  `add_generation_prompt` is what makes the model *answer* rather than continue the
  question; and `generate` returns **prompt + answer**, so the prompt's tokens are sliced
  off before decoding or the user gets their own question back.
- **512 is SmolVLM's own tile size, not a round number.** Its `preprocessor_config.json`
  sets `do_image_splitting: true` with `max_image_size.longest_edge: 512`, so a 2048px
  input is cut into up to a 4x4 grid **plus a global view** — seventeen encodes for one
  question. Downscaling the source to 512 produces one tile: ~64 image tokens instead of
  over a thousand. The DocVQA page must set its **own** number (a document needs pixels)
  rather than inherit this one — the `/link-prediction` lesson again.
- **The encode gets its own state in OUTPUT**, because the pause before the first token is
  seconds and an unlabelled pause is indistinguishable from a hang. The question is held
  INPUT: typing it, tapping a preset and picking an image all run nothing, and only
  GENERATE spends. The answer is labelled with the question it was **actually** asked,
  captured inside the run so editing the box afterwards cannot relabel a result on screen.
- **One VLM live at a time, no exception** — these are the largest downloads in the app and
  a leaked session ends the tab. Null the reference *first*, then dispose.
- **"Has a GPU" is not the gate — `shader-f16` is.** An adapter without that feature loads
  `q4f16` weights happily, reports `ready`, and then fails on the **first operator** of
  every run (`Program Gather requires f16 but the device does not support it`) — the worst
  outcome available, because the user pays for the download first. `supportsShaderF16()`
  is the real probe and `useBackendProbe({ requireShaderF16: true })` folds it in, so the
  picker disables the row *before* anything is fetched; the page then names the missing
  feature, because "resolved to wasm" is misleading on a machine that plainly has a GPU.
  Found by `just fe-e2e-vlm` on SwiftShader, which is what a runner with no `/dev/dri` gets.
- **Qwen3-VL-2B is deliberately absent, and two of this repo's own documents disagreed
  about it.** At 1373 MB it is past `adding-a-task-page.md` §0's ~1 GB ceiling and past
  `size.test.ts`'s budget, while the roadmap wanted it shipped. The ceiling won; it gets
  its own plan rather than arriving as a side effect. SmolVLM-500M (358 MB) is the second
  rung.
- **`components/Markdown.tsx` silently drops every prop but `{children, className}`**, so a
  `data-testid` handed to it never reaches the DOM. Put the testid on a wrapper, as this
  route does — the now-deleted `/image-to-text` passed one that never resolved.
- **`just fe-e2e-vlm` is the only test that can catch a broken chat template**, and it needs
  a real GPU (the models are WebGPU-only by catalogue declaration). It asserts a **known
  answer on a known image**; "some text appeared" would pass straight through the failure
  this page actually has.
- **Three routes, one engine — and that is the hazard as much as the point.**
  `/image-text-to-text` (a question about a picture), `/visual-question-answering`
  (the same, shaped for a short answer) and `/video-text-to-text` (a frame sampler
  in front of it) share one worker, one `engine.ts`, one `useVlm` and one
  `VlmRun` envelope. Separate routes because the Hub has separate tags and a user
  looking for VQA does not click "Image Text to Text"; the rule that keeps them
  from drifting into three catalogues and three hooks is that **a change one page
  needs belongs in the shared hook, and the other two get it**. A reviewer should
  be able to diff two of the route files and see only the question-shaping
  difference.
- **`/visual-question-answering` downloads nothing new, and its entire mechanism is
  `multimodal/prompt.ts`.** `composePrompt(question, { terse })` returns the exact
  string that will be sent *and* the cap with it — 128 tokens as typed, or the
  question plus `Answer in one word.` at 16. Three things it settles: the terse cap
  is **16, not 1**, because the instruction is the mechanism and the cap is only a
  backstop (truncating mid-word would make the demonstration indistinguishable from
  the scissors); a question that **already asks for brevity is not instructed
  again**, since ordering a small decoder twice makes it answer the instruction;
  and the **composed prompt is on screen before the click and labels the answer
  after it** — a page that rewrites the prompt silently is the
  `hypothesis_template` problem again. The toggle looks like a filter, so it is
  this page's §1.6 hazard: flipping it runs nothing.
- **`/video-text-to-text` is a frame sampler plus an image model, and says so beside
  the result** — a correctness requirement, the same one `/video-classification`
  carries, asserted by an E2E spec. `SmolVLM2-256M-Video-Instruct`, 189.2 MB
  measured, `model_type: smolvlm` (which 4.2.0 defines as a subclass of
  `idefics3` with the processor re-exported unchanged), in its own
  `VIDEO_VLM_MODELS` array — the two pages share the worker and the type, not the
  list.
- **N images, not one, and the widening was strictly additive.** `VlmRun.image`
  became `VlmRun.images`, an **ordered list**, and the chat template grew from one
  `{ type: "image" }` slot to N filled **positionally** — so the count is derived
  from the list's own length at the call site rather than passed beside it. A
  single-image run is a one-element list; `/image-text-to-text`'s own route tests
  are what proved the shipped page unchanged.
- **Frames multiply the tile problem; they do not add to it.** A 640x360 frame is
  five tiles, so eight of them is forty encodes for one question. `MAX_FRAME_SIDE`
  is 512 — the model's own `video_sampling.video_size.longest_edge`, quoted rather
  than inherited from `MAX_INFERENCE_SIDE`. The frame count is the cost dial
  (64 image tokens each, attended over for every generated word), capped at **8**;
  the model's config allows 64, which is a number for a server.
- **Sampling is by count, not by rate, and it is shown.** `multimodal/frames.ts`
  samples the **centre of each of N equal slices** (0 is usually a black frame,
  `duration` is past the last decodable one, and both look like the model ignoring
  the video). That is deliberately *not* `vision/video.ts`'s `frameTimes`, which
  samples at a fixed fps because `/video-classification`'s frames are independent
  passes; here they share one prompt, so eight means eight on a six-second clip and
  a six-minute one. The decode is still `sampleVideo` — it grew a `times` option
  (a **function of the duration**, which only the decoder has read by then) rather
  than a second copy. The filmstrip in OUTPUT is the frames the model was actually
  given: sampling invisibly makes every wrong answer unattributable.
- **The reverse toggle is the one control on these pages that legitimately spends.**
  Feed the frames backwards; if the answer does not change, the model is describing
  a picture rather than reading a sequence — the usual result at this size, and the
  finding rather than the failure. It cannot re-derive (the model must see the other
  order), so flipping runs nothing and the next GENERATE is a real second inference,
  which the page says before the click. The `@slow` spec asserts the **re-run**, not
  a difference in the answer — asserting a difference would pin a property the model
  does not have. Decoding is cached on **(clip, frame count)** and deliberately not
  on order: `useVideoPick` owns that, and the one-object-URL rule with it.
- **`just fe-e2e-videovlm` is the only guard on the multi-image template**, as
  `fe-e2e-vlm` is for the single-image one: N frames out of step with N slots
  produces a fluent answer about the wrong pictures, with no error anywhere. Both
  need a real GPU with `shader-f16`.
