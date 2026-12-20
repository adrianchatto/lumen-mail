import AppKit
let root=URL(fileURLWithPath:CommandLine.arguments[1])
for point in [16,32,128,256,512] {
    for ratio in [1,2] {
        let side=point*ratio
        let image=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:side,pixelsHigh:side,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        let ns=NSGraphicsContext(bitmapImageRep:image)!
        NSGraphicsContext.current=ns
        let ct=ns.cgContext
        let scale=CGFloat(side)/1024
        ct.scaleBy(x:scale,y:scale)
        let rect=NSRect(x:96,y:96,width:832,height:832)
        let tile=NSBezierPath(roundedRect:rect,xRadius:190,yRadius:190)
        ct.saveGState()
        ct.setShadow(offset:CGSize(width:0,height:-19),blur:32,color:NSColor.black.withAlphaComponent(0.28).cgColor)
        NSColor.systemOrange.setFill();tile.fill()
        ct.restoreGState()
        let colors=[NSColor(srgbRed:1,green:0.64,blue:0.24,alpha:1),
                    NSColor(srgbRed:0.94,green:0.34,blue:0.13,alpha:1),
                    NSColor(srgbRed:0.73,green:0.18,blue:0.07,alpha:1)]
        NSGradient(colors:colors)!.draw(in:tile,angle:-60)
        NSColor.white.withAlphaComponent(0.35).setStroke();tile.lineWidth=3;tile.stroke()
        ct.setShadow(offset:CGSize(width:0,height:-12),blur:20,color:NSColor.brown.withAlphaComponent(0.25).cgColor)
        let sun=NSBezierPath(ovalIn:NSRect(x:363,y:490,width:298,height:298))
        NSColor(srgbRed:1,green:0.92,blue:0.71,alpha:1).setFill();sun.fill()
        let envelope=NSBezierPath(roundedRect:NSRect(x:225,y:269,width:574,height:372),xRadius:64,yRadius:64)
        NSColor.white.setFill();envelope.fill()
        ct.setShadow(offset:.zero,blur:0,color:nil)
        let fold=NSBezierPath()
        fold.move(to:NSPoint(x:246,y:608))
        fold.line(to:NSPoint(x:475,y:448))
        fold.curve(to:NSPoint(x:549,y:448),controlPoint1:NSPoint(x:496,y:432),controlPoint2:NSPoint(x:528,y:432))
        fold.line(to:NSPoint(x:778,y:608))
        colors[1].setStroke();fold.lineWidth=39;fold.lineCapStyle = .round;fold.stroke()
        let suffix=ratio==2 ? "@2x":""
        try image.representation(using:.png,properties:[:])!.write(to:root.appendingPathComponent("icon_\(point)x\(point)\(suffix).png"))
    }
}
