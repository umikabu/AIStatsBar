#!/usr/bin/env swift
import AppKit
import Foundation
import WebKit

guard CommandLine.arguments.count >= 3 else {
    fputs("Usage: generate-app-icon.swift <input-svg-path> <output-iconset-dir>\n", stderr)
    exit(1)
}

let inputSVGURL = URL(fileURLWithPath: CommandLine.arguments[1])
let outputDir = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)

guard FileManager.default.isReadableFile(atPath: inputSVGURL.path) else {
    fputs("Error: Input SVG not found at \(inputSVGURL.path)\n", stderr)
    exit(1)
}

let svgString: String
do {
    svgString = try String(contentsOf: inputSVGURL, encoding: .utf8)
} catch {
    fputs("Error reading SVG: \(error.localizedDescription)\n", stderr)
    exit(1)
}

try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

let specs: [(name: String, pixels: Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

func encodeResizedPNG(from sourceImage: NSImage, pixels: Int) throws -> Data {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixels,
        pixelsHigh: pixels,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        throw NSError(domain: "AIStatsBarIcon", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to allocate \(pixels)x\(pixels) bitmap"])
    }

    rep.size = NSSize(width: pixels, height: pixels)

    guard let context = NSGraphicsContext(bitmapImageRep: rep) else {
        throw NSError(domain: "AIStatsBarIcon", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to create graphics context"])
    }

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    context.imageInterpolation = .high
    let targetRect = NSRect(x: 0, y: 0, width: pixels, height: pixels)
    NSColor.clear.setFill()
    targetRect.fill()
    sourceImage.draw(in: targetRect, from: .zero, operation: .sourceOver, fraction: 1.0)
    NSGraphicsContext.restoreGraphicsState()

    guard let pngData = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "AIStatsBarIcon", code: 3, userInfo: [NSLocalizedDescriptionKey: "Failed to encode PNG"])
    }
    return pngData
}

@MainActor
final class SVGIconRenderer: NSObject, WKNavigationDelegate {
    private let window: NSWindow
    private let webView: WKWebView
    private var hasFinished = false

    override init() {
        let rect = NSRect(x: 0, y: 0, width: 1024, height: 1024)
        let config = WKWebViewConfiguration()
        config.suppressesIncrementalRendering = false

        let webView = WKWebView(frame: rect, configuration: config)
        webView.setValue(false, forKey: "drawsBackground")

        let window = NSWindow(
            contentRect: NSRect(x: -4000, y: -4000, width: 1024, height: 1024),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isOpaque = false
        window.backgroundColor = .clear
        window.contentView = webView

        self.window = window
        self.webView = webView
        super.init()
        self.webView.navigationDelegate = self
    }

    func start(svg: String) {
        let html = """
        <!DOCTYPE html>
        <html>
        <head>
        <meta charset="utf-8">
        <style>
        html, body {
            margin: 0;
            padding: 0;
            width: 1024px;
            height: 1024px;
            background: transparent;
            overflow: hidden;
        }
        svg {
            display: block;
            width: 1024px;
            height: 1024px;
        }
        </style>
        </head>
        <body>\(svg)</body>
        </html>
        """
        webView.loadHTMLString(html, baseURL: nil)

        DispatchQueue.main.asyncAfter(deadline: .now() + 15.0) { [weak self] in
            guard let self, !self.hasFinished else { return }
            self.fail("Timed out waiting for WebKit SVG render.")
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        // Allow WebKit compositor to finish SVG filter passes (feTurbulence / feGaussianBlur / feDropShadow).
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            self?.captureSnapshot()
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        fail("WebKit navigation failed: \(error.localizedDescription)")
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        fail("WebKit provisional navigation failed: \(error.localizedDescription)")
    }

    private func captureSnapshot() {
        guard !hasFinished else { return }

        let snapshotConfig = WKSnapshotConfiguration()
        snapshotConfig.rect = CGRect(x: 0, y: 0, width: 1024, height: 1024)
        snapshotConfig.snapshotWidth = 1024

        webView.takeSnapshot(with: snapshotConfig) { [weak self] image, error in
            guard let self, !self.hasFinished else { return }
            self.hasFinished = true

            if let error {
                self.fail("WebKit snapshot failed: \(error.localizedDescription)")
                return
            }
            guard let masterImage = image else {
                self.fail("WebKit snapshot returned nil image.")
                return
            }

            do {
                for spec in specs {
                    let pngData = try encodeResizedPNG(from: masterImage, pixels: spec.pixels)
                    let fileURL = outputDir.appendingPathComponent(spec.name)
                    try pngData.write(to: fileURL)
                }
                print("Generated \(specs.count) iconset PNGs in \(outputDir.path)")
                exit(0)
            } catch {
                self.fail("Failed writing iconset PNGs: \(error.localizedDescription)")
            }
        }
    }

    private func fail(_ message: String) {
        hasFinished = true
        fputs("Error: \(message)\n", stderr)
        exit(1)
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)

    let renderer = SVGIconRenderer()
    renderer.start(svg: svgString)
    withExtendedLifetime(renderer) {
        app.run()
    }
}
