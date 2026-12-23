import AppKit

@main struct Icon {
    static func export(_ file: String, _ points: Int, scale: Int = 1, template: Bool = false, plate: Bool = false) throws {
        let pixels = points * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        let context = NSGraphicsContext(bitmapImageRep: bitmap)!
        NSGraphicsContext.current = context
        context.cgContext.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
        let image = mark(CGFloat(points), template: template, plate: plate)
        precondition(image.isTemplate == template)
        image.draw(at: .zero, from: .zero, operation: .copy, fraction: 1)
        try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath:file))
    }

    static func main() throws {
        for points in [16,32,128,256,512] {
            for scale in [1,2] {
                let name = "build/Orbit.iconset/icon_\(points)x\(points)" + (scale == 2 ? "@2x" : "") + ".png"
                try export(name, points, scale: scale, plate: true)
            }
        }
        // Render the actual sizes used by the panel and the icon-only menu.
        try export("build/Orbit-Header.png", 30, scale: 2)
        try export("build/Orbit-Menu.png", 18, scale: 2, template: true)
        try export("build/Orbit-Menu-1x.png", 18, template: true)
        try export("build/Orbit-Mark.png", 512)
        try export("build/Orbit-Mono.png", 256, template: true)
    }
}
