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
        NSColor.systemBlue.setFill();tile.fill()
        ct.restoreGState()
        let colors=[NSColor(srgbRed:0.25,green:0.85,blue:1,alpha:1),NSColor(srgbRed:0.13,green:0.48,blue:1,alpha:1),NSColor(srgbRed:0.24,green:0.19,blue:0.92,alpha:1)]
        NSGradient(colors:colors)!.draw(in:tile,angle:-60)
        NSColor.white.withAlphaComponent(0.35).setStroke();tile.lineWidth=3;tile.stroke()
        func facet(_ points:[(CGFloat,CGFloat)],_ color:NSColor) {
            let path=NSBezierPath()
            for (i,p) in points.enumerated(){
                let pos=NSPoint(x:p.0,y:1024-p.1)
                if i==0 {path.move(to:pos)} else {path.line(to:pos)}
            }
            path.close();color.setFill();path.fill()
        }
        ct.saveGState()
        ct.setShadow(offset:CGSize(width:0,height:-13),blur:21,color:NSColor.blue.withAlphaComponent(0.28).cgColor)
        facet([(193,338),(508,493),(842,265),(604,764),(457,601),(319,696)],.white)
        ct.restoreGState()
        facet([(319,696),(508,493),(842,265),(457,601)],NSColor(srgbRed:0.66,green:0.87,blue:1,alpha:1))
        facet([(319,696),(457,601),(489,638)],NSColor(srgbRed:0.44,green:0.76,blue:1,alpha:1))
        let suffix=ratio==2 ? "@2x":""
        try image.representation(using:.png,properties:[:])!.write(to:root.appendingPathComponent("icon_\(point)x\(point)\(suffix).png"))
    }
}
