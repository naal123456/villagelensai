# Pinned Tesseract language data

These files are repository-local runtime dependencies. Kannada and English
were promoted from the tested `smart-glasses-phase1` checkpoint.

| Language | SHA-256 |
|---|---|
| Kannada `kan` | `bd31e6b6ae93271e3bcf5383d306d8eefbb91542937cd6d735a5930c970e61d8` |
| English `eng` | `7d4322bd2a7749724879683fc3912cb542f19906c83bcc1a52132556427170b2` |
| Spanish `spa` | `6f2e04d02774a18f01bed44b1111f2cd7f3ba7ac9dc4373cd3f898a40ea6b464` |
| Catalan `cat` | `250db73cd5b380d2798581295dc12f20d0828cdb335a65d833d12dfdbf57117d` |
| Portuguese `por` | `c4932b937207a9514b7514d518b931a99938c02a28a5a5a553f8599ed58b7deb` |
| Arabic `ara` | `e3206d3dc87fd50c24a0fb9f01838615911d25168f4e64415244b67d2bb3e729` |
| French `fra` | `ced037562e8c80c13122dece28dd477d399af80911a28791a66a63ac1e3445ca` |

`kan.traineddata` is the official model downloaded from
`tesseract-ocr/tessdata_fast`. `eng.traineddata` was copied from the Tesseract
5.5.1 Homebrew installation. The travel models come from the official
[`tessdata_fast` 4.1.0 release](https://github.com/tesseract-ocr/tessdata_fast/tree/4.1.0).
The upstream language-data files use the [Apache 2.0 license](LICENSE).
