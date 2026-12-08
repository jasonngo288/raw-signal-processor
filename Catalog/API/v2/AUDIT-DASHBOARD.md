# RSP Film Stock Audit Dashboard

> Branch: `codex_master_look`  
> Catalog revision: 40  
> Snapshot: 2026-12-08  
> Scope: `catalog-stocks.json`, `catalog-stock-details.json`, `catalog-looks.json`.

## Executive summary

- 22 stock entries are defined in the v2 stock list.
- The catalog provides stock metadata, editorial descriptions, processing arguments and LookSpec mappings.
- **Configured does not mean visually verified.** This dashboard audits current JSON intent and known gaps; it does not claim every stock has passed render QA or matches a real film scan.
- No stock should be labelled `film-matched` until it has reference scans, reproducible RSP renders and multi-scene review.

## Status legend

| Status | Meaning |
|---|---|
| CONFIGURED | Stock metadata, detail record and look mapping exist. |
| PARTIAL | Some intended behavior is represented, but metadata consistency or important rendering behavior remains unproven. |
| NOT VERIFIED | No qualifying rendered evidence or real-film scan comparison has been recorded in this audit. |
| BLOCKED | Missing stock/detail/look mapping or a known failed acceptance criterion. |

## Stock-by-stock audit

Original film reference is internal traceability, not app-facing branding. When the repository does not explicitly establish a source, it is marked unknown rather than guessed.

