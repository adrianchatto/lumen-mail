import AppKit

// Render the shared square artwork with a platform-native inset and rounded mask.
let art = NSImage(contentsOfFile: CommandLine.arguments[1])!
let root = URL(fileURLWithPath: CommandLine.arguments[2])
for point in [16, 32, 128, 256, 512] {
    for ratio in [1, 2] {
        let side = point * ratio
        let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil, pixelsWide:side, pixelsHigh:side,
            bitsPerSample:8, samplesPerPixel:4, hasAlpha:true, isPlanar:false,
            colorSpaceName:.deviceRGB, bytesPerRow:0, bitsPerPixel:0)!
        let graphics = NSGraphicsContext(bitmapImageRep:bitmap)!
        NSGraphicsContext.current = graphics
        graphics.imageInterpolation = .high
        let context = graphics.cgContext
        let scale = CGFloat(side) / 1024
        context.scaleBy(x:scale, y:scale)
        let rect = NSRect(x:96, y:96, width:832, height:832)
        let tile = NSBezierPath(roundedRect:rect, xRadius:190, yRadius:190)
        context.saveGState()
        context.setShadow(offset:CGSize(width:0,height:-19*scale), blur:32*scale,
                          color:NSColor.black.withAlphaComponent(0.25).cgColor)
        NSColor.systemOrange.setFill()
        tile.fill()
        context.restoreGState()
        tile.addClip()
        art.draw(in:rect, from:.zero, operation:.sourceOver, fraction:1)
        let suffix = ratio == 2 ? "@2x" : ""
        let url = root.appendingPathComponent("icon_\(point)x\(point)\(suffix).png")
        try bitmap.representation(using:.png, properties:[:])!.write(to:url)
    }
}
