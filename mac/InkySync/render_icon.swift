// Render the menu bar stencil (menubar.svg) into template PNGs at 1x, 2x and 3x.
//
//   render_icon <menubar.svg> <output-dir>
//
// The SVG is drawn once per scale at the pixel size itself (not scaled up from a small rep) so the 1.7-wide
// page stroke stays crisp on a retina bar. Template images are read from alpha alone, so the art is inked
// black here; macOS recolours it for the bar's appearance.
import AppKit

let args = CommandLine.arguments
guard args.count == 3 else {
    FileHandle.standardError.write("usage: render_icon <menubar.svg> <output-dir>\n".data(using: .utf8)!)
    exit(2)
}
let svgURL = URL(fileURLWithPath: args[1])
let outDir = URL(fileURLWithPath: args[2])
guard let source = NSImage(contentsOf: svgURL) else {
    FileHandle.standardError.write("render_icon: cannot read \(svgURL.path)\n".data(using: .utf8)!)
    exit(1)
}

let pointWidth: CGFloat = 15
let pointHeight: CGFloat = 18

for (scale, name) in [(1, "mark.png"), (2, "mark@2x.png"), (3, "mark@3x.png")] {
    let pixelsWide = Int(pointWidth) * scale
    let pixelsHigh = Int(pointHeight) * scale
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixelsWide, pixelsHigh: pixelsHigh,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    ) else { exit(1) }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .high
    let rect = NSRect(x: 0, y: 0, width: CGFloat(pixelsWide), height: CGFloat(pixelsHigh))
    source.draw(in: rect)
    NSColor.black.set()
    rect.fill(using: .sourceAtop)
    NSGraphicsContext.restoreGraphicsState()
    guard let data = rep.representation(using: .png, properties: [:]) else { exit(1) }
    do {
        try data.write(to: outDir.appendingPathComponent(name))
    } catch {
        FileHandle.standardError.write("render_icon: \(error)\n".data(using: .utf8)!)
        exit(1)
    }
}