| Stock / ISO | Original film / color reference | What is implemented | What is not proven / not done | Improvement required | Status |
|---|---|---|---|---|---|
| **Daybreak 200** (`rr-daybreak-200`) | Not declared; warm everyday direction. | Honey-gold warmth, green-leaning shadows, emerald foliage, lifted blacks; ISO 200, medium grain. | No proof of stable yellow/skin/green under sun, shade and indoor light; characteristics array is empty. | Add portrait, foliage and cafe fixtures; test skin/green overlap; declare source reference or retain generic identity. | CONFIGURED · NOT VERIFIED |
| **X3001 400** (`rr-x3001-400`) | Original emulsion not verified; do not infer from code. | Natural color-negative scan direction, emerald foliage, restrained cyan-green shadows, pale silver-cyan highlights, soft transitions, visible ISO 400 grain. | Stock metadata says warm while look description leans cyan-green; organic grain and skin behavior lack render evidence. | Reconcile temperature metadata; test skin, neutral whites and foliage against real scan/reference. | PARTIAL · NOT VERIFIED |
| **Cobalt 400** (`rr-cobalt-400`) | Not declared; cool-blue daylight direction. | Silver whites, cobalt/cyan-blue sky, restrained foliage, held-highlight intent; medium grain. | Blue hue accuracy, neutral whites and skin in open shade are unverified. | Test sky/ocean/concrete/skin; separate blue from cyan; inspect highlight clipping and skin protection. | CONFIGURED · NOT VERIFIED |
| **Breeze 400** (`rr-breeze-400`) | Not declared; cool consumer-film direction. | Cool blue, teal shadows, muted foliage, lifted-black/matte intent, pronounced grain. | Possible conflict between matte/lifted-black summary and crisp-blue character; vintage-fade and grain behavior unmeasured. | Differentiate from Cobalt and Deep Blue; verify no haze and audit grain at native resolution. | PARTIAL · NOT VERIFIED |
| **Citrus 100** (`rr-citrus-100`) | Not declared; tropical vivid daylight direction. | Lime foliage, golden sand, vivid blue, clean whites, fine grain, high saturation/contrast. | Lime may become neon and blacks too dense; skin, highlight and ocean color are unverified. | Separate yellow-green from foliage; test beach/skin/sky; inspect channel clipping and shadow detail. | CONFIGURED · NOT VERIFIED |
| **Maple 100** (`rr-maple-100`) | Related to Reto Maple 100 characteristics in historical source notes; exact catalog ID mapping needs confirmation. | Crimson red, luminous gold, cyan-teal blues/shadows; light-leak metadata. | Roll-position light leak is not validated; red/cyan and grain have not been compared to a reference scan. | Record source mapping explicitly; test red foliage/skin/blue hour; ensure leak does not cover subjects. | PARTIAL · NOT VERIFIED |
| **Lamplight 800T** (`rr-lamplight-800t`) | Not declared in v2; tungsten-night/halation direction only. | Cool teal ambient, neutral-lamp intent, red-orange halation, tungsten balance, pronounced grain. | Do not assume a commercial-film match; skin is rated weak; lamp-core retention and halation are unverified. | Test neon/night portraits; protect skin from spill; evaluate chroma noise and grain at ISO 800. | CONFIGURED · NOT VERIFIED |
| **Chrome Archive 64** (`rr-chrome-archive-64`) | Not declared; warm slide-film direction, not a verified specific slide stock. | Amber highlights, brick reds, deep cyan-blue skies, olive foliage, firm shadows. | Firm blacks may crush shadow detail; skin density and highlight rolloff need current-revision evidence. | Test skin density, foliage hue continuity, sky banding, highlight rolloff and shadow separation. | PARTIAL · NOT VERIFIED |
| **Porcelain 160** (`rr-porcelain-160`) | Not declared in v2; clean portrait-first color direction. | Creamy highlights, smooth transitions, neutral whites, restrained saturation, good-skin intent. | Multi-skin-tone behavior, highlight texture and neutral whites under mixed light are unverified. | Test varied skin tones; measure skin hue/chroma drift; avoid waxy skin and lost local contrast. | CONFIGURED · NOT VERIFIED |
| **Moss 200** (`rr-moss-200`) | Not declared; earthy/olive generic direction. | Olive foliage, earthy brown, moss green, muted yellow and grounded shadows. | `personality.characteristics` is empty despite distinctive editorial claims; foliage may become muddy. | Align tags with description; test forest/park/skin in tree shade; inspect shadow color cast. | PARTIAL · NOT VERIFIED |
| **Souvenir 400** (`rr-souvenir-400`) | Not declared; nostalgic snapshot direction. | Warm mids, dusty blue, softened red, aged color, low contrast and saturation. | May be too close to Instant 640 or Daybreak 200; previous review flagged weak Souvenir/Instant separation. | A/B on identical scenes; clarify print-vs-negative identity; strengthen distinction or consider merging. | PARTIAL · NOT VERIFIED |
| **Prime Slide 100** (`rr-prime-slide-100`) | Not declared; clean slide-primary direction. | Strong blue sky, controlled red/yellow, firm contrast, clean color separation, fine grain. | Possible overlap with Spectrum 100; highlight and skin tolerance are unproven. | Compare directly with Spectrum on five scenes; differentiate palette/tonal response; inspect blue-sky clipping. | PARTIAL · NOT VERIFIED |
| **Silver 400** (`rr-silver-400`) | Not declared; silver-gelatin monochrome direction. | Monochrome look, luminous mids, rich blacks, controlled contrast, smooth highlights. | Channel mix for portrait/landscape, grain and highlight detail lack render evidence. | Test portrait/architecture/foliage; inspect skin luminance, highlight rolloff and grain; verify neutral monochrome. | CONFIGURED · NOT VERIFIED |
| **Violet 200** (`rr-violet-200`) | Not declared; experimental violet foliage transformation. | Plum-violet foliage shift, broad hue-transition intent, skin/luminance protection. | Banding and hue discontinuity risk; earlier candidate audit found a slope issue, so current revision must be retested. | Test varied foliage and hue continuity; measure skin drift; block release if banding remains. | PARTIAL · NOT VERIFIED |
| **Bypass 500** (`rr-bypass-500`) | Not declared; bleach-bypass/silvery high-contrast direction. | Silvery contrast, dense shadows, metallic cool highlights, muted color separation. | Shadow crush and weak skin are risks; no visual evidence proves the intended texture remains. | Test shadow detail/skin/neutral whites; retain dark-zone texture; distinguish from Street 400. | CONFIGURED · NOT VERIFIED |
| **Aqua Splash 600** (`aqua-splash-600`) | Project-defined Aqua Splash concept; no specific commercial film claim. | Cyan-blue sky/water, cool-green foliage, held highlights, tonal separation and visible fine-grain intent. | Cyan sky may look artificial; ocean/sky separation and skin neutrality are unverified; grain labels need measurement. | Test pool/coast/skin/foliage; separate cyan and blue; audit grain at export size and mixed light. | CONFIGURED · NOT VERIFIED |
| **Flashback 800** (`rr-flashback-800`) | Not declared; punchy party-snapshot direction. | Saturated reds/yellows, warm nostalgic cast, deep background, pronounced grain. | Flash skin may turn red; flash highlights and background shadow detail are unverified. | Test direct-flash indoor/night scenes; inspect red clipping, skin density, shadow detail and grain. | CONFIGURED · NOT VERIFIED |
| **Spectrum 100** (`spectrum-100`) | **Ektar 100-inspired per user brief**; not scan-matched or verified. | Vivid reds, deep blues, olive foliage, high color separation, fine grain, highlight-shoulder and sky-hold intent. | Does not yet fully express bright warm landscape brief; stock render has `exposureBias: +0.15`; perceived brightness, clean shadows and blue/ocean separation are unverified. | Ektar-inspired v2: set exposure bias to 0; shape midtones/tonal response; tune warm colors; separate sky blue/ocean cyan; retain highlight texture and clean shadow detail; QA five landscape scenes. | PARTIAL · NOT VERIFIED |
| **Street 400** (`rr-street-400`) | Not declared; urban consumer-color direction. | Cyan-green shadows, muted foliage, red accents, documentary grain. | Potential overlap with Bypass 500/Breeze 400; skin in mixed street lighting is unverified. | Test urban daylight/night; protect skin neutrality; separate red accents from global saturation; audit grain. | PARTIAL · NOT VERIFIED |
| **Instant 640** (`rr-instant-640`) | Not declared; instant-print color direction. | Creamy whites, soft defined contrast, restrained warm palette, pastel intent. | Needs clear distinction from Souvenir 400; pronounced grain metadata requires output-size verification. | A/B portrait/still life; check white point, pastel hue and grain; decide if difference is perceptually meaningful. | PARTIAL · NOT VERIFIED |
| **Cinema Day 250** (`rr-cinema-day-250`) | Not declared; daylight-cinema color direction. | Neutral-skin foundation, clean blue, warm highlights, soft rolloff and held-sky intent. | Film-negative density/print response is not demonstrated; may overlap X3001 or Porcelain in softness/skin. | Test landscape/portrait/high-contrast daylight; define cinema-vs-negative identity; measure skin, blue and highlights. | PARTIAL · NOT VERIFIED |
| **Deep Blue 400** (`deep-blue-400`) | Not declared; cool-blue daylight direction. | Cool balance, blue-shifted shadows/highlights, deep cyan/blue bands, halation and fine grain. | Possible overlap with Cobalt 400; halation not explicit in stock personality; `sourceLookId` needs traceability. | A/B Cobalt/Deep Blue/Breeze; establish distinct role; inspect blue cast on neutrals/skin and halation. | PARTIAL · NOT VERIFIED |

