import AppKit
// Finder draws the app and Applications icons over this two-scale background.
func paint(at factor:Int) throws {
    let width=680,height=410
    let rep=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:width*factor,pixelsHigh:height*factor,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
    let graphics=NSGraphicsContext(bitmapImageRep:rep)!
    NSGraphicsContext.current=graphics
    let context=graphics.cgContext
    context.scaleBy(x:CGFloat(factor),y:CGFloat(factor))
    func color(_ value:Int)->NSColor{
        NSColor(srgbRed:CGFloat(value>>16)/255,green:CGFloat((value>>8)&255)/255,blue:CGFloat(value&255)/255,alpha:1)
    }
    func text(_ s:String,_ y:CGFloat,_ size:CGFloat,_ weight:NSFont.Weight,_ c:Int){
        let str=NSAttributedString(string:s,attributes:[.foregroundColor:color(c),.font:NSFont.systemFont(ofSize:size,weight:weight)])
        str.draw(at:NSPoint(x:(680-str.size().width)/2,y:410-y-str.size().height/2))
    }
    NSGradient(starting:color(0xfffaf6),ending:color(0xf8eee6))!.draw(in:NSRect(x:0,y:0,width:680,height:410),angle:-90)
    let header=NSRect(x:0,y:300,width:680,height:110)
    NSGradient(colors:[color(0x9c3619),color(0xc14b1d),color(0xd76128)])!.draw(in:header,angle:8)
    context.saveGState()
    context.clip(to:header)
    for i in 0...5 {
        let sz=CGFloat(i)*19
        NSColor.white.withAlphaComponent(0.10).setStroke()
        for x:CGFloat in [-35,710] {
            let circle=NSBezierPath(ovalIn:NSRect(x:x-96-sz,y:249-sz,width:192+2*sz,height:192+2*sz))
            circle.lineWidth=1.3;circle.stroke()
        }
    }
    context.restoreGState()
    text("Buddha Mail",35,29,.semibold,0xffffff)
    text("Inbox zero. Inner peace.",75,17,.regular,0xfff4ef)
    text("Drag Buddha Mail to Applications.",132,15,.medium,0x493122)
    for x:CGFloat in [173,507] {
        let r=NSRect(x:x-100,y:87,width:200,height:172)
        let tile=NSBezierPath(roundedRect:r,xRadius:24,yRadius:24)
        context.saveGState()
        context.setShadow(offset:CGSize(width:0,height:-4),blur:13,color:color(0x984623).withAlphaComponent(0.12).cgColor)
        NSColor.white.setFill();tile.fill();context.restoreGState()
    }
    let arrow=NSBezierPath()
    arrow.move(to:NSPoint(x:309,y:195));arrow.line(to:NSPoint(x:371,y:195))
    arrow.move(to:NSPoint(x:355,y:211));arrow.line(to:NSPoint(x:371,y:195));arrow.line(to:NSPoint(x:355,y:179))
    arrow.lineCapStyle = .round;arrow.lineJoinStyle = .round;arrow.lineWidth=5
    color(0xd65a21).setStroke();arrow.stroke()
    text("Eject the disk, then open Buddha Mail from Applications.",357,15,.medium,0x3c2921)
    text("Version \(CommandLine.arguments[1])    •    macOS 13 or later    •    Apple silicon and Intel",383,12,.regular,0x796357)
    rep.size=NSSize(width:width,height:height)
    let name=factor==2 ? "Install@2x.png" : "Install.png"
    try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:name))
}
try paint(at:1)
try paint(at:2)
