# MORO — Standardized Photography Reference Set
**Status:** Shooting brief / v1.0  
**Owner:** MORO product + RSP image pipeline  
**Purpose:** Produce one fixed, rights-cleared source set that can be rendered through every MORO film stock/look. The same original frame, crop and base-develop settings must be used for every look so comparisons are fair.

---

## 1. Objective and scope

Capture **6 deliberately designed scenes**. Five are the core set; Scene 06 is strongly recommended because tungsten/mixed indoor light exposes colour-cast and skin-protection problems that daylight scenes cannot.

| ID | Scene | Primary things this scene must reveal | Target time |
|---|---|---|---|
| S01 | Portrait / Skin | Skin hue, skin luminance, highlight roll-off, shadow detail | 08:00–10:00 or 15:30–17:00 |
| S02 | Travel / Landscape | Sky blues, foliage greens, water, distant haze, highlight retention | 08:00–10:00 or 15:00–16:30 |
| S03 | Café / Lifestyle | Warm neutrals, wood, ceramic, food, window highlights, indoor/outdoor balance | 08:00–10:00 |
| S04 | Night / Street | Neon, LED signs, deep shadows, saturated reds/blues, point-light halation | 19:00–21:00 |
| S05 | Colour / Still Life | Hue separation, saturation, neutral axis, red/orange/green/blue/purple behaviour | 10:00–14:00 in controlled shade/studio |
| S06 | Tungsten / Indoor Portrait | Warm practical lights, mixed colour temperature, skin under artificial light | 19:00–21:00 |

**Non-goal:** These are not six advertising photos chosen only because they look beautiful. They are a repeatable visual test suite. A scene should contain enough controlled colour and tonal information to expose differences between stocks.

## 2. Source-set rules (must not drift)

1. Capture each scene once as the canonical source. Do not choose a different source photo for different stocks.
2. Keep the original RAW/DNG untouched. Never bake a film look, filter, auto-enhance, denoise, sharpen, portrait retouch or AI edit into the source.
3. Keep one canonical crop/aspect ratio per scene. All stock previews use the same crop and framing.
4. Record capture metadata and a SHA-256 checksum for every source file.
5. If a source is replaced, increment `sourceSetVersion`; do not silently overwrite it.
6. Get written model/property releases where applicable and retain the photographer's commercial usage rights. Do not use images whose license prohibits bundling them inside a photo-editing app or a comparable image collection.
7. Prefer a commissioned shoot or the user's own shoot. Public datasets are not automatically safe for commercial redistribution; check the exact file-level license and attribution obligations before use.

## 3. Global capture protocol

### Camera and file format
- Preferred: a camera/phone that can produce genuine RAW/DNG. Use the same camera body and lens for all six scenes where practical.
- Use the main camera / approximately 24–28 mm full-frame equivalent for the default set. For S01/S06, use a natural portrait perspective (approximately 50–70 mm equivalent); do not use an artificial depth/portrait blur mode.
- Capture RAW/DNG + a reference JPEG/HEIC for contact-sheet browsing. The RAW/DNG is the rendering source.
- Use a tripod for S05 and whenever shutter speed would otherwise force inconsistent framing. Handheld is acceptable for people and street scenes if focus is reliable.
- Disable creative filters, scene effects, beauty/skin smoothing, digital zoom and in-camera look profiles. Do not use computational portrait blur.
- Keep lens, focal length and orientation fixed within each scene's final selected frame.

### Exposure, focus and white balance
- Use manual exposure where available. Protect important highlights; do not deliberately underexpose to create a mood.
- Target a well-exposed RAW with no meaningful clipping in important skin, sky, signage or coloured objects. Small specular clipping (bulbs/reflections) is acceptable in S04/S06.
- Record shutter, aperture, ISO, focal length, exposure compensation and the selected WB value. Do not use Auto WB as the only record: capture a neutral reference (grey card) in a companion frame.
- Focus on the primary subject. For portraits, focus on the nearer eye.
- Avoid changing exposure between near-identical takes unless bracketing is intentional. If bracketing, mark the chosen master explicitly; do not merge HDR frames for v1.

### Reference frames and colour calibration
- At each location/light setup, take one additional calibration frame with a neutral grey card and, ideally, a ColorChecker. Keep this frame in the private source archive; it need not appear in the app.
- Photograph the chart in the same light and camera position as the scene, without casting a shadow on it.
- The chart frame is for diagnosing capture/WB/colour issues, not for forcing every film look to reproduce a chart perfectly.
- Do not include a grey card or chart in the final editorial preview unless it is intentionally part of S05.

