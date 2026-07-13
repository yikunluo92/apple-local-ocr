#!/usr/bin/env swift

import AppKit
import CoreGraphics
import Foundation
import ImageIO
import Vision

enum OCRCLIError: Error, CustomStringConvertible {
    case invalidArguments(String)
    case input(String)
    case processing(String)

    var description: String {
        switch self {
        case .invalidArguments(let message), .input(let message), .processing(let message):
            return message
        }
    }
}

struct Options {
    var mode = "accurate"
    var languages = ["zh-Hans", "en-US"]
    var format = "text"
    var outputFile: String?
    var recursive = false
    var dpi = 200.0
    var maxPixels = 25_000_000.0
    var minimumTextHeight = 0.0
    var usesLanguageCorrection = true
    var inputPaths: [String] = []
}

struct NormalizedBox: Encodable {
    let x: Double
    let y: Double
    let width: Double
    let height: Double
    let origin = "bottom-left"
    let unit = "normalized"
}

struct PixelBox: Encodable {
    let x: Double
    let y: Double
    let width: Double
    let height: Double
    let origin = "top-left"
    let unit = "pixel"
}

struct TextObservation: Encodable {
    let text: String
    let confidence: Double
    let boundingBox: NormalizedBox
    let pixelBoundingBox: PixelBox
}

struct OCRResult: Encodable {
    let source: String
    let page: Int?
    let frame: Int?
    let width: Int
    let height: Int
    let text: String
    let observations: [TextObservation]
}

struct OCRFailure: Encodable {
    let source: String
    let page: Int?
    let frame: Int?
    let message: String
}

struct JSONOutput: Encodable {
    let engine = "Apple Vision"
    let recognitionLevel: String
    let languages: [String]
    let usesLanguageCorrection: Bool
    let results: [OCRResult]
    let errors: [OCRFailure]
}

let usage = """
Apple Local OCR — on-device text recognition with macOS Vision

Usage:
  apple_local_ocr.swift [options] -- <image-or-pdf-or-directory> [...]

Options:
  --mode accurate|fast             Recognition quality (default: accurate)
  --languages CODE,CODE            Recognition languages (default: zh-Hans,en-US)
  --format text|json               Output format (default: text)
  --output-file PATH               Write output to a file instead of stdout
  --recursive                      Recurse through input directories
  --dpi NUMBER                     PDF render DPI (default: 200)
  --max-pixels NUMBER              PDF page pixel cap (default: 25000000)
  --minimum-text-height NUMBER     Normalized minimum text height, 0...1 (default: 0)
  --no-language-correction         Disable Vision language correction
  --help                           Show this help
"""

func parsePositiveDouble(_ value: String, option: String) throws -> Double {
    guard let number = Double(value), number > 0 else {
        throw OCRCLIError.invalidArguments("\(option) requires a positive number, got: \(value)")
    }
    return number
}

