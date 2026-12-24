# NLP (`src/text/`)

Routes: `/text-classification`, `/token-classification`, `/zero-shot-classification`, `/fill-mask`,
`/question-answering`, `/text-features`, `/sentence-similarity`, `/translation`, `/summarization`,
`/text-generation`, `/text-ranking`.

This page holds the rules. Model tables, sizes and the shipping record are in
[`docs/roadmaps/nlp.md`](../roadmaps/nlp.md).

## Module shape

- **A generic worker carries every single-pipeline task.** `pipeline.worker.ts` wraps the pure
  `engine.ts`, and the task travels in the `load` message. Task hooks are thin wrappers over
  `useTextPipeline`.
- **Two tasks own a worker.** `/question-answering` (`text/qa/`) is not a plain `pipeline()` call.
  `/text-generation` (`textgen.worker.ts`) streams, and the task that owns a loop owns its worker.
- **There is no decode or transport step.** The input is a string, and a string crosses
  `postMessage` as itself. A `RawImage` does not, and a `Tensor` throws.
- **`feature-extraction` returns a `Tensor`, which refuses to be cloned**
  (`#<_Tensor> could not be cloned`). The engine flattens every result through
  `model/serialize.ts`. Vector arithmetic is in `model/similarity.ts`. Both are shared with vision.
- **Nothing is debounced.** Typing is INPUT and only GENERATE spends. A debounced auto-run spends
  an inference on every pause.

## Catalogue and precision

- **Every entry carries measured `bytes` for each backend it supports.** `loadOpts()` asks for fp16
  on WebGPU, which is roughly double the q8 size. `just fe-e2e-models` checks the numbers against
  the Hub.
- **Do not use `q4` for an encoder.** On every encoder measured, `model_q4.onnx` is larger than
  `model_quantized.onnx` (distilbert-sst-2: 118.9 MiB against 64.5 MiB). `q4f16` usually is too.
  4-bit is a decoder format.
- **There is no `textLoadOpts()`.** No single precision suits the family: q8 on WebGPU is right for
  a seq2seq summarizer and wrong by default for a 22 MB embedder. Pin per entry in `dtypes`, and say
  in the comment whether the pin is a **measurement or a precaution**.
- **Read what a checkpoint was fine-tuned for before you add it.** A base encoder on a
  classification page emits `LABEL_0` / `LABEL_1` from randomly initialised weights. The answer is
  confident and meaningless, and nothing fails.