### Composition and framing
- Compose for a clean 4:5 master crop, with enough extra space around the subject to derive 1:1 and 3:2 crops later.
- Keep the main subject and important colour cues away from the extreme edges.
- Avoid text/logos/watermarks, visible brand marks, busy backgrounds and accidental personal information.
- Make each scene feel like a believable travel/lifestyle photograph, not a laboratory test chart.

## 4. Scene-by-scene shooting brief

### S01 — Portrait / Skin

**Purpose:** The most important human-colour test. It must reveal whether a stock keeps skin believable while changing the surrounding scene, and whether highlights on skin roll off smoothly.

**Choose the location**
- Open shade outdoors: a shaded sidewalk, courtyard, veranda or the edge of a building.
- Prefer a location with a softly lit background and some greenery or a warm neutral wall.
- Avoid direct midday sun, patchy tree shadows across the face, coloured shop lighting and strongly reflected green light.

**Subject and styling**
- One adult model, with informed written permission for commercial app use.
- Natural skin texture; no beauty filter, heavy makeup, glossy highlight makeup or retouching.
- Clothing: one warm-neutral garment (cream, beige, muted terracotta) plus a small secondary colour (muted blue/green). Avoid neon clothing.
- Include both face and upper body. Keep hair detail and some darker fabric visible.

**Composition**
- Vertical 4:5. Medium close-up, shoulders/chest visible; face occupies about 25–35% of image height.
- Place the face slightly off-centre; leave enough background on one side to show colour response.
- Include a bright but non-clipped background patch and a darker area with recoverable texture.
- Shoot a natural expression, looking slightly off-camera; avoid an exaggerated fashion pose.

**Palette / objects**
- Skin, cream/beige, muted terracotta, natural green, a small cool-blue accent.
- Background should contain at least one neutral and one chromatic area.

**Time and light**
- Best: 08:00–10:00 or 15:30–17:00.
- Use open shade with soft directional daylight. Keep the face evenly lit; a white reflector may lift shadows but must not create a visibly artificial fill.
- Do not make golden-hour orange light the only portrait reference. The goal is to test neutral daylight skin.

**Capture checklist**
- [ ] Eye in focus; visible pores/hair detail.
- [ ] No clipped forehead/cheek highlights.
- [ ] Face has both lit and shadow-side tonal information.
- [ ] Skin is not contaminated by strong coloured bounce.
- [ ] Calibration frame captured in the same light.

**Reject if:** skin is heavily retouched, the face is tiny, the scene is entirely backlit silhouette, or the light makes skin uniformly orange/magenta.

---

### S02 — Travel / Landscape

**Purpose:** Test sky hold, blue/cyan separation, green foliage, water, distant contrast and highlight handling.

**Choose the location**
- A real travel scene with a visible horizon or layered depth: coastal viewpoint, riverfront, lake, rice fields, park, mountain viewpoint or city waterfront.
- Prefer a scene with sky + foliage + water/architecture in the same frame.
- Avoid a featureless cloudless sky occupying almost the entire image, or a landscape that is only green.

**What must be in frame**
- Blue sky with a few clouds or a clear tonal gradient.
- Green foliage in at least two brightness levels.
- One warm element: earth, brick, roof, sand or wooden structure.
- A distant layer (hill/buildings) and a foreground layer.
- Water is desirable but optional.

**Composition**
- Landscape 3:2 master, with a safe central composition that can also crop to 4:5.
- Use foreground / middle ground / background. Horizon around the upper or lower third, not through the centre unless the reflection is the subject.
- Keep sky, foliage and warm element all large enough to inspect at preview size.
- Avoid tiny distant subjects and excessive empty sky.

**Palette / objects**
- Sky blue/cyan, at least two greens, warm earth/brick, neutral grey/stone; optional water blue.
- The image should contain both saturated and muted colour.

**Time and light**
- Best: 08:00–10:00 or 15:00–16:30 for readable colour and dimensional light.
- A second take near midday (11:00–13:00) is useful only if it retains texture in bright sky and foliage; do not make harsh noon light the only master.
- Avoid heavy haze, rain, blown cloud highlights and deep sunset colour casts for the canonical frame.

**Capture checklist**
- [ ] Sky has tonal variation and no large clipped region.
- [ ] Foliage contains texture, not a flat dark mass.
- [ ] At least one warm colour contrasts with greens/blues.
- [ ] Distant detail remains visible.
- [ ] Calibration frame captured.

