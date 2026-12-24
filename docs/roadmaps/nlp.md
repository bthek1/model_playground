# NLP Models in the Browser (WebGPU or CPU)

> The **Natural Language Processing** category of
> [`taskTaxonomy.ts`](../../frontend/src/components/layout/taskTaxonomy.ts), task by task: what runs
> on the user's GPU (WebGPU) or CPU (WebAssembly), and which checkpoint to use. No Python server is
> in the inference path. It began as issue
> [#5](https://github.com/bthek1/model_playground/issues/5).
>
> This file is the record: models, sizes, what shipped and what was cut. The rules to follow in
> `src/text/` are in [`docs/modules/text.md`](../modules/text.md).

| Roadmap section | Route | Status |
|---|---|---|
| Text Classification (§3.1) | [`/text-classification`](../../frontend/src/routes/text-classification.tsx) | **Shipped**: three sentiment heads and a head-to-head, 68–250 MB |
| Token Classification (§3.2) | [`/token-classification`](../../frontend/src/routes/token-classification.tsx) | **Shipped**: NER and redaction, English and multilingual, 109–355 MB |
| Table Question Answering (§3.11) | none | **Does not port**: no export for TAPAS or TAPEX; text-to-SQL needs ~1 GB *and* a database |
| Question Answering (§3.3) | [`/question-answering`](../../frontend/src/routes/question-answering.tsx) | **Shipped**: extractive, the answer marked in the passage, 66–131 MB |
| Zero-Shot Classification (§3.4) | [`/zero-shot-classification`](../../frontend/src/routes/zero-shot-classification.tsx) | **Shipped**: your own labels, N labels cost N passes, 27–816 MB |
| Translation (§3.5) | [`/translation`](../../frontend/src/routes/translation.tsx) | **Shipped**: six pairs, one at a time; a pair is a model, 209–289 MB |
| Summarization (§3.6) | [`/summarization`](../../frontend/src/routes/summarization.tsx) | **Shipped**: lead-3 is the empty state, 154–463 MB |
| Feature Extraction · Sentence Similarity (§3.7) | [`/text-features`](../../frontend/src/routes/text-features.tsx) · [`/sentence-similarity`](../../frontend/src/routes/sentence-similarity.tsx) | **Shipped**: one engine, two rows, 23–298 MB |
| Text Generation (§3.8) | [`/text-generation`](../../frontend/src/routes/text-generation.tsx) | **Shipped**: the decoding strategies, streamed, 251–483 MB |
| Fill-Mask (§3.9) | [`/fill-mask`](../../frontend/src/routes/fill-mask.tsx) | **Shipped**: four base encoders, three tokenizer families, 68–300 MB |
| Text Ranking (§3.10) | [`/text-ranking`](../../frontend/src/routes/text-ranking.tsx) | **Shipped**: all four stages client-side, two with no model, 46–264 MB |

**Encoders are cheap here and decoders are a budget.** BERT-family encoders are 20 MB to 400 MB and
run one forward pass. Generative decoders are autoregressive: a 0.6B model at `q4f16` on WebGPU
gives perhaps 20 to 40 tokens per second on a laptop. **If the task ends in a single forward pass,
build the page. If it generates tokens one at a time, keep the model well under 0.6B and stream.**

---

## 0. The feasibility bar this file is filtered by

A row must pass two tests before it becomes a page:

1. **It runs client-side**, on WebGPU where the operators are covered and on WASM where they are
   not. A CPU-only path is fine. A row that needs a server is not.
2. **Its cheapest usable checkpoint is under ~500 MB**, measured off the Hub's blob listing. Sum only
   the graphs the page loads: `encoder_model` + `decoder_model_merged`, never the alternative
   `decoder_model` / `decoder_with_past_model` that a seq2seq repo also publishes.

The bar is about a page's floor, not its ceiling. Six models failed it, and no page was lost:

| Model | Originally quoted | Measured | § |
|---|---|---|---|
| `MoritzLaurer/deberta-v3-base-zeroshot-v2.0` | ~180 MB | **738.6 MB** (fp32 only; no q8 exists) | 3.4 |
| `Xenova/LaMini-Flan-T5-783M` | ~300 MB q8 | **822.7 MB** | 3.6 |
| `Xenova/nllb-200-distilled-600M` | ~650 MB q8 | **894.6 MB** q8, 1.76 GB fp16 | 3.5 |
| `Xenova/mbart-large-50-many-to-many-mmt` | ~700 MB q8 | **872.5 MB** q8, 1.62 GiB fp16 | 3.5 |
| `onnx-community/Qwen3-Embedding-0.6B-ONNX` | ~600 MB | **613.5 MB** | 3.7 |
| `onnx-community/Qwen3-0.6B-ONNX` | ~400 MB q4f16 | **569.8 MB** | 3.1, 3.3, 3.8 |

**An official in-repo export is not always a quantized one**, so read the blob listing. **Never infer
a seq2seq download from the parameter count.**

---

## 1. Three findings that hold across the whole category

### 1.1 Every size table in the original roadmap was the *wrong backend's* number

A q8 figure is the WASM download. `loadOpts()` asks for **fp16 on WebGPU**, which is what a machine
with a GPU adapter gets, and it is roughly double:

| model | q8 | **fp16** | § |
|---|---|---|---|
| `Xenova/distilbert-base-uncased-finetuned-sst-2-english` | 64.5 MiB | **127.9 MiB** | 3.1 |
| `Xenova/twitter-roberta-base-sentiment-latest` | 120.1 MiB | **238.1 MiB** | 3.1 |
| `Xenova/finbert` | 105.6 MiB | **209.2 MiB** | 3.1 |
| `Xenova/bert-base-NER` | 103.9 MiB | **205.8 MiB** | 3.2 |
| `Xenova/nli-deberta-v3-xsmall` | 83.2 MiB | **136.2 MiB** | 3.4 |
| `Xenova/opus-mt-en-de` | 101.1 MiB | **199.6 MiB** | 3.5 |
| `Xenova/distilbart-cnn-6-6` | 270.8 MiB | **537.5 MiB** | 3.6 |
| `Xenova/all-MiniLM-L6-v2` | 21.9 MiB | **43.2 MiB** | 3.7 |

Several entries therefore cross `LARGE_MODEL_BYTES` (200 MiB) on WebGPU only. `sizeEstimate` handles
that, because it keys `large` off the **bigger** of the two downloads. Every entry in
`text/catalogue.ts` carries measured `bytes`, and `just fe-e2e-models` re-checks them.

### 1.2 `q4` is not a lever for an encoder

`model_q4.onnx` is *larger* than `model_quantized.onnx` on every encoder measured (118.9 MiB against
64.5 MiB for `distilbert-sst-2`). Only §3.8 gains from 4-bit.

### 1.3 There is no `textLoadOpts()`, deliberately

Precision is pinned per catalogue entry with `dtypes`. The reason is in
[`text.md`](../modules/text.md#catalogue-and-precision).

---

## 2. The module

`src/text/` has the same shape as `src/vision/`:

| file | what it is |
|---|---|
| [`types.ts`](../../frontend/src/text/types.ts) | the catalogue entry type and the worker protocol |
| [`engine.ts`](../../frontend/src/text/engine.ts) | a **pure** message handler with no runtime import, so it unit-tests without a download |
| [`pipeline.worker.ts`](../../frontend/src/text/pipeline.worker.ts) | the thin wrapper that imports `@huggingface/transformers` |
| [`client.ts`](../../frontend/src/text/client.ts) | the worker factory, so hooks are mockable under happy-dom |
| [`catalogue.ts`](../../frontend/src/text/catalogue.ts) | every entry, with measured `bytes` |
| [`qa/`](../../frontend/src/text/qa/) | the question-answering engine and worker (§3.3) |
| [`textgen.worker.ts`](../../frontend/src/text/textgen.worker.ts), [`textgenEngine.ts`](../../frontend/src/text/textgenEngine.ts) | the streaming engine and worker (§3.8) |

[`hooks/useTextPipeline.ts`](../../frontend/src/hooks/useTextPipeline.ts) wraps
`model/useModelWorker.ts`.

Each engine owes three behaviours: **one model live at a time** (null the reference *first*, then
`disposeQuietly`), **warm-up before `ready`** (one throwaway inference that posts
`{ status: "warmup" }` and never fails the load), and **never block the main thread**.

### 2.1 The two shared components

| piece | used by |
|---|---|
| [`ScoreList`](../../frontend/src/components/model/ScoreList.tsx): a sorted bar per label with its score | §3.1, §3.4, §3.9 |
| [`SpanOverlay`](../../frontend/src/components/text/SpanOverlay.tsx) with [`highlight()`](../../frontend/src/text/highlight.ts): marks by character offset | §3.2, §3.3, §3.9 |
| [`mask.ts`](../../frontend/src/text/mask.ts): inserts, rewrites and splices the mask token | §3.9 |
| [`offsets.ts`](../../frontend/src/text/offsets.ts): rebuilds character offsets from WordPiece pieces | §3.3 |

Their rules are in [Character offsets and highlights](../modules/text.md#character-offsets-and-highlights).

### 2.2 Nothing is debounced, anywhere in this category

Typing is INPUT and only GENERATE spends. See [`text.md`](../modules/text.md#module-shape).

---

## 3. Task by task

### 3.1 Text Classification — **shipped**

[`/text-classification`](../../frontend/src/routes/text-classification.tsx) ·
[#38](https://github.com/bthek1/model_playground/issues/38) ·
[rules](../modules/text.md#text-classification)

| entry | q8 | fp16 | domain |
|---|---|---|---|
| `Xenova/distilbert-base-uncased-finetuned-sst-2-english` | 64.5 MiB | 127.9 MiB | film reviews (SST-2), the default, 2 classes |
| `Xenova/twitter-roberta-base-sentiment-latest` | 120.1 MiB | 238.1 MiB | tweets, 3 classes including `neutral` |
| `Xenova/finbert` | 105.6 MiB | 209.2 MiB | financial news, 3 classes |

**`onnx-community/ModernBERT-base-ONNX` was cut from this page.** It is a base encoder with no
trained classification head, so its labels are meaningless here. It ships on §3.9, where a base
model is what the task needs.

**The head-to-head is the point of the page.** One sentence through two models shows that a model
outside its domain is confidently wrong, not uncertain.

### 3.2 Token Classification — **shipped**

[`/token-classification`](../../frontend/src/routes/token-classification.tsx) ·
[#39](https://github.com/bthek1/model_playground/issues/39) ·
[rules](../modules/text.md#token-classification)

NER marked in the user's own text, with a redact button. Redacting a document that you may not
upload is a real reason to run the model in the browser. The redacted text is offered as a
clipboard copy.

| entry | q8 | fp16 | types | role |
|---|---|---|---|---|
| `Xenova/bert-base-NER` | 103.9 MiB | 205.8 MiB | PER ORG LOC MISC | the default, English CoNLL-2003 |
| `Xenova/bert-base-multilingual-cased-ner-hrl` | 170.2 MiB | 338.5 MiB | PER ORG LOC **DATE** | 10 languages; the runtime's own default for the task |

`Babelscape/wikineural-multilingual-ner` and `Jean-Baptiste/roberta-large-ner-english` have no ONNX
export.

**The pipeline returns no character offsets.** Measured on 4.2.0 with `Xenova/bert-base-NER`:

```
[{ entity_group: "PER", score: 0.998, word: "P" },
 { entity_group: "PER", score: 0.984, word: "##riya Raman" },
 { entity_group: "LOC", score: 0.998, word: "Wellington" }, …]
```

Without offsets the overlay marks nothing. The unit suite passed, because its mock supplied offsets
that the real pipeline never produces. The mocked E2E run passed, because it loads no weights. Only
`just fe-e2e-text` caught it. `locateEntities()` now recovers the offsets.

### 3.3 Question Answering — **shipped**

[`/question-answering`](../../frontend/src/routes/question-answering.tsx) ·
[#40](https://github.com/bthek1/model_playground/issues/40) ·
[rules](../modules/text.md#question-answering)

One entry: `Xenova/distilbert-base-cased-distilled-squad`, **62.8 MiB q8 / 124.5 MiB fp16**.
`deepset/roberta-base-squad2` and `deepset/deberta-v3-large-squad2` have no ONNX export. Qwen3-0.6B
as a reader is 569.8 MB for the same `{span, score}`.

**The `question-answering` pipeline cannot carry this page.** It returns `{ answer, score }` and
never fills `start` and `end` (4.2.0, measured under `onnxruntime-node`). So the route owns an engine
in [`src/text/qa/`](../../frontend/src/text/qa/) that drives `AutoTokenizer` and
`AutoModelForQuestionAnswering`. It selects the same answers as the pipeline and adds the offsets.

**The answer is drawn as a span in the passage.** Quoted alone, a wrong answer reads as
authoritative. Shown where it came from, it is visibly wrong.

### 3.4 Zero-Shot Classification — **shipped**

[`/zero-shot-classification`](../../frontend/src/routes/zero-shot-classification.tsx) ·
[#42](https://github.com/bthek1/model_playground/issues/42) ·
[rules](../modules/text.md#zero-shot-classification)

The **label set is the user's**. An NLI (natural language inference) model is asked, once per label,
whether the text entails a hypothesis built from that label.

| entry | q8 | fp16 | role |
|---|---|---|---|
| `Xenova/nli-deberta-v3-xsmall` | 83.2 MiB | 136.2 MiB | the default |
| `Xenova/mobilebert-uncased-mnli` | **25.7 MiB** | 47.8 MiB | the floor |
| `Xenova/distilbert-base-uncased-mnli` | 67.6 MiB | 134.1 MiB | the runtime's own default |
| `Xenova/bart-large-mnli` | 392.2 MiB | **778.1 MiB** | the classic, behind a second opt-in |

**`MoritzLaurer/deberta-v3-base-zeroshot-v2.0` is cut.** It publishes one ONNX file,
`onnx/model.onnx` at fp32, 738.6 MB.

**`Xenova/bart-large-mnli` ships although WebGPU downloads 815,853,432 bytes**, because the page's
floor is a 26 MB model. The gate is `HEAVY_MODEL_BYTES` / `isHeavyDownload` in `model/size.ts`,
shared with `/depth`.

### 3.5 Translation — **shipped**

[`/translation`](../../frontend/src/routes/translation.tsx) ·
[#45](https://github.com/bthek1/model_playground/issues/45) ·
[rules](../modules/text.md#translation)

| pair | fp16 (WebGPU) | WASM: encoder q8 + decoder fp32 |
|---|---|---|
| `Xenova/opus-mt-en-de` · `opus-mt-de-en` | 199.6 MiB | **258.5 MiB** |
| `Xenova/opus-mt-en-fr` · `opus-mt-fr-en` | 202.3 MiB | **261.9 MiB** |
| `Xenova/opus-mt-en-es` · `opus-mt-en-zh` | 213.1 MiB | **275.4 MiB** |

**A Marian decoder cannot be quantized on the bundled WASM provider.** The session does not open:

```
Can't create a session. ERROR_CODE: 1, ERROR_MESSAGE: qdq_actions.cc:137
TransposeDQWeightsForMatMulNBits Missing required scale:
model.shared.weight_merged_0_scale for node: model.shared.weight_transposed_DequantizeLinear
```

So each pair pins `SEQ2SEQ_WASM_DTYPES`. Measured in Chromium on 2026-09-25: 26 s to load and
126–163 ms per translation, with correct German. The general rule is in
[Quantized decoders on WASM](../modules/text.md#quantized-decoders-on-wasm).

**No multilingual model fits.** `Xenova/nllb-200-distilled-600M` is a seq2seq, so WebGPU asks for fp16
(**1 760 444 340 bytes, 1.68 GiB**), and its CPU path cannot use the 894.6 MB q8 decoder.
`mbart-large-50-many-to-many-mmt` is 1.62 GiB at fp16.

### 3.6 Summarization — **shipped, and it nearly wasn't**

[`/summarization`](../../frontend/src/routes/summarization.tsx) ·
[#46](https://github.com/bthek1/model_playground/issues/46) ·
[rules](../modules/text.md#summarization)

Configurations measured in Chromium on 2026-09-25:

| configuration | download | outcome |
|---|---|---|
| `distilbart-cnn-6-6` q8 / WebGPU | **283.9 MB** | **opens, correct summary** ✓ |
| `distilbart-cnn-6-6` fp16 / WebGPU | 563.6 MB | over §0's bar |
| `distilbart-cnn-6-6` q8 / WASM | 283.9 MB | **session will not open** |
| `distilbart-cnn-6-6` enc q8 + dec fp32 / WASM | 742.8 MB | over §0's bar |
| `t5-small` fp16 / WebGPU | 154.4 MB | inside the bar |
| `t5-small` enc q8 + dec fp32 / WASM | **202.5 MB** | **opens, ~220 ms a summary** ✓ |

| entry | role |
|---|---|
| `Xenova/t5-small` | the default and the floor, and the only entry with a CPU path |
| `Xenova/distilbart-cnn-6-6` | a real news summarizer, WebGPU only, pinned to q8 |
| `Xenova/bart-large-cnn` | the quality ceiling, 462.5 MB, WebGPU only. Its q8 pin is an inference from DistilBART, not a measurement |

DistilBART fits in exactly one configuration, so its pin keeps it on the page. It declares
`backends: ["webgpu"]`, and `useBackendProbe` disables the row with the reason on it.

**Latency on a real GPU is still unknown.** The measurement machine had only SwiftShader, whose 83 s
per summary says nothing about hardware. `just fe-e2e-summarize` logs the figure.

`distilbart-xsum-12-1` and `distilbart-cnn-12-6` are left out. Both are over the bar at fp16.

The subject of the page is the lead-3 baseline (the article's first three sentences), shown beside
every summary. A one-label NLI call scores each summary sentence for faithfulness with
`mobilebert-uncased-mnli`, so the check adds no new checkpoint.

### 3.7 Feature Extraction · Sentence Similarity — **shipped**

**Feature Extraction** is [`/text-features`](../../frontend/src/routes/text-features.tsx), named after
`/image-features` and not after its slug. **Sentence Similarity** is
[`/sentence-similarity`](../../frontend/src/routes/sentence-similarity.tsx) ·
[#43](https://github.com/bthek1/model_playground/issues/43) ·
[rules](../modules/text.md#text-features-and-sentence-similarity)

| entry | dim | pooling | q8 (WASM) | fp16 (WebGPU) |
|---|---|---|---|---|
| `Xenova/all-MiniLM-L6-v2` (default) | 384 | mean | **21.9 MiB** | 43.2 MiB |
| `Xenova/bge-base-en-v1.5` | 768 | **cls** | 105.0 MiB | 208.0 MiB |
| `Xenova/all-mpnet-base-v2` | 768 | mean | 105.0 MiB | 208.0 MiB |
| `nomic-ai/nomic-embed-text-v1.5` | 768 | mean | 130.9 MiB | 261.2 MiB |
| `Alibaba-NLP/gte-modernbert-base` | 768 | **cls** | 143.3 MiB | 284.5 MiB |

This is the cheapest floor in the app. The catalogue holds both poolings so the difference is one
click away. `nomic-embed-text-v1.5` is the only entry trained for Matryoshka truncation, and the one
that needs a task prefix. `onnx-community/Qwen3-Embedding-0.6B-ONNX` (613.5 MB) stays cut.

### 3.8 Text Generation — **shipped**

[`/text-generation`](../../frontend/src/routes/text-generation.tsx) ·
[#47](https://github.com/bthek1/model_playground/issues/47) ·
[rules](../modules/text.md#text-generation)

The page makes the decoding strategies interactive. It is not a chatbot. It streams through the
`partial` message that [#30](https://github.com/bthek1/model_playground/issues/30) added to the shared
`ModelResponse`.

| entry | WebGPU | WASM | notes |
|---|---|---|---|
| `HuggingFaceTB/SmolLM2-360M-Instruct` | **272.7 MB** q4f16 | **364.6 MB** q8 | the default, and the only CPU path (34 s to load, ~180 ms a token) |
| `Xenova/gpt2` | 250.8 MB fp16 | none | the repetition-loop demonstration; GPU only |
| `onnx-community/Qwen2.5-0.5B-Instruct` | 483.0 MB q4f16 | none | the heavy end; GPU only |

**GPT-2's published files mislead:**

- `model_q4f16.onnx` is within 19 bytes of the fp16 build. The exporter skips `Conv1D` weights, so
  the 4-bit builds are not quantized.
- There is no `model_quantized.onnx`, so a default `q8` 404s.
- The 128.3 MB `decoder_model_merged_quantized.onnx` is found through `model_file_name`, but its
  session fails with `qdq_actions.cc:137 … Missing required scale:
  transformer.wte.weight_merged_0_scale`.
- The only unquantized build is 500 MB, over §0's bar.

That failure on a decoder-only model showed that the bug belongs to the export, not to
encoder-decoders. See [Quantized decoders on WASM](../modules/text.md#quantized-decoders-on-wasm).

### 3.9 Fill-Mask — **shipped**

[`/fill-mask`](../../frontend/src/routes/fill-mask.tsx) ·
[#41](https://github.com/bthek1/model_playground/issues/41) ·
[rules](../modules/text.md#fill-mask)

| entry | q8 | fp16 | mask | role |
|---|---|---|---|---|
| `Xenova/bert-base-uncased` | 105.7 MiB | 209.2 MiB | `[MASK]` | the default, the original MLM |
| `Xenova/distilbert-base-uncased` | 64.6 MiB | 127.9 MiB | `[MASK]` | the cheapest, and the least factual |
| `Xenova/roberta-base` | 120.3 MiB | 238.2 MiB | `<mask>` | **the entry with a different mask token** |
| `onnx-community/ModernBERT-base-ONNX` | 144.1 MiB | 285.8 MiB | `[MASK]` | 2024 corpus, the sharpest |

**DistilBERT does not know the capital of France, and that is the page's lesson.** BERT says *paris*
at 0.33 and ModernBERT at 0.88. DistilBERT says *marseille*. At fp32 it is worse (marseille, nantes,
toulouse, with no *paris* in the top three), so the cause is distillation and not quantization.

### 3.10 Text Ranking — **shipped**

[`/text-ranking`](../../frontend/src/routes/text-ranking.tsx) ·
[#44](https://github.com/bthek1/model_playground/issues/44) ·
[rules](../modules/text.md#text-ranking)

All four retrieval stages run client-side over a corpus the user pastes in:

| stage | implementation | cost |
|---|---|---|
| BM25 | `text/bm25.ts`, pure TypeScript | **no model** |
| Dense | one of §3.7's embedders | N passes once, then a dot product |
| Hybrid RRF | `text/rrf.ts`, pure TypeScript | **no model** |
| Rerank | a cross-encoder, by default `Xenova/ms-marco-MiniLM-L-6-v2` | **one pass per candidate** |

| pair | fp16 (WebGPU) | q8 (WASM) |
|---|---|---|
| MiniLM + ms-marco (default) | 90.9 MB | **46.1 MB** |
| BGE base + ms-marco | 263.7 MB | 133.2 MB |
| MiniLM + mxbai | 132.5 MB (reranker q8) | 110.2 MB |

**Two models are live at once**, each in its own worker. An entry names both halves and quotes the
**combined** download.

**The default query was chosen by measurement.** "my machine is overheating under load" wins by 0.13.
The obvious query, "how do I stop my laptop fan running constantly", loses to a decoy by 0.01 on this
page, although it wins in an offline check that embeds everything in one batch. It stays in the
catalogue as a labelled counter-example.

### 3.11 Table Question Answering — **does not port**

No route. It is not in the sidebar (#59), and `taskTaxonomy.test.ts` asserts that.

- **TAPAS** has no ONNX export. Its table-aware position embeddings mean that a generic encoder is
  not a substitute.
- **TAPEX** has no ONNX export.
- **Text-to-SQL** needs Qwen2.5-Coder-1.5B (~1 GB at `q4`, and slow), and the SQL needs a database.

A possible future page runs the SQL with `sql.js`, lets a small LLM write the query, and shows the
generated SQL *before* running it.

---

## 4. Feasibility summary

| Taxonomy task | In-browser? | Recommended model | Floor |
|---|---|---|---|
| Text Classification | Yes | `Xenova/distilbert-base-uncased-finetuned-sst-2-english` | 64.5 MiB q8 / 127.9 MiB fp16 |
| Token Classification | Yes, and multilingual | `Xenova/bert-base-NER` | 103.9 MiB q8 / 205.8 MiB fp16 |
| Table QA | **No** | none | server, or `sql.js` plus a small LLM |
| Question Answering | Yes, extractive only | `Xenova/distilbert-base-cased-distilled-squad` | 62.8 MiB q8 / 124.5 MiB fp16 |
| Zero-Shot Classification | Yes | `Xenova/nli-deberta-v3-xsmall` | 25.7 MiB q8 (mobilebert) |
| Translation | Yes, **one pair at a time** | `Xenova/opus-mt-en-de` per pair | 199.6 MiB fp16 / 258.5 MiB on WASM |
| Summarization | Yes | `Xenova/t5-small` (floor) · `Xenova/distilbart-cnn-6-6` (better, GPU only) | 154.4 MB fp16 / 202.5 MB on WASM |
| Feature Extraction | Yes | `Xenova/all-MiniLM-L6-v2` | **21.9 MiB q8** |
| Text Generation | Yes, small models, streamed | `HuggingFaceTB/SmolLM2-360M-Instruct` | 260.1 MiB q4f16 |
| Fill-Mask | Yes | `Xenova/bert-base-uncased` (DistilBERT is cheaper and misses facts) | 105.7 MiB q8 / 209.2 MiB fp16 |
| Sentence Similarity | Yes | `Xenova/all-MiniLM-L6-v2` | 21.9 MiB q8 |
| Text Ranking | Yes, all four stages | `bge-base-en-v1.5` + `ms-marco-MiniLM-L-6-v2` | 46.1 MB q8 (MiniLM pair); the BGE pair is 127.1 MiB |

---

## 5. Memory and performance notes

- **Encoders can share the tab.** Two ~25 MB encoders coexist, which makes §3.10 possible. A
  catalogue entry must *declare* that exception to the one-model-live rule.
- **Tokenizers are downloaded too**, so the LOAD bar reports the aggregate from `model/progress.ts`.
- **Warm up on load** with one inference on a short string. On WASM this is JIT time that the first
  real query should not pay.
- **Weights cache after the first download**, so a second visit is fast and works offline. That
  changes the LOAD button's words. The user still has to press it.

---

## 6. What the tests pin, and what only a real load can

**A green unit suite says nothing about whether a model works.** Unit tests mock the runtime, and the
mocked Playwright run downloads no weights.

**Unit tests, pure parts.** `bm25.ts`, `rrf.ts`, `lead3.ts`, `offsets.ts`, `embed.ts`, `mask.ts`,
`zeroShot.ts`, `qa/select.ts` and `model/progress.ts` are pure functions. Assert properties there:
`lead3` returns slices of the input, `highlight()`'s slices concatenate to the input, RRF is convex,
and `truncate()` leaves `‖v‖ = 1`.

**Unit tests, hooks.** Assert which model id reached the pipeline. The likely bug in a thin hook is
that the control changed a label and not the checkpoint.

- Assert `useTextPipeline` was called with `(meta.task, meta.id, autoLoad, meta.dtypes)`, across
  **every** catalogue entry.
- Hoist the `load` mock so it is **stable across renders**. A fresh `vi.fn()` per render makes each
  re-render look like a new hook.
- **`expect.anything()` rejects `undefined`.** For an entry with no `dtypes`, assert the real value.

**E2E `@slow` specs.** Only these catch a wrong model. Each asserts a known answer on a known input:

| recipe | the assertion that matters |
|---|---|
| `fe-e2e-text` | a known label on a known sentence; SST-2 has two classes and FinBERT three; each entity mark's exact text |
| `fe-e2e-qa` | a **character range**, not a string |
| `fe-e2e-zeroshot-text` | a known ranking, then the same premise under a bare `{}`: the scores must **move** |
| `fe-e2e-fillmask` | the same question through two tokenizers; **the RoBERTa half is the test** |
| `fe-e2e-embed` | a **spread**, not a threshold |
| `fe-e2e-translate` | content words, then the **reverse pair on the same page** |
| `fe-e2e-summarize` | the key entity, and shorter than the input; latency is **logged, not asserted** |
| `fe-e2e-textgen` | greedy run twice must be **byte-identical** |
| `fe-e2e-rank` | the stages must **disagree**: BM25 must *fail* to find the planted answer |
| `fe-e2e-models` | every id resolves, every declared dtype file exists, every NLI head's `entailment` index, every embedder's upstream pooling, every mask token |

Run `fe-e2e-models` first. It takes seconds, needs no GPU, and checks *files*: a repo with only an
fp32 `model.onnx` resolves on the API and 404s at load.

---

## 7. Reference

- **Transformers.js pipelines used here**: `text-classification`, `token-classification`,
  `zero-shot-classification`, `translation`, `summarization`, `feature-extraction`,
  `text-generation`, `fill-mask`. Question answering uses `AutoModelForQuestionAnswering` instead
  (§3.3).
- `sentence-similarity` and `text-ranking` are not pipeline tasks. They are built from
  `feature-extraction` and a cross-encoder `text-classification`.
- **`TextStreamer`** gives token-by-token output on §3.8.
- **Page construction**: [`adding-a-task-page.md`](../guides/adding-a-task-page.md). Read §0 first.
- **In-repo standards**: [`model-page-pattern.md`](../standards/model-page-pattern.md) (the four-slot
  contract), [`adding-a-model.md`](../guides/adding-a-model.md) §8.