func parseArguments(_ arguments: [String]) throws -> Options {
    var options = Options()
    var index = 0
    var parsingOptions = true

    func requireValue(after option: String) throws -> String {
        guard index + 1 < arguments.count else {
            throw OCRCLIError.invalidArguments("Missing value after \(option)")
        }
        index += 1
        return arguments[index]
    }

    while index < arguments.count {
        let argument = arguments[index]
        if parsingOptions && argument == "--" {
            parsingOptions = false
        } else if parsingOptions && argument == "--help" {
            print(usage)
            exit(0)
        } else if parsingOptions && argument == "--mode" {
            let value = try requireValue(after: argument)
            guard value == "accurate" || value == "fast" else {
                throw OCRCLIError.invalidArguments("--mode must be accurate or fast")
            }
            options.mode = value
        } else if parsingOptions && argument == "--languages" {
            let value = try requireValue(after: argument)
            let languages = value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            guard !languages.isEmpty else {
                throw OCRCLIError.invalidArguments("--languages requires at least one language code")
            }
            options.languages = languages
        } else if parsingOptions && argument == "--format" {
            let value = try requireValue(after: argument)
            guard value == "text" || value == "json" else {
                throw OCRCLIError.invalidArguments("--format must be text or json")
            }
            options.format = value
        } else if parsingOptions && argument == "--output-file" {
            options.outputFile = try requireValue(after: argument)
        } else if parsingOptions && argument == "--recursive" {
            options.recursive = true
        } else if parsingOptions && argument == "--dpi" {
            options.dpi = try parsePositiveDouble(try requireValue(after: argument), option: argument)
        } else if parsingOptions && argument == "--max-pixels" {
            options.maxPixels = try parsePositiveDouble(try requireValue(after: argument), option: argument)
        } else if parsingOptions && argument == "--minimum-text-height" {
            let value = try requireValue(after: argument)
            guard let height = Double(value), height >= 0, height <= 1 else {
                throw OCRCLIError.invalidArguments("--minimum-text-height must be between 0 and 1")
            }
            options.minimumTextHeight = height
        } else if parsingOptions && argument == "--no-language-correction" {
            options.usesLanguageCorrection = false
        } else if parsingOptions && argument.hasPrefix("-") {
            throw OCRCLIError.invalidArguments("Unknown option: \(argument). Put input paths after --.")
        } else {
            options.inputPaths.append(argument)
        }
        index += 1
    }

    guard !options.inputPaths.isEmpty else {
        throw OCRCLIError.invalidArguments("No input paths supplied.\n\n\(usage)")
    }
    return options
}

let imageExtensions: Set<String> = [
    "bmp", "gif", "heic", "heif", "jpeg", "jpg", "png", "tif", "tiff", "webp"
]

func isSupportedFile(_ url: URL) -> Bool {
    let ext = url.pathExtension.lowercased()
    return ext == "pdf" || imageExtensions.contains(ext)
}

func collectInputs(from paths: [String], recursive: Bool) throws -> [URL] {
    let fileManager = FileManager.default
    var collected: [URL] = []

    for path in paths {
        let expanded = NSString(string: path).expandingTildeInPath
        let url = URL(fileURLWithPath: expanded).standardizedFileURL
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            throw OCRCLIError.input("Input does not exist: \(url.path)")
        }

        if !isDirectory.boolValue {
            guard isSupportedFile(url) else {
                throw OCRCLIError.input("Unsupported input type: \(url.path)")
            }
            collected.append(url)
            continue
        }

        if recursive {
            guard let enumerator = fileManager.enumerator(
                at: url,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
            ) else {
                throw OCRCLIError.input("Cannot enumerate directory: \(url.path)")
            }
            var children: [URL] = []
            for case let child as URL in enumerator where isSupportedFile(child) {
                children.append(child.standardizedFileURL)
            }
            collected.append(contentsOf: children.sorted {
                $0.path.localizedStandardCompare($1.path) == .orderedAscending
            })
        } else {
            let children = try fileManager.contentsOfDirectory(
                at: url,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles]
            )
            collected.append(contentsOf: children.filter(isSupportedFile).sorted {
                $0.path.localizedStandardCompare($1.path) == .orderedAscending
            })
        }
    }

    var seen: Set<String> = []
    let unique = collected.filter { seen.insert($0.path).inserted }
    guard !unique.isEmpty else {
        throw OCRCLIError.input("No supported images or PDFs were found")
    }
    return unique
}