## Cross-catalog findings

### Mapping and metadata integrity

- Validate every stock-list ID resolves to exactly one detail record.
- Validate every `processing.lookId` resolves to exactly one look definition.
- Validate `processing.arguments.stockId` equals the stock ID.
- Validate ISO, tungsten suffix, grain and editorial personality remain consistent across list/detail/look JSON.
- The v2 detail schema currently has no explicit `sourceFilm`/`inspiredBy`/reference-evidence field. Add internal-only traceability; use `unknown` when not verified.

### Known design and QA risks

- **Look overlap:** Souvenir 400 vs Instant 640; Cobalt 400 vs Deep Blue 400; Prime Slide 100 vs Spectrum 100; Breeze 400 vs Street 400 / Bypass 500.
- **Skin:** warm/vivid/cool stocks need portrait QA. `skin=good|medium|weak` is editorial metadata until measured against rendered images.
- **Highlight and shadow:** `shoulder`, `white`, `black`, `density` and `highlightDesat` do not prove highlight/shadow quality by themselves.
- **Sharpness:** fine grain is not the same as sharp detail. Audit native-resolution crops, edge overshoot, HF energy and flat texture separately.
- **Description drift:** align `characterLine`, `personality.characteristics`, editorial copy and LookSpec summary. Moss has an empty characteristics array despite a distinctive olive/earth description; X3001 temperature metadata should be checked against its cyan-green rendering direction.

