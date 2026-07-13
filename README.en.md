# Apple Local OCR

[简体中文](README.md) | English

Recognize text in images, screenshots, and scanned PDFs locally with Apple Vision on macOS. No API key is required. The script does not upload input files or call cloud OCR services.

It can be installed as a Codex Skill or run directly as a Swift command-line tool.

## Features

- Supports PNG, JPEG, HEIC, TIFF, GIF, BMP, WebP, and PDF
- Processes individual files, multiple files, directories, and recursive batches
- Recognizes Simplified Chinese and English by default, with support for other Vision language codes
- Provides accurate and fast recognition modes
- Produces plain text or structured JSON
- Includes confidence scores, page numbers, image dimensions, and text coordinates in JSON output
- Processes multi-page PDFs and multi-frame images page by page or frame by frame
- Preserves successful results when an individual input fails

## Requirements

- macOS
- Apple Vision framework
- Swift command-line tools

If `/usr/bin/swift` is unavailable, install the Xcode Command Line Tools:

```bash
xcode-select --install
```

The current version has been verified on macOS 26.0 with Apple Swift 6.3.3. Earlier macOS versions have not yet been systematically tested.

## Install as a Codex Skill

```bash
CODEX_HOME="${CODEX_HOME:-$HOME/.codex}"
mkdir -p "$CODEX_HOME/skills"
git clone https://github.com/yikunluo92/apple-local-ocr.git \
  "$CODEX_HOME/skills/apple-local-ocr"
```

After installation, ask Codex to “use Apple Local OCR to recognize this PDF” or “run local OCR on this image folder.”

## Run Directly

From the repository directory, run:

```bash
/usr/bin/swift scripts/apple_local_ocr.swift \
  --mode accurate \
  --languages zh-Hans,en-US \
  --format text \
  -- /absolute/path/to/input
```

Recognize an entire directory and write the result to a file:

```bash
/usr/bin/swift scripts/apple_local_ocr.swift \
  --recursive \
  --output-file /absolute/path/result.txt \
  -- /absolute/path/to/folder
```

Produce JSON with confidence scores and coordinates:

```bash
/usr/bin/swift scripts/apple_local_ocr.swift \
  --format json \
  --output-file /absolute/path/result.json \
  -- /absolute/path/to/scan.pdf
```

Place every input path after `--`.

## Options

| Option | Description |
| --- | --- |
| `--mode accurate\|fast` | Recognition quality; default: `accurate` |
| `--languages CODE,CODE` | Vision language codes; default: `zh-Hans,en-US` |
| `--format text\|json` | Output format; default: `text` |
| `--output-file PATH` | Write results to the specified file |
| `--recursive` | Process input directories recursively |
| `--dpi NUMBER` | PDF rendering resolution; default: 200 |
| `--max-pixels NUMBER` | PDF page pixel cap; default: 25000000 |
| `--minimum-text-height NUMBER` | Vision minimum text height, from 0 to 1 |
| `--no-language-correction` | Disable Vision language correction |
| `--help` | Show help |

## Output and Exit Codes

- Exit code `0`: every input succeeded
- Exit code `1`: at least one input failed; successful results are still preserved
- Exit code `2`: invalid arguments or no supported input was found

Text mode writes errors to standard error. JSON mode includes errors in the top-level `errors` array.

Vision's normalized coordinates use a bottom-left origin. JSON output also includes pixel coordinates with a top-left origin.

## Privacy

Recognition runs locally. The script contains no network requests and does not actively upload images, PDFs, or OCR results. Users remain responsible for protecting source material and output files.

## License

[MIT License](LICENSE)

## Disclaimer

Apple, macOS, and Vision are trademarks or product names of Apple Inc. This is an independent open-source project and is not affiliated with or endorsed by Apple Inc.