func recognize(
    _ image: CGImage,
    orientation: CGImagePropertyOrientation = .up,
    source: URL,
    page: Int?,
    frame: Int?,
    options: Options
) throws -> OCRResult {
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = options.mode == "fast" ? .fast : .accurate
    request.recognitionLanguages = options.languages
    request.usesLanguageCorrection = options.usesLanguageCorrection
    request.minimumTextHeight = Float(options.minimumTextHeight)

    let handler = VNImageRequestHandler(cgImage: image, orientation: orientation, options: [:])
    try handler.perform([request])

    let swapsDimensions: Bool
    switch orientation {
    case .left, .leftMirrored, .right, .rightMirrored:
        swapsDimensions = true
    default:
        swapsDimensions = false
    }
    let width = swapsDimensions ? image.height : image.width
    let height = swapsDimensions ? image.width : image.height
    let observations = (request.results ?? []).compactMap { observation -> TextObservation? in
        guard let candidate = observation.topCandidates(1).first else { return nil }
        let box = observation.boundingBox
        return TextObservation(
            text: candidate.string,
            confidence: Double(candidate.confidence),
            boundingBox: NormalizedBox(
                x: Double(box.origin.x),
                y: Double(box.origin.y),
                width: Double(box.width),
                height: Double(box.height)
            ),
            pixelBoundingBox: PixelBox(
                x: Double(box.origin.x) * Double(width),
                y: (1.0 - Double(box.origin.y + box.height)) * Double(height),
                width: Double(box.width) * Double(width),
                height: Double(box.height) * Double(height)
            )
        )
    }

    return OCRResult(
        source: source.path,
        page: page,
        frame: frame,
        width: width,
        height: height,
        text: observations.map(\.text).joined(separator: "\n"),
        observations: observations
    )
}

func renderPDFPage(_ page: CGPDFPage, dpi: Double, maxPixels: Double) throws -> CGImage {
    let bounds = page.getBoxRect(.cropBox)
    guard bounds.width > 0, bounds.height > 0 else {
        throw OCRCLIError.processing("PDF page has invalid dimensions")
    }

    var scale = dpi / 72.0
    let requestedPixels = bounds.width * scale * bounds.height * scale
    if requestedPixels > maxPixels {
        scale *= sqrt(maxPixels / requestedPixels)
    }

    let rotation = abs(page.rotationAngle) % 180
    let swapsDimensions = rotation == 90
    let pointWidth = swapsDimensions ? bounds.height : bounds.width
    let pointHeight = swapsDimensions ? bounds.width : bounds.height
    let pixelWidth = max(1, Int(ceil(pointWidth * scale)))
    let pixelHeight = max(1, Int(ceil(pointHeight * scale)))

    let colorSpace = CGColorSpaceCreateDeviceRGB()
    guard let context = CGContext(
        data: nil,
        width: pixelWidth,
        height: pixelHeight,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        throw OCRCLIError.processing("Could not allocate a bitmap for PDF rendering")
    }

    let destination = CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight)
    context.setFillColor(NSColor.white.cgColor)
    context.fill(destination)
    let transform = page.getDrawingTransform(.cropBox, rect: destination, rotate: 0, preserveAspectRatio: true)
    context.concatenate(transform)
    context.interpolationQuality = .high
    context.drawPDFPage(page)

    guard let image = context.makeImage() else {
        throw OCRCLIError.processing("Could not create an image from the rendered PDF page")
    }
    return image
}

func processImage(_ url: URL, options: Options, results: inout [OCRResult], failures: inout [OCRFailure]) {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
        failures.append(OCRFailure(source: url.path, page: nil, frame: nil, message: "ImageIO could not open the file"))
        return
    }

    let count = CGImageSourceGetCount(source)
    guard count > 0 else {
        failures.append(OCRFailure(source: url.path, page: nil, frame: nil, message: "The image contains no readable frames"))
        return
    }

    for index in 0..<count {
        let frame = count > 1 ? index + 1 : nil
        guard let image = CGImageSourceCreateImageAtIndex(source, index, nil) else {
            failures.append(OCRFailure(source: url.path, page: nil, frame: frame, message: "Could not decode the image frame"))
            continue
        }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
        let rawOrientation = (properties?[kCGImagePropertyOrientation] as? NSNumber)?.uint32Value ?? 1
        let orientation = CGImagePropertyOrientation(rawValue: rawOrientation) ?? .up
        do {
            results.append(try recognize(
                image,
                orientation: orientation,
                source: url,
                page: nil,
                frame: frame,
                options: options
            ))
        } catch {
            failures.append(OCRFailure(source: url.path, page: nil, frame: frame, message: String(describing: error)))
        }
    }
}