## Recommended audit workflow

1. **Identity lock:** add internal-only `sourceFilm`, `sourceConfidence`, `sourceEvidence` and `referenceScanIDs`. Never infer emulsion from stock name or ISO.
2. **Scene fixtures:** render the same controlled RAW set for portrait/skin, landscape/foliage, blue sky + ocean, warm/red objects, high-contrast shadows and indoor mixed light/night. Keep tuning and holdout files separate.
3. **Pipeline lock:** record RSP version, catalog revision, stock ID, look ID, recipe, decode mode, camera model, output color space and export format for every render.
4. **Visual evidence:** store before/after and contact sheets per stock; include 100% crops for grain/detail, skin, sky, highlight and shadow.
5. **Metrics:** record ΔE00 where a real scan/reference exists; clippedFraction, blackP1/P5, meanY/medianY, meanChroma and localContrast; native edge overshoot, HF energy ratio and flat texture.
6. **Human review:** score reference resemblance, scene consistency, skin, color separation, highlight rolloff, shadow cleanliness and stock distinctiveness. Parameter inspection alone cannot pass a look.
7. **Release gate:** mark a stock verified only after mandatory scenes pass, no known banding/skin failure remains, and evidence is committed with the catalog revision.

## Priority backlog

| Priority | Work item | Acceptance criteria |
|---|---|---|
| P0 | Render evidence for all 22 stocks | Reproducible contact sheet per stock using identical fixtures; recipe and pipeline version stored. |
| P0 | Spectrum 100 Ektar-inspired v2 | Bright warm landscape response; no exposure-bias shortcut; warm colors and blue/ocean separation; held highlight texture; clean shadow detail; five-scene QA. |
| P0 | Source-film traceability | Every stock has explicit source reference or `unknown`, confidence, evidence and notes. |
| P1 | Distinctiveness audit | Resolve overlap pairs with same-image A/B; retain both only if perceptually distinguishable. |
| P1 | Skin and foliage audit | Portrait + foliage co-occurrence tests; skin hue/chroma and foliage hue continuity within agreed limits. |
| P1 | Native detail / grain audit | Native-resolution crop report for sharpness, grain visibility, texture and edge overshoot. |
| P2 | Editorial metadata consistency | Align names, characterLine, tags, bestFor, expectedResult and LookSpec summary. |

## Per-stock evidence record template

```yaml
stockId: <stable-stock-id>
stockName: <display-name>
catalogRevision: <revision>
sourceFilm: <verified-source-or-unknown>
sourceConfidence: <verified|probable|inspired|unknown>
sourceEvidence: <repo-path-or-reference-url>
lookId: <look-id>
rspVersion: <version-or-commit>
renderMode: <auto|explicit|...>
cameraModel: <camera-model>
fixtures:
  - <fixture-id>
evidence:
  contactSheet: <path>
  beforeAfter: <path>
  nativeCrops: <path>
metrics:
  clippedFraction: <value>
  blackP1: <value>
  blackP5: <value>
  meanY: <value>
  medianY: <value>
  meanChroma: <value>
  localContrast: <value>
  edgeOvershoot: <value>
  hfEnergyRatio: <value>
review:
  referenceResemblance: <pass|partial|fail|n-a>
  skin: <pass|partial|fail|n-a>
  highlights: <pass|partial|fail>
  shadows: <pass|partial|fail>
  distinctiveness: <pass|partial|fail>
  decision: <ship|retune|hold|retire>
```

## Audit boundary

This dashboard is based on the v2 JSON catalog and repository design notes. It does **not** claim that any stock has been rendered, visually approved, matched to a real film scan, or passed full multi-scene QA in this revision. A stock can be structurally configured while remaining visually not verified.

### Sources

- `Catalog/API/v2/catalog-stocks.json`
- `Catalog/API/v2/catalog-stock-details.json`
- `Catalog/API/v2/catalog-looks.json`
- `docs/input/doi-ten-film-stock-RR-2026-11-11.md` (historical internal source mapping; several identities are explicitly unverified)
- `docs/METRICS.md` (render metrics and native-detail audit definitions)
- `docs/ROADMAP.md` (pipeline implementation status and remaining lab/device evidence)
