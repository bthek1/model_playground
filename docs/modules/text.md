# NLP (`src/text/`)

Routes: `/text-classification`, `/token-classification`, `/zero-shot-classification`, `/fill-mask`, `/question-answering`, `/text-features`, `/sentence-similarity`, `/translation`, `/summarization`, `/text-generation`, `/text-ranking`.

The fourth modality on the Transformers.js path, and **the cheapest module in the
app, for a reason worth knowing before planning a page**: there is no text
equivalent of `audio/io.ts` or `vision/image.ts`. The input is already a string,
so there is no decode step, no preprocessing and no transport problem — a
`RawImage` does not survive `postMessage` and a `Tensor` throws outright, while a
string crosses as itself. That absence is why `/text-classification` is the
category's first page rather than a more impressive one. Same shape as the other
three: one generic worker per modality (`pipeline.worker.ts`, task in the `load`
message), a pure `engine.ts` owing the same three behaviours, a `client.ts`, and
thin task hooks over `useTextPipeline`. See [`docs/roadmaps/nlp.md`](../roadmaps/nlp.md).

- **`/question-answering` is the category's first route that does not ride the
  generic worker, and the reason is a finding worth carrying forward.** The plan
  was written around `question-answering` being in `SUPPORTED_TASKS` and
  returning `{ answer, score, start, end }` with **character** offsets. It is in
  `SUPPORTED_TASKS` — and it returns `{ answer, score }`. `start` and `end` are
  declared *optional* in its types and **never populated**, past a literal
  `// TODO add start and end?` in the pipeline's own source;
  `token-classification` has the same unwritten TODO in the same place, and
  Transformers.js 4.2.0 has no `return_offsets_mapping` anywhere. So a caller
  reading `result.start` type-checks cleanly and gets `undefined` at runtime.
  **Check the fields a pipeline actually populates, not only that the task
  exists** — an optional field in a `.d.ts` is a claim about the type, not about
  the runtime. This is the fourth page planned around a pipeline that could not
  carry it, after MusicGen, Florence-2 and `/image-text-to-text`.
- **Owning the span means owning the alignment** (`text/offsets.ts`), and it is
  the page's whole correctness surface. `wordPieceOffsets` walks the tokenizer's
  pieces along the passage and returns one character range each — and **returns
  `null` rather than guessing** on any mismatch (`[UNK]`, a lowercasing
  tokenizer, an accent-stripping normaliser). The honest fallback is "no
  highlight, answer quoted": a near-miss mark lands beside the word it means and
  reads as a styling bug. It is safe for this category's *cased* checkpoints
  (`do_lower_case: false`, `strip_accents: null`) — a property of the checkpoint,
  so read its `tokenizer_config.json` before shipping an entry that highlights.