- **Check the fields a pipeline populates, not only that the task is in `SUPPORTED_TASKS`.** An
  optional field in a `.d.ts` can be `undefined` on every run. See
  [Character offsets](#character-offsets-and-highlights).
- **Gate a heavy entry by size, never by model id.** `isHeavyDownload` in `model/size.ts` gives
  BART-large-MNLI (816 MB on WebGPU) a second opt-in. A page may ship such an entry when its floor
  is light. This one's floor is 26 MB.

## Quantized decoders on WASM

- **A quantized decoder from an older `Xenova/*` export cannot open a WASM session** on the ONNX
  Runtime bundled with Transformers.js 4.2.0. The error is
  `qdq_actions.cc:137 … Missing required scale: …_merged_0_scale`. Whisper, Donut, Marian, BART and
  GPT-2 all hit it.
- **It is a property of the export, not of the architecture.** GPT-2 is decoder-only.
  SmolLM2-360M has `tie_word_embeddings: true`, and its q8 build runs on WASM. The older builds
  fuse the embedding matmul into `MatMulNBits` with a merged scale the provider cannot find.
- **For a new entry, try q8 first.** If the session fails naming a `*_merged_0_scale`, pin the graph
  that holds the embeddings to fp32, or find a newer export.
- **Every seq2seq entry references `SEQ2SEQ_WASM_DTYPES`** in `model/backend.ts` (encoder q8,
  decoder fp32), and `asrLoadOpts` is built on it. Do not copy the
  literal. It takes a Marian pair from 101 MiB to 258.5 MiB.
- **The fp32 pin needs a multi-graph model.** GPT-2 has one graph and its only unquantized build is
  500 MB, so it has no CPU path. DistilBART's pinned size is 742.8 MB, so it has none either.
- **Only a real browser load catches this.** Unit tests mock the runtime, the mocked E2E run loads
  no weights, `fe-e2e-models` only confirms the files exist, and the same call loads under
  `onnxruntime-node`.
- **A build with a legacy file name is reachable.** `model_file_name` passes through `pipeline()`,
  via `MODEL_SESSION_CONFIG[DecoderOnly]`'s `{ model: options.model_file_name ?? 'model' }`.
- **Use `pickBackendForF16()` in a worker when the resolved precision may be f16.** Plain
  `pickBackend()` sends a machine without `shader-f16` to a GPU that loads the weights, reports
  `ready` and fails on the first operator of every run. The picker asks the same question through
  `useBackendProbe({ requireShaderF16: true })`. An entry with an f16 GPU path and a CPU fallback
  needs both, because its row stays enabled.

## Character offsets and highlights

- **Transformers.js 4.2.0 returns no character offsets.** Tokenizers have no
  `return_offsets_mapping`. `question-answering` and `token-classification` declare `start` / `end`
  as optional and never fill them (`// TODO add start and end?`). `result.start` type-checks and is
  `undefined`, so every span is dropped and the page looks like a model that found nothing.
- **Slice the user's string. Never rebuild text from tokens.** Joined subwords lose whitespace, and
  the highlight lands a character or two off. The tests assert that all of `highlight()`'s slices
  concatenate to the input **exactly**.
- **`wordPieceOffsets()` (`text/offsets.ts`) returns `null` rather than guessing.** Use it when you
  own the tokenizer and have a complete piece list. An `[UNK]`, a lowercasing tokenizer or an
  accent-stripping normaliser breaks the walk. The fallback is "no highlight, answer quoted".
- **Read `tokenizer_config.json` before you ship an entry that highlights.** The walk is safe only
  for cased checkpoints (`do_lower_case: false`, `strip_accents: null`).
- **`locateEntities()` (`text/highlight.ts`) places entities from the pipeline's output**, which has
  gaps because it skips every `O` token. It must do three things:
  - Walk **forward**. `indexOf` from zero marks the first mention of a repeated name twice.
  - Match with flexible whitespace on a retry. WordPiece decodes `Jones-Smith` as `Jones - Smith`.
  - Merge **contiguous** same-label spans, because "Priya Raman" comes back as `P` + `##riya Raman`.
    Do not merge across whitespace, or "Berlin Munich" becomes one LOC.
- **Report what cannot be drawn.** An entity that cannot be placed is named on screen. Overlapping
  spans go to `dropped` and the component says so. Picking one quietly shows a range that no model
  proposed.
- **Every span shows its type as visible text, not colour alone.** The four `--entity-*` hues pass
  the colour-vision check (worst ΔE 6.9) only with a second encoding, and no 5-hue subset passes.
  So `MISC` and `DATE` share slot 4, and an unknown type renders neutral.

## `/text-classification`

- **Pass `ScoreList` the full label set.** It refuses to render a single row, because "POSITIVE"
  looks the same at 0.99 and at 0.51. It states a near-tie in words.
- **The head-to-head is a second LOAD, not a toggle.** It is a second download and a second model in
  memory, so the page quotes the cost before the click.
- **Choose samples on which the three models disagree.** A sample that every model gets right
  demonstrates nothing.
- **`just fe-e2e-text` asserts a known label on a known sentence.** "A ranked list appeared" passes
  with a broken tokenizer. It pins the head-to-head by structure (SST-2 has two classes, FinBERT
  three), because neither model promises that the rankings differ.

## `/token-classification`

- **`aggregation_strategy: "simple"` is pinned in the engine** (`pinnedArgs()`), not passed by the
  hook. Without it "Wellington" comes back as `Well` / `##ing` / `##ton` and the page paints three
  highlights across one word.
- **Redaction is a pure derivation over spans in hand.** Toggling it, or the types it removes, runs
  nothing.
- **`just fe-e2e-text` asserts each mark's exact text, not a count.** A count passes while every
  highlight sits two characters to the left.

## `/question-answering`

- **Do not use `context.indexOf(answer)`.** On the page's own sample the passage says
  `general-purpose compute shaders`, but the tokenizer decodes it as
  `general - purpose compute shaders`, so the search returns -1. The correct slice is
  [213, 244). A search also takes the first of two mentions.
- **`QaAnswer` keeps `text` (sliced) and `decoded` (the tokenizer's) apart**, so tests can assert the
  difference.
- **`qa/select.ts` transcribes the pipeline's span choice. Do not improve it.** It keeps the same
  masking, two softmaxes, and `p(start)·p(end)` over every `i ≤ j`. CLS stays in the softmax
  denominator before its score is zeroed. There is no maximum answer length: HF's Python caps at 15
  tokens, and a cap changes the unsure answers. It matched the pipeline to six decimals on nine
  question and passage pairs.
- **The page must say that the model cannot abstain.** SQuAD 1.1 heads always answer, and the squad2
  checkpoints have no ONNX export. The note is in OUTPUT's description, so it is on screen before the
  first answer. It is keyed off `QaModel.canAbstain`, and a test pins the copy.
- **Always show the score, but it is not an "I know this" signal.** Asked "Who won the 1998 World
  Cup?" of the Eiffel Tower passage, the model answers "Gustave Eiffel" at **0.94**. That sample
  ships as the demonstration.
- **`just fe-e2e-qa` asserts a character range, not a string.** A string check passes while the page
  marks the second mention of a name.

## `/zero-shot-classification`

- **N labels cost N forward passes.** The pipeline loops over the hypotheses and does not batch. The
  pass count sits beside GENERATE and is derived from the label list as it is edited, so editing
  spends nothing.
- **Labels are bare nouns, deduplicated case-insensitively** (`text/zeroShot.ts`). A repeated label
  is a second pass that returns the same logits.
- **Send the hypothesis template on every run and show it.** The pipeline otherwise applies
  `"This example is {}."` without telling you. The template is INPUT, and OUTPUT repeats the one that
  was used.
- **Refuse a template without `{}`** (`templateProblem()`). Every label would compose to the same
  hypothesis, so the ranking would be arbitrary while the bar chart looks ordinary.
- **`multi_label` cannot re-derive.** Single-label is one softmax across the labels' entailment
  logits. Multi-label is entailment against contradiction per label. Flipping it runs nothing, and
  the next GENERATE is a real second inference.
- **One label is always scored independently**
  (`softmaxEach = multi_label || labels.length === 1`). The page says so, because a lone 1.00 would
  read as certainty.
- **Check that a new NLI head declares `entailment` in `label2id`.** The pipeline otherwise falls
  back to index `2` with a console warning. The right index is 1 for DeBERTa-xsmall, 0 for MobileBERT
  and DistilBERT, and 2 for BART. The result is a confident list in the wrong order.
  `just fe-e2e-models` checks the mapping.
- **`just fe-e2e-zeroshot-text` is the only guard on the template.** It asserts a known ranking, then
  re-runs under a bare `{}` and asserts that the **scores move**. It does not assert a changed
  ranking, which the model does not promise.

## `/fill-mask`

- **A base model is the right model here.** Masked language modelling is the objective these encoders
  were trained on, so the head is real.
- **Never write `[MASK]` in code.** RoBERTa uses `<mask>`. `text/mask.ts` takes the token as an
  argument. `FillMaskModel.maskToken` lets the page insert it before the download. The engine
  reconciles it with the loaded tokenizer's `mask_token` and puts a note on screen if they differ.
  `MASK_TOKENS` is derived from the catalogue.
- **A wrong mask token fails loudly**: `Mask token (<mask>) not found in text.`
- **A second mask fails silently.** The pipeline fills the first and drops the rest: "The `[MASK]` of
  France is `[MASK]`." comes back as "the border of france is.". The route accepts **exactly one**
  and puts the reason on the trigger.
- **A model change rewrites the mask in the box, and says so.** The user's sentence is the part to
  keep.
- **Splice the filling into the user's string. Never render the pipeline's `sequence`.** It is a
  `tokenizer.decode(…)`, so an uncased model rewrites what was typed.
- **Trim fillings, then drop duplicates.** Byte-level BPE leaves a leading space (` Paris`), and
  trimming can put two token ids on one label, which `ScoreList` uses as its row key.
- **Bias probes come in pairs, inside one batched GENERATE.** Two prompts differ by one word. The
  framing (evidence about the corpus, not the world) is part of the result.
- **`just fe-e2e-fillmask` asserts *paris* on BERT and RoBERTa, never on DistilBERT**, which does not
  know it even at fp32. The RoBERTa half is the test, because a hard-coded `[MASK]` cannot pass it.

## `/text-features` and `/sentence-similarity`

- **Two routes, one engine, one catalogue, one hook.** They are separate Hub tags and separate
  questions.
- **Pooling is catalogue data (`EmbedModel.pooling`).** It is mean for all-MiniLM, all-mpnet and
  Nomic, and **CLS** for BGE and gte-modernbert. The wrong pooling returns a vector of the right
  width that ranks plausibly and is wrong.
- **`EmbedModel.upstream` names the repo whose `1_Pooling/config.json` is the authority.** The
  `Xenova/*` mirrors do not publish that file, so it cannot be read at load. `just fe-e2e-models`
  fails on a mismatch.
- **`normalize: true` is pinned in the engine**, because every consumer compares by cosine.
- **Assert a spread, not a threshold.** Without pooling or normalisation every similarity lands near
  0.9, and "above 0.5" still passes. `just fe-e2e-embed` asserts the gap between a paraphrase (~0.62)
  and an unrelated pair (~0.02).
- **`toVector` throws on an unpooled `[1, T, D]` tensor.** Row 0 is a real vector and would rank.
- **Report what truncation cost. Do not imply it is free.** Four of the five entries are not
  Matryoshka-trained (their prefix dimensions were not optimised to stand alone). `truncate()` returns
  `kept`, the fraction of the length the prefix held. The page shows `‖v‖ = 1.000` at every width as
  proof of renormalisation. Truncation re-derives and spends nothing.
- **Name a task prefix by use** (`EmbedModel.prefixes`: `symmetric`, `query`, `document`), and show
  the composed string before the click. `nomic-embed-text-v1.5` needs one.
- **Cache embeddings by the exact composed string, never by a hash.** A collision would serve another
  sentence's vector with nothing failing. The prefix is part of the key. A model change clears the
  cache.

## `/translation`

- **A pair is a model.** A Marian checkpoint carries its direction, and `tr(text)` takes no language.
  The direction control is a model selector in SELECT, and switching it is another ~209 MB download.
- **`useTranslate` takes no language argument.** A hook that accepted `{ from, to }` and dropped them
  would keep translating the old way and look correct.
- **`just fe-e2e-translate` asserts the reverse pair on the same page.** Only that catches a control
  that changed the label and not the checkpoint.
- **Every pair warns about its size**, because `sizeEstimate` keys `large` off the bigger download
  (271 to 289 MB on WASM). A test pins this.
- **Compare with NLLB per pair, not by catalogue total.** One pair is about an eighth of NLLB
  (1.76 GB at fp16). The six pairs sum to 1.6 GB, which misreads as an argument against the design.

## `/summarization`

- **Keep `dtypes: { webgpu: "q8" }` on DistilBART.** q8 on WebGPU is 283.9 MB and opens. fp16 is
  563.6 MB, over the bar. A test asserts the pin.
- **Keep `Xenova/t5-small` as the default.** It is the only entry with a CPU path. It is a weak
  summarizer, which suits a page about losing to the lead-3 baseline.
- **The lead-3 baseline is OUTPUT's empty state.** It needs no model, so it renders from `idle` and
  `output-empty` stays present.
- **`text/lead3.ts` returns offsets and slices, never a rebuild.** Its splitter gets "Dr. Smith"
  wrong, and the page and a test say so.
- **Capture the summary and the baseline from the same article inside the run.** Editing the box
  afterwards moves neither.
- **The faithfulness check borrows `/zero-shot-classification`'s cheapest model** (27 MB on CPU), with
  its own opt-in and LOAD. It runs one pass **per sentence**, because an aggregate hides one
  fabricated clause.
- **The faithfulness check must pass `hypothesis_template: "{}"`.** It also states its caveat: MNLI
  premises are single sentences, so an article is out of distribution and truncated at 512 tokens.
- **`max_new_tokens` and `min_length` change the generation**, so editing them spends nothing and the
  next GENERATE is a real inference.
- **GPU latency is not measured.** `just fe-e2e-summarize` logs it and does not assert it.

## `/text-generation`

- **Stream through the shared envelope.** `partial` carries the text so far against the request id,
  and `useModelWorker` drops a partial whose request has settled. `TextGenPartial` has no stage
  union, because a text-only decoder has no encode phase.
- **Every decoding control is INPUT and cannot re-derive.** Changing temperature, `top_p`, `top_k`,
  greedy or the repetition penalty runs nothing, and the page says the next GENERATE is real.
- **Under greedy, disable the sampling knobs and do not send them.** Transformers.js warns on a
  sampling parameter in a greedy run, and the user cannot see that warning.
- **`just fe-e2e-textgen` asserts that greedy, run twice, is byte-identical.** Only that proves the
  decoding parameters reach the model. It does not assert that the comparison's halves differ,
  because low-temperature sampling can reproduce the greedy path.
- **`/playground` is not this task's page.** It is **GPU Playground** under **Theory**.
  `categoryForPath("/playground")` is `"Theory"`, and a test pins it.

## `/text-ranking`

- **BM25 and RRF need no model** (`text/bm25.ts`, `text/rrf.ts`). `k1`, `b` and RRF's `k` re-score
  from a held index on the main thread, and BM25 ranks before any download.
- **Two actions spend, and the page states both counts first.** Embedding the corpus is N passes,
  once. A search is one pass for the query plus one **per rerank candidate**. A cross-encoder scores
  query and document together, so it cannot be precomputed. That is why it reranks a shortlist of 20
  (`RERANK_TOP_K`).
- **A cross-encoder needs no engine arm.** It is `text-classification` with a `{ text, text_pair }`
  input, which `TextInput` already describes.
- **Use `combineProgress` for a load spread over two workers.** Each worker has its own progress
  table, so either bar alone fills to 100% and restarts. It divides by the entry's measured combined
  size, a constant, so the percent only rises.
- **Do not add a `Promise.allSettled` teardown here.** `/pose` needs one because one worker owns both
  models. Here each worker disposes and terminates alone, so one failure cannot reach the other.
- **RRF rewards first in one list over second in both.** `1/(k+r)` is convex. At `k=60` first plus
  third scores 0.032796, and second plus second scores 0.032787. `rrf.test.ts` pins the order.
- **At q8 an embedding depends on the batch it was embedded in.** With the page's pattern (corpus as
  one batch, query alone) a decoy scores 0.4556 and the right answer 0.4459. In one batch they score
  0.4394 and 0.4538. Choose an E2E sample with the page's own call pattern.
- **Keep the q8 pin on `mixedbread-ai/mxbai-rerank-xsmall-v1`.** The repo has no fp16 build, so
  WebGPU's default 404s. It is a missing file, not a precision choice.
- **The sample corpus makes the stages disagree.** `just fe-e2e-rank` asserts that BM25 does **not**
  find the planted answer while the dense and reranked stages do. Otherwise a page that renders one
  list four times would pass.
