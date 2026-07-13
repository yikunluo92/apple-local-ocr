---
name: apple-local-ocr
description: Use Apple Vision on macOS to OCR local images, screenshots, scanned PDFs, or folders without uploading data or using an API key. Trigger when the user asks for “本地 OCR”, “本地ocr”, “离线 OCR”, “Apple OCR”, “Vision OCR”, “图片识字”, “截图取字”, “扫描 PDF 识别”, batch local OCR, or OCR results with confidence and coordinates. Support Chinese and English, accurate/fast modes, plain text output, and structured JSON output.
---

# Apple Local OCR

Use the bundled Swift CLI, built on `VNRecognizeTextRequest`, to recognize text entirely on the Mac with Apple Vision. Render PDF pages locally before recognition; do not call cloud OCR services.

## Run OCR

Resolve the skill directory explicitly, then pass every input path after `--`. The standard Codex installation path is shown below; if the skill is installed elsewhere, use the directory that contains this `SKILL.md` instead:

```bash
SKILL_DIR="${CODEX_HOME:-$HOME/.codex}/skills/apple-local-ocr"
/usr/bin/swift "$SKILL_DIR/scripts/apple_local_ocr.swift" \
  --mode accurate \
  --languages zh-Hans,en-US \
  --format text \
  -- /absolute/path/to/input
```

Accept image files, PDFs, and directories. Preserve the order of explicitly supplied paths and process each directory's supported files in filename order; add `--recursive` only when nested directories are in scope.

Use `--output-file /absolute/path/result.txt` for long or batch output. Keep the recognized text verbatim. Do not silently correct, rewrite, summarize, or discard uncertain text unless the user separately requests that transformation.

## Choose Output

- Use `--format text` for ordinary OCR. Separate multiple files, PDF pages, and multi-frame images with labeled headers.
- Use `--format json` when the user needs confidence, source/page metadata, image dimensions, or coordinates. Each observation includes Vision's normalized bottom-left bounding box and a pixel top-left bounding box.

Example structured run:

```bash
/usr/bin/swift "$SKILL_DIR/scripts/apple_local_ocr.swift" \
  --format json \
  --output-file /absolute/path/result.json \
  -- /absolute/path/to/scan.pdf
```

## Options

```text
--mode accurate|fast             Recognition quality; default: accurate
--languages CODE,CODE            Vision language codes; default: zh-Hans,en-US
--format text|json               Output format; default: text
--output-file PATH               Write output instead of stdout
--recursive                      Recurse through input directories
--dpi NUMBER                     PDF rendering resolution; default: 200
--max-pixels NUMBER              Cap rendered PDF page pixels; default: 25000000
--minimum-text-height NUMBER     Vision normalized minimum text height; default: 0
--no-language-correction         Disable Vision language correction
--help                           Show CLI help
```

Use `--mode fast` only when speed matters more than accuracy. Increase `--dpi` for unusually small print, while retaining the pixel cap unless the machine has enough memory.

## Handle Results

Check the process exit code. Exit `0` means every discovered input succeeded; exit `1` means at least one item failed, though other items may still have produced results; exit `2` means invalid arguments or no supported input.

For partial failures, retain successful OCR and report each failed source. For JSON, inspect the top-level `errors` array. For text, errors are written to stderr.

If the CLI reports that a requested recognition language is unsupported, rerun with a supported subset only after telling the user which requested language was removed. Never describe the workflow as local if any input was sent to a network service.