- **`context.indexOf(answer)` is not a shortcut, it is wrong on the page's own
  sample.** Asked what WebGPU supports that WebGL does not, the model answers
  `general-purpose compute shaders`; the tokenizer decodes those same ids as
  `general - purpose compute shaders`, which does not occur in the passage, so a
  substring search returns **-1**. Slicing [213, 244) returns the passage's
  characters, hyphen intact. A search also takes the *first* occurrence, which on
  a passage naming someone twice highlights the wrong one. `QaAnswer` keeps
  `text` (sliced) and `decoded` (the tokenizer's) as separate fields so the
  difference is asserted rather than assumed.
- **`qa/select.ts` is a deliberate transcription of the pipeline's span choice**,
  not an improvement: same masking, same two softmaxes, same `p(start)·p(end)`
  sweep over every `i ≤ j`, **no maximum answer length** (HF's Python caps at 15
  tokens; Transformers.js does not, and a cap changes the answer on exactly the
  unsure questions this page is about), and CLS left in the softmax denominator
  before its score is zeroed. Measured against the pipeline on nine
  question/passage pairs: same answer, same score to six decimals, all nine — so
  the offsets were added without the answers moving.
- **The model cannot abstain, and the page says so as a requirement, not a
  footnote.** SQuAD 1.1 heads always answer; the squad2 checkpoints that can
  decline have **no ONNX export**, so it is unavailable rather than unshipped.
  The note lives in OUTPUT's *description* rather than beside the result, so it
  is on screen before the first answer — a caveat that arrives only once you
  already believe the answer has arrived comes too late — and it is keyed off
  `QaModel.canAbstain` so an abstaining export retires it without a rewrite. Same
  class as `/video-classification`'s frame-level disclaimer, pinned by a test for
  the same reason. **The disclaimer ships with its demonstration**: a sample asks
  "Who won the 1998 World Cup?" of the Eiffel Tower passage and the model answers
  "Gustave Eiffel" **at 0.94** — chosen over an off-topic pair scoring 0.03,
  because the lesson is that it is *confident*, so the score is not a usable "do
  I know this" signal either.
- **`just fe-e2e-qa` asserts a character range, not a string.** "A span appeared"
  passes while the alignment is off by a token, and "the span reads Gustave
  Eiffel" passes while it marks the second mention of a name.
- **Every entry carries measured `bytes` for both backends** — stricter than
  vision's "measure where an estimate would mislead", and a finding rather than a
  preference. The NLP roadmap's size tables were all `q8` figures while
  `loadOpts()` asks for **fp16 on WebGPU**, the backend any machine with an
  adapter gets: roughly **double**, all the way down the category. It moves
  several entries across `LARGE_MODEL_BYTES` and moves Summarization's floor from
  283.9 MB to 563.6 MB, over the feasibility bar. `just fe-e2e-models` re-checks
  the quoted numbers against the Hub rather than trusting them.
- **`q4` is not a lever for an encoder.** On every encoder measured,
  `model_q4.onnx` is *larger* than `model_quantized.onnx` (distilbert-sst-2:
  118.9 MiB q4 against 64.5 MiB q8) and `q4f16` usually is too. 4-bit is a decoder
  format; only `/text-generation` has anything to gain from it.
- **There is no `textLoadOpts()`, deliberately.** The `asrLoadOpts`/`vlmLoadOpts`
  precedent is for a precision decision that holds across a *family*, and the
  measurements do not support one: q8-on-WebGPU is right for a seq2seq summarizer
  and wrong by default for a 22 MB embedder. Pins go per entry in `dtypes`, each
  saying in its comment whether it is a **measurement or a precaution**.
- **A base model is not a classifier, and the failure is silent.**
  `onnx-community/ModernBERT-base-ONNX` was cut from `/text-classification`'s
  catalogue against the roadmap's own table: a base encoder has no trained head, so
  it emits `LABEL_0`/`LABEL_1` from randomly initialised weights — confident,
  fluent and meaningless, with nothing failing on the way there. Read what a
  checkpoint was fine-tuned *for* before the catalogue entry, not after.
- **`ScoreList` refuses to render a single row**, and that is its whole design: a
  classifier's argmax is the least informative thing it produces, because
  "POSITIVE" looks identical at 0.99 and at 0.51. Callers pass the full label set,
  and a near-tie is stated in words.
- **`SpanOverlay` + `highlight()` slice the original string by character offset,
  and never rebuild the text from tokens.** Concatenated subwords lose the
  whitespace between them, so the highlight lands a character or two off — a wrong
  answer that reads as a styling problem. The assertion that pins it is that the
  concatenation of every slice equals the input **exactly**. Overlapping spans are
  **reported, not interleaved** (two spans claiming the same characters cannot both
  be drawn, and picking one quietly shows a confident highlight over a range no
  model proposed), and every span carries its **type as visible text, not colour
  alone** — the four validated `--entity-*` hues sit in the colour-vision band that
  is legal only with a secondary encoding, and no 5-hue subset passes at all, which
  is why `MISC` and `DATE` share a slot (different models, never on screen
  together).
- **`aggregation_strategy: "simple"` is pinned in the engine, not passed by the
  hook.** Without it `token-classification` returns one result per *subword token*,
  so "Wellington" comes back as `Well`/`##ing`/`##ton` and the page paints three
  highlights across one word — a rendering bug rather than an error, and one
  forgetful call site away at every future caller. `pinnedArgs()` is the single
  call site.
- **Transformers.js 4.2.0 returns no character offsets, and the types say otherwise.**
  `token-classification` hands back `entity_group`/`score`/`word` and nothing else — it
  ships with the work unwritten (`// TODO add start and end?`) and declares `start`/`end`
  **optional**, so `result.start` type-checks and is `undefined` at runtime. Every span is
  then dropped as invalid and the page renders the user's text with nothing marked, which
  is indistinguishable from a model that found nothing. It passed the unit suite (the mock
  supplied offsets the real pipeline never produces) and the mocked E2E run (which loads no
  bytes); **only `just fe-e2e-text` caught it.** `locateEntities()` recovers them by walking
  the source forward — forward rather than `indexOf` from zero, or a name said twice marks
  the first occurrence twice; with whitespace made flexible on the retry, because WordPiece
  decodes `Jones-Smith` as `Jones - Smith`; and merging *contiguous* same-label spans,
  because `aggregation_strategy: "simple"` returns "Priya Raman" as `P` + `##riya Raman`.
  Spans separated by whitespace are **not** merged — that would join "Berlin Munich" into
  one LOC. An entity that cannot be placed is reported on screen, never dropped quietly.
- **`/token-classification` is where "it runs in your browser" stops being a
  performance claim**: redacting a document you may not upload is a real reason to
  want the model on this side of the wire. Redaction is a pure derivation over
  spans in hand, so toggling it — or changing which types it removes — runs
  nothing.
- **Nothing in this category is debounced.** The roadmap wants live classification
  on a 200–300 ms pause; the page-pattern rule wins and is absolute. Typing is
  INPUT, and only GENERATE spends — a debounced auto-run is the
  five-samples-five-inferences failure with a timer in front of it.
- **The head-to-head on `/text-classification` is a second LOAD, not a toggle.**
  A second model is a second download and a second model in memory, so the page
  quotes the cost before the click. Its samples are chosen so the three models
  **disagree**; a sample set every model gets right demonstrates nothing about any
  of them.
- **`just fe-e2e-text` asserts a known label on a known sentence**, never "a ranked
  list appeared" — which is exactly what a model with a broken tokenizer also
  produces. It pins the head-to-head *structurally* (SST-2 has two classes,
  FinBERT three), because asserting that the two rankings differ would pin a
  property neither model promises.
- **`/zero-shot-classification` is the first page whose *label set* is the user's,
  and its cost model has to be said out loud.** An NLI model runs **once per
  label** — a `for` loop over the hypotheses with `await this.model(inputs)`
  inside it, no batching anywhere — so ten labels is ten inferences on one press.
  The pass count sits beside GENERATE and is **derived from the label list as it
  is edited**, so editing labels still spends nothing. `text/zeroShot.ts` owns
  that derivation, plus label parsing (bare nouns, deduped case-insensitively —
  a repeated label is a second forward pass returning the same logits).
- **The hypothesis template is INPUT, so it is on screen and editable**, and a
  template **without `{}` is refused**. This is the `hypothesis_template` finding
  from `/zero-shot-image-classification` transplanted: the text pipeline applies
  `"This example is {}."` unless told otherwise, so the route sends the template
  explicitly on every run, shows the composed hypothesis for the first label, and
  carries the template into OUTPUT with the result. Without the placeholder every
  label composes to the *same* hypothesis, so every label gets the same logits and
  the ranking is arbitrary — with nothing throwing and an ordinary-looking bar
  chart on screen.
- **`multi_label` changes the arithmetic, not the model, and cannot re-derive** —
  single-label is one softmax across the labels' entailment logits, multi-label is
  entailment-against-contradiction per label. So flipping it runs nothing and the
  next GENERATE is a real second inference, exactly as `/video-text-to-text`'s
  reverse toggle. **One label is always scored independently**
  (`softmaxEach = multi_label || labels.length === 1`) whatever the toggle says,
  and the page says so rather than rendering a lone 1.00 as certainty.
- **An NLI head that does not declare `entailment` is scored on the wrong logit,
  silently.** The pipeline looks the index up by name in `config.label2id` and
  falls back to `2` with a console warning — and the right index is 1 for
  DeBERTa-xsmall, 0 for MobileBERT and DistilBERT, 2 for BART. The output of that
  mistake is a full, confident, wrongly-ordered list, so `just fe-e2e-models`
  checks the mapping on the Hub. Check it before writing a zero-shot entry.
- **`isHeavyDownload` lives in `model/size.ts`, not beside the page that needed it
  first.** BART-large-MNLI is 816 MB on WebGPU (the roadmap's 411 MB is its q8
  size), so it gets `/depth`'s second opt-in — and the gate *moved* rather than
  being copied, the same move `backend.ts` and `size.ts` made out of `audio/`. It
  is still a **size predicate, never a model id**, which is what let it survive
  Depth Pro being cut. A page whose floor is a 26 MB model may ship an 816 MB
  entry; §0's bar is about the floor.
- **`just fe-e2e-zeroshot-text` is the only guard on the template.** It asserts a
  known ranking on a known sentence, then re-runs the same premise under a bare
  `{}` and asserts the **scores move** — two templates producing identical numbers
  is precisely what a page that lets the pipeline apply its own default looks like.
  It asserts movement rather than a flipped ranking, which would pin a property the
  model does not promise.
- **`/fill-mask` is the one page where a *base* model is the qualification**, not
  the disqualification the bullet above makes it: masked language modelling is
  the objective these encoders were pretrained on, so the head is the real one.
  Four entries across **three tokenizer families**, deliberately, so the
  mask-token hazard is one click away rather than theoretical.
- **Never write `[MASK]` in code.** `text/mask.ts` takes the token as an argument
  everywhere, `FillMaskModel.maskToken` carries it as catalogue data (so the page
  can show it and insert it *before* the 219 MB download), and the engine
  reconciles whatever the page sent against the **loaded tokenizer's own**
  `mask_token` — so a catalogue entry that drifts produces a note on screen
  rather than a failed run. `just fe-e2e-models` reads each repo's
  `tokenizer_config.json` and fails on a mismatch.
- **The plan's premise about that trap was wrong, and the correction is the
  useful part.** A hard-coded `[MASK]` on RoBERTa does **not** return fluent wrong
  predictions: `FillMaskPipeline` looks `mask_token_id` up in the ids and raises
  `Mask token (<mask>) not found in text.` The bug is loud. Measure the failure
  mode before designing around it — the three defences stay because the failure
  is still one the user did nothing to cause, not because it is silent.
- **The silent failure is a *second* mask.** The pipeline `findIndex`es the ids,
  fills the first and drops the rest with no error: "The `[MASK]` of France is
  `[MASK]`." comes back as "the border of france is." — one filling, a sentence
  quietly missing a word. The route refuses anything but **exactly one**, with
  the reason on the trigger rather than a dead button.
- **A model change rewrites the mask already in the box, and says so.** `[MASK]`
  sitting in a box now pointed at RoBERTa is the page's own hazard with the user
  holding it. Rewriting beats refusing (the sentence is the part worth keeping),
  and the alternative to rewriting silently is not refusing — it is saying
  nothing. `MASK_TOKENS` is **derived** from the catalogue, so a fifth family
  arrives as an entry rather than an edit to `mask.ts`.
- **Splice the user's string; never render the pipeline's `sequence`.** That
  field is a `tokenizer.decode(…)`, so an uncased model hands back "the capital of
  france is paris." and the page would silently rewrite what was typed. Same rule
  as `highlight()`, one layer up. Byte-level BPE also leaves the word-initial
  space on (` Paris`), and trimming can collide two token ids onto one label —
  which `ScoreList` keys its rows on, so the duplicate is dropped.
- **Bias probing is framed as evidence about the corpus, not the world**, and the
  framing travels *inside* the result. Three paired prompts differing by a single
  word, one batched GENERATE, rendered side by side under the prompts that
  produced them. A pair is the mechanism: one prompt shows a plausible sentence,
  two identical prompts show what changed when one word did.
- **DistilBERT does not know the capital of France**, and that is the page's own
  lesson rather than a quantization artefact — at fp32 it is *worse* (marseille,
  nantes, toulouse; no paris in the top three) while BERT says paris at 0.33 and
  ModernBERT at 0.88. So `just fe-e2e-fillmask` asserts *paris* on BERT and
  RoBERTa and never on DistilBERT, and **the RoBERTa half is the test** — the
  same question through a different tokenizer, which a hard-coded literal cannot
  pass.
- **Embeddings are two routes over one engine** (`/text-features`,
  `/sentence-similarity`) — one catalogue, one hook, two taxonomy rows, for the
  same reason `/visual-question-answering` is not folded into
  `/image-text-to-text`. The cheapest floor in the app: 22 MiB.
- **The pooling is catalogue data, and the plan was wrong to pin it.** #43 said
  to pin `{ pooling: "mean", normalize: true }` in the engine; only the second
  half survives. A sentence embedding *is* a pooling of the token rows, and
  which one is part of how the checkpoint was trained — mean for
  all-MiniLM/all-mpnet/Nomic, **CLS** for BGE and gte-modernbert. Mean-pool a
  CLS-trained model and you get a vector of the right width that ranks
  plausibly and is wrong, with nothing failing. So `EmbedModel.pooling` carries
  it, on screen in SELECT before a byte moves, and `EmbedModel.upstream` names
  the repo whose `1_Pooling/config.json` is the authority — **the `Xenova/*`
  ONNX mirrors do not publish that file**, so it cannot be read at load time.
  `just fe-e2e-models` reads it back and fails on a mismatch. `normalize: true`
  *is* pinned in the engine: every consumer here compares by cosine.
- **The failure is a collapse, so the assertion is a spread.** Drop the pooling
  or the normalisation and every similarity lands in a narrow band near 0.9 —
  each pair looks like every other and the page appears to work. "The
  paraphrase scores above 0.5" passes comfortably on exactly those vectors, so
  `just fe-e2e-embed` asserts the **gap** between a paraphrase and an unrelated
  pair (~0.62 against ~0.02 on all-MiniLM). A missing `pooling` also fails
  loudly one layer down now: `toVector` throws on the unpooled `[1, T, D]`
  hidden state rather than taking row 0, which is a real vector that would rank.
- **Matryoshka truncation is a measurement, not a demonstration** — four of the
  five entries were never MRL-trained, so the pages report what the cut cost
  instead of implying it was free. `truncate()` returns `kept`, the fraction of
  the vector's length the prefix held, which is precisely the factor a
  *missing* renormalisation would scale every similarity by; `‖v‖ = 1.000`
  under the strip at every width is what shows the renormalisation happened.
  `nomic-embed-text-v1.5` is in the catalogue so the genuine MRL case is one
  click away, and it is the entry that needs a **task prefix** —
  `EmbedModel.prefixes` is named by *use* (`symmetric`/`query`/`document`) so a
  page cannot reach for the wrong one, with the composed string on screen
  before the click. Truncation re-derives and spends nothing.
- **Cache embeddings by the exact string, never by a hash of it.** A hash is the
  obvious reach and is strictly worse: a collision serves another sentence's
  vector with nothing failing, which on a similarity page is a confident wrong
  number — and the strings are the user's own input, in a Map, in one tab. Keyed
  on the **composed** string, because the same sentence as a query and as a
  document is two different vectors. A model change clears it, asserted
  directly.
- **`feature-extraction` is the first text task whose result is a `Tensor`**, so
  `vision/serialize.ts` and `vision/similarity.ts` **moved** to `model/` rather
  than being copied — the `backend.ts`/`size.ts` move out of `audio/` again. A
  `Tensor` is a Transformers.js fact and a unit vector has no modality. The text
  engine flattens every result through `model/serialize.ts` exactly as vision's
  does: a `Tensor` does not merely arrive stripped of its methods, it refuses to
  be cloned at all.

- **Translation is one pair at a time, and a pair is a model.** There is no language
  argument in the task: a Marian checkpoint carries its own direction and `tr(text)` takes
  nothing else. So the direction control is a *model selector* in SELECT, switching it is
  another ~209 MB download, and `useTranslate` takes no language at all — a hook that
  accepted `{ from, to }` and dropped them would look like it worked, because the model
  keeps translating the way it was built. `just fe-e2e-translate` asserts the **reverse
  pair on the same page**, which is the only thing that catches a control that changed the
  label without changing the checkpoint.
- **A quantized seq2seq decoder cannot open a WASM session, on any family.** Marian and
  BART are the third and fourth to hit `qdq_actions.cc:137 … Missing required scale` after
  Whisper and Donut, so the spec is now **`SEQ2SEQ_WASM_DTYPES`** in `model/backend.ts` —
  `asrLoadOpts` is expressed in terms of it and every seq2seq entry references it, rather
  than the literal being copied a fifth time. The encoder quantizes fine; only the decoder
  pays full precision. It costs Marian 2.7x (101 MB → 271 MB) and it costs DistilBART its
  **entire CPU path**, because there the fallback is 742.8 MB. Only a real in-browser load
  catches it: the unit suite mocks the runtime, the mocked E2E run loads no bytes,
  `fe-e2e-models` confirms the files exist, and the identical call loads under
  `onnxruntime-node`.
- **`/translation`'s `LARGE_MODEL_BYTES` inconsistency resolved itself.** The plan expected
  en↔de (199.6 MiB fp16) to slip under the warning while en→es (213.1 MiB) crossed it. With
  the WASM pin the CPU download is 271–289 MB for every pair and `sizeEstimate` keys `large`
  off the **bigger** of the two, so every pair warns consistently. The inconsistency was an
  artefact of a WASM path that does not exist — worth remembering before writing prose to
  explain a threshold.
- **NLLB is 1.76 GB, not the 894.6 MB the roadmap quotes** — that is its q8 figure, and a
  seq2seq's q8 is unreachable on WASM and not what `loadOpts()` asks for on WebGPU. So
  `/translation` states the trade-off **per pair** (one specialist ≈ an eighth of one NLLB)
  rather than summing its catalogue, which comes to 1.6 GB and reads as an argument against
  the design.
- **`/summarization` survived its Phase 0 gate by exactly one configuration**, and the pin
  is what keeps the page alive rather than a preference: `distilbart-cnn-6-6` at
  `q8`/WebGPU is 283.9 MB and opens; fp16 is 563.6 MB, q8-on-WASM does not open, and the
  fp32-decoder fallback is 742.8 MB. Un-pinning `dtypes.webgpu` takes the page over the
  size bar silently, so a test asserts it. The **latency** half of Phase 0 is still open —
  the measurement box had only SwiftShader, whose 83 s per summary says nothing about
  hardware — so `just fe-e2e-summarize` logs the figure where there is a GPU.
- **A page needs a floor, so `/summarization` opens with `Xenova/t5-small`** (154 MB
  WebGPU / 202 MB WASM, both verified), which the plan did not consider. DistilBART is
  GPU-only by declaration. T5-small is a *much* weaker summarizer and on this page that is
  a feature: the subject is the lead-3 baseline, and a model that visibly loses to three
  sentences of the article makes the lesson concrete.
- **The lead-3 baseline is the OUTPUT slot's empty state.** It needs no model, so it is on
  screen before anything downloads, already saying what the model will be measured
  against — which keeps `output-empty` present for the four-slot contract *and* gives
  Phase 1 its "rendered from idle". `text/lead3.ts` returns offsets and **slices**, never a
  rebuild: joining split pieces loses whichever whitespace the split consumed, so the
  baseline would quietly differ from the article it claims to quote. Its splitter gets
  "Dr. Smith" wrong on purpose, and both the page and a test say so. The summary and the
  baseline are captured from the **same** article inside the run, so editing the box
  afterwards moves neither.
- **The faithfulness check borrows a model rather than adding one.** Scoring a summary
  sentence against the article *is* a one-label NLI call (`softmaxEach` is true when
  `labels.length === 1`), so it reuses `/zero-shot-classification`'s cheapest entry
  (27 MB on CPU) with its own opt-in and its own LOAD. **One pass per sentence**, and per
  sentence rather than once for the whole summary because an aggregate hides the single
  fabricated clause. It must pass `hypothesis_template: "{}"` — the third page to need
  that — and it states its own caveat: MNLI premises are single sentences, so an article is
  out of distribution and truncated at 512 tokens.

- **`/text-generation` is the decoding strategies made interactive, not a chatbot** — and
  it is the payoff for #30 putting `partial` in the **shared** `ModelResponse` envelope.
  Streaming needed nothing the envelope did not have: `partial` carries the text so far
  against the request id, Machine A stays `ready`, `running` stays an inflight count, and a
  partial whose request already settled is dropped — all three already in
  `useModelWorker`, and already asserted in `useModelWorker.test.ts`, which is where the
  rule lives. `TextGenPartial` is deliberately **not** a stage union like the VLM's: a
  text-only decoder has no encode phase, so a stage would say nothing the arriving text
  does not. It gets its own worker (`textgen.worker.ts`) for the ASR reason — the task that
  owns a loop owns its worker.
- **The `qdq_actions.cc:137` bug is a property of the *export*, not of the architecture**,
  and GPT-2 is what proved it. Its q8 `decoder_model_merged` graph fails with
  `transformer.wte.weight_merged_0_scale` — the same error as Whisper, Donut, Marian and
  BART — and GPT-2 is **decoder-only**, so "any encoder-decoder whose decoder is quantized"
  was never the rule. Nor is it "tied embeddings": SmolLM2-360M has
  `tie_word_embeddings: true` and its `model_quantized.onnx` loads and generates on WASM
  fine (34 s, ~180 ms a token, measured). The older `Xenova/*` q8 builds fuse the embedding
  matmul into `MatMulNBits` with a merged scale the bundled provider cannot find; newer
  exports do not. **So: try q8, and if the session fails naming a `*_merged_0_scale`, pin
  the graph holding the embeddings to fp32 or find a newer export.** The fp32 fallback only
  exists for a *multi-graph* model — a decoder-only one has nothing to pin, which is why
  GPT-2 has no CPU path at all (its only unquantized build is 500 MB).
- **`model_file_name` does pass through `pipeline()`** — the file was found; the session is
  what failed. That half of #47's Phase 0 is settled and worth keeping: a repo whose only
  quantized build lives under a legacy `decoder_model_merged_*` name *is* reachable, via
  `MODEL_SESSION_CONFIG[DecoderOnly]`'s `{ model: options.model_file_name ?? 'model' }`.
- **SmolLM2-360M-Instruct is the default, against §3.8's own preference.** GPT-2 loops more
  readily and stays as the demonstration, but it measures 251 MB with no CPU path while
  SmolLM2 measures 273 MB genuinely quantized and runs on both. The roadmap's
  "128.3 MB at q4f16" was wrong three ways: `model_q4f16.onnx` is within 19 bytes of the
  fp16 build (`Conv1D` weights are skipped by the exporter), there is no
  `model_quantized.onnx` so a default `q8` 404s, and the 128.3 MB file is the legacy graph
  above.
- **`pickBackendForF16` closes a gap that had been luck, not design.** The picker asks
  "would this load on a GPU?" through `useBackendProbe({ requireShaderF16: true })`; the
  worker asked it with a plain `pickBackend()`. The two could not disagree while every
  `q4f16` entry declared `backends: ["webgpu"]` — the row was disabled, so the worker was
  never asked on a bad machine. The first entry with an f16 GPU path **and** a working CPU
  fallback breaks that: the row is legitimately enabled, and a plain `pickBackend()` then
  sends the user to an adapter that loads the weights, reports `ready` and fails on the
  first operator of every run. Use it wherever the resolved precision may be f16.
- **Every decoding control is INPUT and spends.** Temperature, `top_p`, `top_k`,
  greedy-vs-sampling and the repetition penalty cannot re-derive from a finished
  generation, so changing one runs nothing and the page says the next GENERATE is real.
  Under greedy the sampling knobs are **disabled and not sent at all** rather than sent and
  ignored: Transformers.js warns on a sampling parameter in a greedy run, and a warning the
  user cannot see is worse than an option that is visibly absent.
- **`just fe-e2e-textgen` asserts greedy run twice is byte-identical.** It is the only
  assertion that proves the decoding parameters reach the model — a page that dropped them
  would still generate, still read correctly, and still pass a known-continuation check —
  and it is the property the page depends on, since a repetition loop is attributable to
  greedy decoding only if greedy decoding is reproducible. The comparison test deliberately
  does **not** assert the two halves differ: low-temperature sampling can reproduce the
  greedy path, and asserting otherwise would pin a property the model does not promise.
- **`/playground` lost the Text Generation row and gained a Theory row of its own.** It is
  a WebGPU demo surface, not a task page, so it should not claim a task row — but
  re-pointing the row alone would have left it reachable only by URL, which is not what
  "stays reachable on its own terms" means. It is now **GPU Playground** under **Theory**,
  this repo's own non-Hub category, alongside the other hand-written WGSL surfaces;
  `categoryForPath("/playground")` is `"Theory"` and a test pins both halves.

- **`/text-ranking` runs all four retrieval stages client-side**, and two of them need no
  model: BM25 (`text/bm25.ts`) and reciprocal rank fusion (`text/rrf.ts`) are pure
  TypeScript, so `k1`, `b` and RRF's `k` re-score from a held index on the main thread and
  BM25 ranks before anything is downloaded. Only **embed corpus** (N passes, once) and
  **search** (one for the query plus one **per rerank candidate**) spend, and the page
  states each count before the click. A cross-encoder scores a query and a document
  *together*, so unlike an embedding it cannot be precomputed — which is the whole reason
  reranking is applied to a shortlist of 20 rather than to a corpus.
- **No new engine arm was needed for the cross-encoder.** A cross-encoder *is* a sequence
  classifier: the task is `text-classification` and the input is a `{ text, text_pair }`
  object, which `TextInput` already described. The plan budgeted a branch; there was
  nothing to add. Check the shape you already have before widening a union.
- **Two models live at once — `/pose`'s declared exception, with a new obligation.**
  `/pose` loads its pair inside one worker, so the repo-keyed progress table spans it.
  `/text-ranking` loads its pair in a **worker each**, so there are two tables and keying
  does not help: showing either bar fills to 100% and restarts, the same "100% halfway
  through" failure from the other direction. **`combineProgress`** sums the bytes against
  the catalogue entry's *measured combined size* — a constant, so the percent is monotonic
  by construction rather than by a stored clamp. Use it for any load spread over two
  workers. **The same split is why there is no `Promise.allSettled` teardown here**, and
  the plan asking for one was reading across from `/pose`: one worker owning two models
  can get a combined teardown wrong, so it needs the combinator. A worker each cannot —
  the engine rule ("one model live at a time") holds per worker unmodified, each engine
  disposes its single model with `disposeQuietly`, and `useModelWorker` terminates each
  worker independently, so a dispose that throws in one is structurally unable to reach
  the other. Read a borrowed bullet against the shape you actually built: `allSettled`
  stays right for `/pose` and is dead code here.
- **RRF does not have the property its name suggests.** "A document both lists rank second
  beats one first in one list and last in the other" is the intuitive reading and is false:
  `1/(k+r)` is convex, so by Jensen the extreme pair wins (at `k=60`, 0.032796 against
  0.032787). Tiny margin, fixed sign, and visible on a page showing four rank lists. RRF
  rewards being loved by one retriever over being liked by both.
- **At q8, a sentence's embedding depends on the batch it was embedded in** — and it
  matters enough to reorder near-ties. Measured on all-MiniLM with the same weights and the
  same text: the page's pattern (corpus as one batch, query alone) scores a decoy 0.4556
  and the right answer 0.4459; batching query and corpus together gives 0.4394 and 0.4538.
  **So choose an E2E sample against the page's own call pattern**, not an idealised offline
  one — the first version of `just fe-e2e-rank` was written the second way and failed on
  the page that shipped it. The counter-example stays in the catalogue, labelled, because a
  page that quietly dropped it would be claiming more than it measured.
- **`mixedbread-ai/mxbai-rerank-xsmall-v1` publishes no fp16 build**, so `loadOpts("webgpu")`
  asks for a file that 404s at load. Pinned to q8 on both backends — a **missing file, not
  a precision judgement**, a distinction that matters because a precision pin invites "try
  removing it".
- **The sample corpus is built so the stages disagree**, which is the only way a spec about
  four stages says anything about three of them: `just fe-e2e-rank` asserts that BM25 does
  **not** find the planted answer while the dense and reranked stages do. A corpus every
  stage ranks identically is satisfied by a page quietly rendering one list four times,
  which is this page's most plausible bug.