func processPDF(_ url: URL, options: Options, results: inout [OCRResult], failures: inout [OCRFailure]) {
    guard let document = CGPDFDocument(url as CFURL) else {
        failures.append(OCRFailure(source: url.path, page: nil, frame: nil, message: "Core Graphics could not open the PDF"))
        return
    }
    guard !document.isEncrypted || document.isUnlocked else {
        failures.append(OCRFailure(source: url.path, page: nil, frame: nil, message: "The PDF is encrypted and locked"))
        return
    }
    guard document.numberOfPages > 0 else {
        failures.append(OCRFailure(source: url.path, page: nil, frame: nil, message: "The PDF contains no pages"))
        return
    }

    for pageNumber in 1...document.numberOfPages {
        guard let page = document.page(at: pageNumber) else {
            failures.append(OCRFailure(source: url.path, page: pageNumber, frame: nil, message: "Could not load the PDF page"))
            continue
        }
        do {
            let image = try renderPDFPage(page, dpi: options.dpi, maxPixels: options.maxPixels)
            results.append(try recognize(image, source: url, page: pageNumber, frame: nil, options: options))
        } catch {
            failures.append(OCRFailure(source: url.path, page: pageNumber, frame: nil, message: String(describing: error)))
        }
    }
}

func unitLabel(_ result: OCRResult) -> String {
    var label = result.source
    if let page = result.page { label += " [page \(page)]" }
    if let frame = result.frame { label += " [frame \(frame)]" }
    return label
}

func renderText(_ results: [OCRResult]) -> String {
    guard !results.isEmpty else { return "" }
    if results.count == 1 {
        return results[0].text + (results[0].text.hasSuffix("\n") ? "" : "\n")
    }

    return results.map { result in
        "===== \(unitLabel(result)) =====\n\(result.text)"
    }.joined(separator: "\n\n") + "\n"
}

func writeOutput(_ text: String, to path: String?) throws {
    guard let path else {
        FileHandle.standardOutput.write(Data(text.utf8))
        return
    }
    let expanded = NSString(string: path).expandingTildeInPath
    let url = URL(fileURLWithPath: expanded).standardizedFileURL
    try Data(text.utf8).write(to: url, options: .atomic)
}

do {
    let options = try parseArguments(Array(CommandLine.arguments.dropFirst()))
    let inputs = try collectInputs(from: options.inputPaths, recursive: options.recursive)
    if let outputFile = options.outputFile {
        let expanded = NSString(string: outputFile).expandingTildeInPath
        let outputURL = URL(fileURLWithPath: expanded).standardizedFileURL
        if inputs.contains(where: { $0.standardizedFileURL == outputURL }) {
            throw OCRCLIError.invalidArguments("Output file must not overwrite an input: \(outputURL.path)")
        }
    }
    var results: [OCRResult] = []
    var failures: [OCRFailure] = []

    for input in inputs {
        if input.pathExtension.lowercased() == "pdf" {
            processPDF(input, options: options, results: &results, failures: &failures)
        } else {
            processImage(input, options: options, results: &results, failures: &failures)
        }
    }

    let output: String
    if options.format == "json" {
        let payload = JSONOutput(
            recognitionLevel: options.mode,
            languages: options.languages,
            usesLanguageCorrection: options.usesLanguageCorrection,
            results: results,
            errors: failures
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        output = String(data: try encoder.encode(payload), encoding: .utf8)! + "\n"
    } else {
        output = renderText(results)
    }

    try writeOutput(output, to: options.outputFile)
    if options.format == "text" {
        for failure in failures {
            var label = failure.source
            if let page = failure.page { label += " [page \(page)]" }
            if let frame = failure.frame { label += " [frame \(frame)]" }
            FileHandle.standardError.write(Data("OCR error: \(label): \(failure.message)\n".utf8))
        }
    }
    exit(failures.isEmpty ? 0 : 1)
} catch let error as OCRCLIError {
    FileHandle.standardError.write(Data("Error: \(error.description)\n".utf8))
    exit(2)
} catch {
    FileHandle.standardError.write(Data("Error: \(error)\n".utf8))
    exit(1)
}
