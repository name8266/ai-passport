<p align="right">
  <a href="README.zh_CN.md">简体中文</a> · <strong>English</strong>
</p>

# Assets

This directory stores reusable fonts, images, music, and sound effects, organized by asset type.

Keep each asset in the matching subdirectory and document its destination, naming, integration method, and source/license. Do not mix binary assets with Markdown documentation.

## Fonts

Store reusable font files and generated font sources in `fonts/`.

- Use descriptive names that include the family, weight, size, and format when relevant.
- Document the source, license, character range, conversion command, and expected destination.
- Check Flash and internal-RAM impact before adding a font; the ESP32-C3 has no PSRAM.
- Do not commit fonts whose license does not permit redistribution.

Vice Grid's fixed Simplified Chinese HUD uses the 14- and 20-pixel, 4-bpp subsets under `fonts/`. The source is [Noto Sans CJK SC Regular, Sans2.004](https://github.com/notofonts/noto-cjk/blob/Sans2.004/Sans/OTF/SimplifiedChinese/NotoSansCJKsc-Regular.otf), under [SIL OFL 1.1](fonts/OFL-NotoSansCJK.txt); the source OTF is not bundled. Each generated file records its exact converter options. Use `npx --package lv_font_conv@1.5.3 lv_font_conv` with those options and the corresponding `.symbols.txt` inventory. The GTA component compiles these subsets only for the Vice Grid firmware. The fixed inventory does not support arbitrary street or place names.

Vice Grid's separate [place-label font](fonts/vice_grid_place_zh_14.c) uses the same source and license at 14 px and 2 bpp. It covers the 6,763 GB2312 level 1 and 2 hanzi, printable ASCII, and ellipsis, middle dot, and full-width parentheses. The [generator](fonts/generate_vice_grid_place_zh_14.py) defines the exact inventory and pins the source hash and converter version. Run `python3 assets/fonts/generate_vice_grid_place_zh_14.py /path/to/NotoSansCJKsc-Regular.otf` to regenerate it. Use it only for place labels, not as a global font. Text outside the inventory needs an explicit display fallback; this is not a complete Unicode or Chinese font.

## Images

Store reusable source images and generated display assets in `images/`.

| File | Dimensions and format | Use and source |
| --- | --- | --- |
| [`images/home.jpg`](images/home.jpg) | 3840 × 2160, JPEG | Product hero image embedded in both project README files to foreground AI Passport and its open, maker-oriented identity. |
| [`images/readme-hardware-specs.png`](images/readme-hardware-specs.png) | 2172 × 724, PNG RGBA | Optional technical infographic retained as a reference asset; it is no longer used as the homepage hero. Generated for this repository with the built-in image generation tool on 2026-09-17; the six labels and values were checked against the documented hardware contract. |
| [`images/logo-wordmark.png`](images/logo-wordmark.png) | 1648 × 336, PNG RGBA | Transparent black wordmark extracted from the repository's original `images/logo.png`; embedded in both project README files for light backgrounds. |
| [`images/logo-wordmark-dark.png`](images/logo-wordmark-dark.png) | 1648 × 336, PNG RGBA | White version of the extracted wordmark, used by the README `<picture>` element when GitHub is in dark mode. |

- Use descriptive names and document dimensions, pixel format, conversion steps, and destination.
- Prefer formats suitable for the 240 × 320 RGB565 display and account for Flash and internal RAM.
- Preserve editable sources where licensing permits, and record the source and license.
- Never commit device QR secrets, credentials, or personal data in images.

## Music and sound effects

Store reusable music and sound-effect sources in `music/`.

- Document the source, license, sample rate, bit depth, channels, conversion command, and destination.
- Prefer 16 kHz, 16-bit mono PCM when it matches the current BSP audio path.
- Check Flash and internal-RAM cost before embedding audio; stream or chunk long recordings.
- Do not commit media without redistribution permission.

## Vice Grid coastal dusk theme

The iPhone asset catalog ships an original illustrative coastal hero and an opaque 1024-pixel AppIcon. The artwork is decoration, shown only in idle views, not route or terrain data. The navigation map does not use game screenshots or game artwork. Inspiration: Rockstar North art director Aaron Garbut's account of pastel architecture, sunset lighting and colored neon in [the original graphics Q&A](https://www.gamespot.com/articles/grand-theft-auto-vice-city-graphics-qanda/1100-2881042/), and [Rockstar's Vice City gallery](https://www.rockstargames.com/games/vicecity). UIKit, the lock-screen widget and Passport share midnight blue, warm cream, mint for maneuvers, and bright pink reserved for the primary route. Keep all accents readable without depicting fictional streets during navigation.
