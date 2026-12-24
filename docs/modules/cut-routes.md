# Routes that were built and then cut for size

Read this before you add a route or a model.

| Route | Models | Download |
|---|---|---|
| `/text-to-audio` | MusicGen | **599 MB** WASM / **1127 MB** WebGPU |
| `/image-to-text` | Florence-2, vit-gpt2 | 544 MB, 482 MB |
| `/document-question-answering` | Donut | 411 MB WebGPU / 597 MB WASM |

All three shipped, ran correctly, and were removed. Each failed
[`adding-a-task-page.md`](../guides/adding-a-task-page.md) §0 question 2: every checkpoint the task
has is a download of several hundred megabytes, with no lighter entry. Two heavy *entries* went too:
Depth Pro (1009 MB) from `/depth`, and SigLIP 2 (751 MB) from `/zero-shot-image-classification`.

## Rules

- **A gate is not a substitute for a size that fits.** All three pages stated the cost, downloaded
  nothing before a click, and had a spec that asserted zero Hub requests. Gate a heavy entry *beside
  light ones*. Do not build a page that is only a heavy entry.
- **Ask the §0 questions first.** The measurement that condemned each page was available before any
  code was written.
- **The sidebar row goes with the route.** #59 removed 15 rows with no page and their `/tasks/$slug`
  placeholder, and `taskTaxonomy.test.ts` asserts none is listed. Record "too heavy, here are the
  numbers" in the roadmap. That is a finished piece of work.
- **Gate on a size, never on a model id.** An id check dies with its model, and the next heavy entry
  arrives ungated. `/depth`'s gate survived Depth Pro because it reads `HEAVY_MODEL_BYTES`.
  `DepthModel.metric` stays, unset, so a metric model can plug in later.

## Findings that outlive the routes

- **Some quantized decoders cannot open a WASM session** on the ORT bundled with 4.2.0
  (`qdq_actions.cc:137 … Missing required scale`). ASR hit it first, Donut proved it is not specific
  to ASR, and Marian, BART and GPT-2 hit it later. It is a property of the **export**, not of the
  architecture: SmolLM2-360M's q8 build loads.
  - For a seq2seq entry use `dtypes: { wasm: SEQ2SEQ_WASM_DTYPES }`, which is
    `{ encoder_model: "q8", decoder_model_merged: "fp32" }`. It costs about 3x the download, and the
    alternative is no CPU path.
  - **Only a real browser load catches it.** Unit tests mock the runtime, the mocked E2E run loads no
    weights, `fe-e2e-models` finds the files, and the same call loads under `onnxruntime-node`.
- **Check `SUPPORTED_TASKS` before you plan a page around a pipeline.** Three pages needed a model
  class instead:

  | Page | Class | Why the pipeline fails |
  |---|---|---|
  | `/text-to-audio` | `MusicgenForConditionalGeneration` | `text-to-audio` throws "Missing the following inputs: input_ids" |
  | `/image-to-text` | `Florence2ForConditionalGeneration` | it resolves through `AutoModelForVision2Seq`, whose registry has no `florence2` |
  | `/image-text-to-text` | `AutoModelForImageTextToText` | the task does not exist |

- **A pipeline can hardcode one model's prompt.** `DocumentQuestionAnsweringPipeline` bakes in
  `<s_docvqa><s_question>…</s_question><s_answer>`. A second architecture would get tokens it has
  never seen and answer fluently about nothing, so DocVQA could not have a lighter entry.
- **Never resize for the model, in either direction.** `AutoProcessor` reads the model's own config,
  and that file is the input contract. Donut always sees 2560x1920, and its `thumbnail()` **never
  upscales**: a smaller source is padded, so it loses legibility and saves no compute.
- **`components/Markdown.tsx` drops every prop except `{children, className}`.** A `data-testid`
  passed to it never reaches the DOM. Put the test id on a wrapper.
- **OCR has no page.** `/image-text-to-text` is the nearest, but it answers a question and does not
  transcribe. **There is no metric-depth path** either: ZoeDepth has no export.
