# Routes that were built and then cut for size

Read this before you add a route or a model.

`/text-to-audio` (MusicGen: **599 MB** WASM / **1127 MB** WebGPU),
`/image-to-text` (Florence-2 544 MB, vit-gpt2 482 MB) and
`/document-question-answering` (Donut: 411 MB WebGPU / 597 MB WASM) all shipped,
ran correctly, and were removed. Each failed the same test:
[`adding-a-task-page.md`](../guides/adding-a-task-page.md) §0 question 2 —
**every checkpoint the task has is a several-hundred-megabyte download, with no
lighter entry to fall back on.** Two heavy *entries* went with them: Depth Pro
(1009 MB) off `/depth` and SigLIP 2 (751 MB) off `/zero-shot-image-classification`.

- **A gate is not a substitute for a size that fits.** All three stated the cost,
  downloaded nothing until an explicit click, and had an E2E spec asserting zero
  Hub requests before it. They were cut anyway. Gating makes a heavy entry honest
  *beside light ones*; it cannot rescue a page that is nothing but a heavy entry.
- **§0 is cheap and skipping it is not.** The measurement that condemned each page
  was available before a line was written. Ask the three questions first.
- **The route goes, and so does the row.** The sidebar used to keep every Hub
  row and send the unbuilt ones to a `/tasks/$slug` "on the roadmap" placeholder;
  #59 removed those 15 rows and the placeholder, because the roadmaps had already
  ruled each of them out and the page said otherwise. `taskTaxonomy.test.ts`
  asserts none is listed, so re-adding one needs a route and a smaller model to
  point at. A documented "too heavy, here are the numbers" in the roadmap is
  still a finished piece of work.
- **Rewrite a mechanism rather than deleting it with its subject.** `isHeavy` was
  a Depth Pro id check and is now a size threshold (`HEAVY_MODEL_BYTES`), so the
  `/depth` gate outlived the entry it was written for; `DepthModel.metric` stays
  unset for the same reason. An id check dies with its model and the next heavy
  entry arrives ungated.

**Findings these routes paid for, kept because they outlive them:**

- **Any encoder-decoder whose decoder is quantized cannot open a WASM session** on
  the ORT bundled with 4.2.0 (`qdq_actions.cc:137 … Missing required scale`). ASR
  hit it first; **Donut proved it is not ASR-specific**. Expressed per entry as
  `dtypes: { wasm: { encoder_model: "q8", decoder_model_merged: "fp32" } }`, at
  ~3x the download — the alternative is *no* CPU path. The note lives in
  `model/backend.ts` beside `asrLoadOpts`; generalise that function if a third
  family hits it. **Only a real browser load catches it**: unit tests mock the
  runtime, the mocked E2E run never loads weights, `fe-e2e-models` confirms the
  files exist, and the identical call loads cleanly under `onnxruntime-node`.
- **Check `SUPPORTED_TASKS` before planning a page around a pipeline**, not after.
  Three pages needed a model class instead: MusicGen
  (`MusicgenForConditionalGeneration` — the `text-to-audio` pipeline throws
  "Missing the following inputs: input_ids"), Florence-2
  (`Florence2ForConditionalGeneration` — `image-to-text` resolves via
  `AutoModelForVision2Seq`, whose registry has no `florence2`) and
  `/image-text-to-text` (no such task). Donut was the one that passed the check.
- **A pipeline can hardcode one model's prompt.** `DocumentQuestionAnsweringPipeline`
  bakes in `<s_docvqa><s_question>…</s_question><s_answer>`, so a second
  architecture would be prompted with tokens it has never seen — fluent and
  unrelated, the Florence-2 failure. That is why DocVQA could never have had a
  lighter second entry.
- **Never resize for the model, in both directions.** Donut's processor is
  `do_resize` + `do_thumbnail` + `do_pad` at a fixed 2560x1920 and `thumbnail()`
  **never upscales** — so inference cost was constant and a smaller source was
  *padded*, not enlarged. The plan's resolution slider would have traded
  legibility for no speed at all. `AutoProcessor` reads the model's own config
  and that file *is* the input contract.
- **`components/Markdown.tsx` silently drops every prop but `{children, className}`**,
  so a `data-testid` handed to it never reaches the DOM. Put the testid on a
  wrapper — `/image-text-to-text` does.
- **With both OCR-capable routes gone, OCR has no page.** `/image-text-to-text` is
  the nearest thing, and it is a VLM answering a question rather than a
  transcription. Likewise **there is no metric-depth path** now Depth Pro is cut:
  ZoeDepth has no export.
