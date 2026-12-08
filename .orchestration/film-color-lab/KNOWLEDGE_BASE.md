# Film Color Lab — shared knowledge base

This is a curated shared contract, not a substitute for primary sources or current repository code.

## Photographic film
Stock research must distinguish emulsion/sensitizing layers, spectral response, exposure latitude, sensitometric curves (toe/straight-line/shoulder), negative/positive density, D-min/D-max, masking/dye behavior, process chemistry (C-41/E-6/B&W), grain and format/speed dependencies. Include only properties supported by technical evidence.

A scan is a combined result of film, exposure, development, scanner illumination/sensor, scanner profile, inversion, white balance, lab operator, output transform, local corrections, compression and possible social-media edits. Do not attribute all scan appearance to emulsion.

Prefer primary manufacturer datasheets/process documents, imaging-science publications, provenance-known scans and controlled comparisons. Record title, publisher, URL, date, exact stock/version, page/section and supported claim.

## Color science
Identify the domain of every operation: scene-linear RGB, display-linear RGB, encoded RGB (primaries and transfer function), XYZ (white point), CIELAB/CIEDE2000 assumptions, OKLab/OKLCh, output profile. Required concepts: transfer functions, exposure, camera characterization, white balance, chromatic adaptation, tone response, hue/chroma/luminance interaction, neutral axis, gamut mapping, clipping, LUT interpolation and precision.

Never compare values from different spaces/transforms as directly comparable. Match geometry/crop, exposure assumptions and output transform before image differences.

## RSP architecture
`AGENTS.md` is authoritative. Current documented architecture includes Apple CIRAWFilter base decode; explicit decoder settings and reproducible DecodeRecipe; per-model correction before Apple's tone; pure-Swift math separated from Core Image; film looks applied after a valid base render. Current docs describe an OKLab LookSpec converted to a 33³ cube. Inspect source before changing domain/size; do not silently impose a proposed 65³ Display-P3 cube. Stock mapping, LookSpec and finishing effects are distinct. Plugins must follow AGENTS.md.

## Look design
Every look specifies identity, intended use, evidence grade, tone/contrast, hue/chroma behavior for warm colors/reds/yellows/greens/cyans/blues/purples, skin, neutrals, shadows, highlights, grain/halation/vignette separately, target scenes, weaknesses and differentiation. Convert “warm”, “vibrant”, “soft” into testable regional behavior.

## Skin
Distinguish skin detection, skin protection and skin rendering. Evaluate diverse skin tones, illumination and mixed light. Preserve facial depth, texture, highlight detail and local contrast. Use confidence-weighted masks and conservative fallback. Treat design docs as proposals until source/tests verify implementation.

## QA
Use the normal RSP pipeline for product claims. Keep tuning and holdout sets separate. View actual renders/contact sheets. Report per-scene metrics and failures, not only aggregates. ΔE00 vs appleDefault measures baseline deviation, not film fidelity. Film-scan ΔE is meaningful only with provenance, aligned pixels/patches and documented color management. Check clipping, black percentiles, local contrast, halo, banding, hue discontinuity, skin, neutral drift, grain and look distinctiveness. Label source inspection, unit tests, raw-bench, CI and device evidence separately.

## Evidence grades
- A: primary manufacturer/technical documentation; factual only within its scope.
- B: provenance-known original scan with processing/scan path; appearance of that sample/path.
- C: controlled comparison with capture/color-management conditions recorded.
- D: expert interpretation supported by multiple credible sources.
- E: hypothesis, incomplete provenance or creative proposal; proposal only.

## Rights
Use user-supplied, licensed or otherwise permitted references. Do not commit third-party images, vendor LUTs or proprietary presets without rights clearance. Record source URL and rights status.