**Reject if:** sky is blank white, foliage is crushed, or the whole frame is dominated by one hue.

---

### S03 — Café / Lifestyle

**Purpose:** Test warm/cool neutral rendering, wood, cream ceramics, food, window highlights and mixed indoor/outdoor dynamic range. This is a key MORO editorial scene.

**Choose the location**
- A café with a large window or open frontage, wood furniture and a simple uncluttered table.
- Prefer real daylight entering from one side. A view to the street or greenery outside is a plus.
- Avoid a venue lit entirely by coloured LEDs or a very dark interior.

**What must be in frame**
- Wooden table or chair.
- White/cream ceramic cup or plate.
- Coffee/tea and a small food item with natural colour.
- Linen/paper/book or another matte neutral.
- Window/background with brighter daylight.
- Optional hand/person, but the scene must still read clearly without a face.

**Composition**
- 4:5 vertical editorial frame, shot at table height or a modest 30–45° overhead angle.
- Keep the cup/food as the main subject; include wood grain and a visible window/background.
- Use foreground object + middle-distance context. Avoid arranging every object in a perfect flat lay.
- Leave negative space; do not crowd the frame with props.

**Palette / objects**
- Walnut/honey wood, cream/ivory, coffee brown, muted green, one restrained red/orange food accent.
- Include a neutral white/cream object so colour casts are easy to spot.

**Time and light**
- Best: 08:00–10:00, when window light is soft and directional.
- Place the table near a window, not directly in a hard sun patch.
- Turn off mixed overhead lights if daylight is sufficient. If practical lights remain on, record that fact and keep them out of the neutral reference area.
- Avoid late afternoon orange light as the only café reference.

**Capture checklist**
- [ ] Cream ceramic remains textured and not clipped.
- [ ] Wood grain is visible.
- [ ] Coffee/food colours look natural in the neutral reference.
- [ ] Window highlights retain some structure.
- [ ] At least one neutral and one green/red accent are visible.

**Reject if:** all objects are the same brown tone, the window is completely blown, or the image looks like a staged product catalogue.

---

### S04 — Night / Street

**Purpose:** Test saturated light sources, neon/LED colour, shadow separation, black level, halation and whether saturated colours bleed into nearby neutrals.

**Choose the location**
- A real urban street after dark with several different light sources: shop sign, street lamp, vehicle lights, lit window or a small neon sign.
- Choose a safe, publicly accessible position. Do not photograph identifiable strangers as the main subject without permission.
- Prefer a scene with a dark foreground and some midtone detail.

**What must be in frame**
- At least two different coloured light sources (for example red/orange and blue/cyan).
- A neutral light source (white street lamp or lit window).
- Dark shadow area with texture: pavement, wall, clothing or foliage.
- Optional person/vehicle as a scale cue, without making the frame dependent on a recognisable face.
- Some bright point lights to inspect halation.

**Composition**
- Landscape 3:2 or vertical 4:5 depending on location; choose one master orientation and keep it fixed.
- Build depth with foreground shadow, mid-ground subject and bright background signs.
- Do not point directly into every light source; retain context around the lights.
- Keep a dark textured area in the frame, not only black sky.

**Palette / objects**
- Deep navy/blue, cyan, red/orange, neutral white, dark charcoal.
- Include at least one coloured sign adjacent to a neutral wall or object to reveal colour spill.

**Time and light**
- Best: 19:00–21:00, after the sky has become dark enough but before the street is empty.
- Expose for the scene, protecting important sign detail; a few clipped bulbs are acceptable.
- Use a stable support if shutter speed becomes too slow. Avoid computational Night Mode stacking for the canonical RAW if it changes the capture pipeline unpredictably; if used, document it and keep a native RAW capture as the source.

**Capture checklist**
- [ ] Red and blue/cyan remain distinguishable.
- [ ] White light does not become an extreme colour cast.
- [ ] Dark pavement/wall retains texture.
- [ ] Bright signs retain internal detail where possible.
- [ ] Point lights are present for halation review.

**Reject if:** the whole image is underexposed, all shadows are crushed, or only one giant neon sign fills the frame.

---

### S05 — Colour / Still Life

**Purpose:** A controlled diagnostic scene for hue shifts, saturation, density, neutral drift and colour separation. This is less editorial and more useful for engineering QA.

**Choose the location**
- A shaded outdoor table or a studio with a large soft light source.
- Use a matte neutral background (light grey, warm grey or off-white). Avoid glossy coloured surfaces.
- Keep the camera and objects fixed on a tripod.

