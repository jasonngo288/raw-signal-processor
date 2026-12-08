# SkinToneRender test instructions

`SkinToneRender` is integrated into `Developer.finish()` as an optional second pass after the existing Vision person-level subject hold.

## Safety / default behavior

- `RenderSettings.skinToneRender` is optional; absent or `false` keeps the existing pipeline unchanged.
- The existing `skinProtection` behavior is not replaced.
- The new pass requires a Vision person mask and a colour look. Monochrome looks and stocks that disallow skin protection are skipped.
- The correction is constrained by person mask + Lab hue/chroma/luminance confidence. Stock defaults are provisional, not scan-calibrated.

## Run a comparison

From the repository root, use the same DNG, mode, stock, scale, and output settings for both renders:

```bash
swift run raw-bench render originals/IMG_1901.DNG --mode auto --stock rr-chan-dung-400 --out /tmp/skin-off.png
swift run raw-bench render originals/IMG_1901.DNG --mode auto --stock rr-chan-dung-400 --skin-tone-render --out /tmp/skin-on.png
```

Replace the sample DNG and stock with the file and stock you want to evaluate. The first command is the control; the second enables the new pass. Use a file that contains a clearly visible person because the pass is skipped when Vision did not produce a person mask.

## What to inspect

1. Compare skin hue and luminance; the pass should not bleach or uniformly pink-shift skin.
2. Inspect orange/brown clothing and background objects inside the person mask for false positives.
3. Check edge transitions around face, neck, hands, and hair for halos.
4. Compare several skin tones and lighting conditions (daylight, shade, warm indoor, backlight).
5. Inspect the render recipe decisions for a `[skinToneRender]` entry explaining applied or skipped behavior.

## Verification status

A successful build does not constitute visual validation. Review the paired output images before enabling this setting in the MORO app by default.