**Objects**
- Six to eight matte objects with distinct colours: red, orange, yellow, green, cyan/blue, deep blue and purple.
- Add a neutral white/cream object, a middle-grey object and a dark charcoal object.
- Prefer real objects/materials (fruit, fabric, painted ceramic, paper, book cover) over glossy plastic.
- Include at least one textured surface and one smooth matte surface.
- Avoid brand logos, printed gradients and fluorescent/neon materials.

**Composition**
- 4:5 vertical, three-quarter view or slightly elevated angle.
- Arrange objects in a loose, balanced cluster with clear separation; do not let colours overlap.
- Each colour patch should be large enough to inspect at 100% and in a small thumbnail.
- Place neutral objects near the centre and near an edge to reveal uneven lighting.
- Keep the grey card/ColorChecker out of the hero composition; shoot a separate calibration frame.

**Palette**
- Clear red, orange, yellow, green, cyan, blue, purple, cream, middle grey and charcoal.
- Aim for varied luminance, not just maximum saturation. Include muted versions where possible.

**Time and light**
- Best: 10:00–14:00 in open shade, or controlled studio light around daylight (approximately 5000–5600 K).
- Use one large diffused source. Keep illumination even; avoid hard shadows and specular reflections.
- Record light source and WB. Do not change the setup between takes.

**Capture checklist**
- [ ] All target hues are present and separated.
- [ ] Neutral objects show no obvious lighting gradient.
- [ ] No channel clipping on coloured objects.
- [ ] Surface texture is visible.
- [ ] Calibration frame captured.

**Reject if:** objects are glossy, colours are fluorescent, the lighting is uneven, or any colour is too small to inspect.

---

### S06 — Tungsten / Indoor Portrait (strongly recommended)

**Purpose:** Expose failures under warm practical lighting and mixed colour temperatures. It is particularly useful for testing skin protection, neutral drift and how warm looks behave indoors.

**Choose the location**
- A home, restaurant or small interior with warm practical lamps (approximately 2700–3200 K) and a cooler window or doorway spill if possible.
- Prefer a believable evening setting, not a deliberately theatrical orange set.
- Avoid RGB gaming lights and heavily coloured decorative LEDs.

**Subject and styling**
- One adult model with the same release requirements as S01.
- Natural skin and restrained makeup.
- Clothing in cream, dark navy or muted green; avoid orange/red clothing close to the face.

**What must be in frame**
- Face with both lit and shadow sides.
- One warm practical lamp or visible warm-lit surface.
- A neutral object (cream wall, white mug, paper or shirt).
- A cooler area/background if mixed light is available.
- Some deep shadow detail.

**Composition**
- Vertical 4:5, medium portrait; face occupies about 20–30% of image height.
- Include the practical lamp or its light spill, but do not let the bulb dominate the frame.
- Place the neutral object close to the face's light direction so its colour can be compared with skin.
- Keep the background simple.

**Palette**
- Warm amber, cream, dark navy/green, neutral white/grey, natural skin.
- The warm source should be visible as warm, but skin should not be completely orange.

**Time and light**
- Best: 19:00–21:00.
- Use the practical lamp as the key or one of the key sources. If mixed daylight is used, record both sources and their approximate colour temperatures.
- Capture one frame under warm-only light and, if possible, one mixed-light frame. Select one canonical master and identify the other as an optional variant; do not silently substitute between stocks.

**Capture checklist**
- [ ] Skin retains believable hue under warm light.
- [ ] Cream/white object is visibly warm but not an extreme orange.
- [ ] Shadow-side face detail remains.
- [ ] Warm practical source is visible without dominating.
- [ ] Calibration frame captured under the same mixed light.

**Reject if:** face is lit only by a saturated RGB source, skin is clipped, or the scene has no neutral reference.

## 5. Recommended shooting schedule

A practical two-session plan:

**Session A — Daylight (morning)**
1. S01 Portrait / Skin — 08:00–09:00, open shade.
2. S03 Café / Lifestyle — 09:00–10:00, window light.
3. S02 Travel / Landscape — 10:00–11:00, choose a location with sky and foliage.
4. S05 Colour / Still Life — 11:00–12:00, open shade or controlled soft light.

**Session B — Evening**
1. S06 Tungsten / Indoor Portrait — 19:00–20:00.
2. S04 Night / Street — 20:00–21:00.

The order can change to suit travel distance. Preserve the specified light conditions rather than forcing a scene into the wrong time slot.

## 6. Selection and acceptance gate

Capture 5–10 candidate frames per scene, then select **one canonical master** per scene. Do not pick the frame with the strongest preset-like mood; pick the frame with the most useful and technically sound information.

A master is accepted only when:
- The primary subject is sharp and composition is intentional.
- Important highlights are not irrecoverably clipped.
- Shadows contain usable detail.
- The scene contains the required palette and tonal range.
- No filter, retouching, AI enhancement or baked-in look is present.
- The RAW/DNG opens successfully in the RSP pipeline.
- A matching calibration frame and capture metadata exist.
- Usage rights and model/property releases are documented.

If a scene fails, reshoot it. Do not compensate by editing the source.

## 7. Asset naming and manifest

Use stable IDs; do not use descriptive filenames that change when the editorial title changes.

Suggested private source archive:

```text
reference-set/
  v1/
    S01-portrait-skin/
      source.dng
      calibration.dng
      capture.json
      release.txt
    S02-travel-landscape/
      source.dng
      calibration.dng
      capture.json
    S03-cafe-lifestyle/
      source.dng
      calibration.dng
      capture.json
    S04-night-street/
      source.dng
      calibration.dng
      capture.json
    S05-colour-still-life/
      source.dng
      calibration.dng
      capture.json
    S06-tungsten-portrait/
      source.dng
      calibration.dng
      capture.json
```

Example `capture.json`:

```json
{
  "sceneId": "S01",
  "sourceSetVersion": 1,
  "captureDate": "YYYY-MM-DD",
  "camera": "camera and model",
  "lens": "lens / equivalent focal length",
  "focalLength": "35mm-equivalent",
  "iso": 100,
  "shutter": "1/250",
  "aperture": "f/2.8",
  "exposureCompensationEV": 0,
  "whiteBalance": "manual value or recorded auto value",
  "lightDescription": "open shade, daylight",
  "orientation": "portrait",
  "selectedMaster": true,
  "sourceSHA256": "..."
}
```

A set-level manifest should additionally record:
- `sourceSetId`: `moro-reference-v1`
- `sourceSetVersion`: integer
- `sceneId` and source filename
- SHA-256 for source and calibration files
- Photographer, rights owner, license/contract reference
- Model/property release reference where applicable
- Capture date and camera/lens
- Notes on any known limitations

## 8. Rendering protocol for RSP comparison

For every stock/look:
1. Decode the same canonical RAW using the same RSP build, decoder version, base settings and scene-analysis policy.
2. Apply only the stock/look-specific settings being evaluated. Do not change exposure, crop, WB or base decode per stock to make one look more attractive.
3. Apply one fixed crop and output transform for every look.
4. Keep grain/halation/vignette enabled if the goal is a complete stock preview; also export a colour-only diagnostic when investigating the LookSpec separately.
5. Record RSP commit, engine/decoder version, stock ID, look ID, arguments, render settings and output checksum.
6. Generate a contact sheet with identical ordering and image dimensions for all stocks.

**Important separation:** the source RAWs and calibration frames belong in a private archive, not in the app bundle and not in this repository. This repository may contain this shooting spec and non-sensitive manifest/schema examples. Rendered app previews belong to MORO's app asset pipeline; QA masters belong in a controlled QA archive. Do not commit personal/model RAWs or rendered bench outputs here.

## 9. Preview export recommendations

- QA master: 16-bit TIFF or another lossless format, with the output colour space explicitly recorded.
- App preview: JPEG, sRGB, long edge approximately 1,400–1,600 px, quality around 88–92; generate a small thumbnail separately if needed.
- Keep the exact same crop and aspect ratio across all stocks for a given scene.
- Do not embed image binaries in stock JSON. JSON should contain stable scene IDs and relative asset paths/URLs only.
- Store `sourceSetVersion`, `renderVersion`, `engineVersion`, `lookId`, `stockId` and `generatedAt` with the QA manifest.

## 10. Final deliverables

- [ ] Six accepted canonical RAW/DNG source frames (S01–S06).
- [ ] Six matching calibration frames (grey card / ColorChecker).
- [ ] Six capture metadata files and SHA-256 checksums.
- [ ] Model/property releases and commercial usage rights, where applicable.
- [ ] One immutable `moro-reference-v1` manifest.
- [ ] A first RSP contact sheet rendering every selected stock/look against all six scenes.
- [ ] QA notes identifying which scenes reveal skin, sky, foliage, neutral, night-light and tungsten problems.

**Release rule:** no stock is considered visually reviewed from a different source image than another stock. The reference set is fixed; only the stock/look rendering changes.
