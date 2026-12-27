import AppKit

let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
func color(_ n: Int) -> NSColor {
    NSColor(srgbRed: CGFloat(n >> 16) / 255, green: CGFloat((n >> 8) & 255) / 255, blue: CGFloat(n & 255) / 255, alpha: 1)
}
func render(_ size: Int, _ filename: String) throws {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = ctx
    ctx.cgContext.scaleBy(x: CGFloat(size)/1024, y: CGFloat(size)/1024)
    let square = NSBezierPath(roundedRect: NSRect(x: 96,y: 96,width: 832,height: 832),xRadius: 188,yRadius: 188)
    square.addClip()
    NSGradient(colors: [color(0xffdf9c),color(0x40b6bb),color(0x124763)])!.draw(in: square, angle: 90)
    color(0xfff4cf).setFill()
    NSBezierPath(ovalIn: NSRect(x: 580,y: 552,width: 192,height: 192)).fill()
    func ridge(_ points: [(Int,Int)], _ a: Int, _ b: Int) {
        let shape = NSBezierPath()
        shape.move(to: .zero)
        for p in points { shape.line(to: NSPoint(x:p.0, y:p.1)) }
        shape.line(to: NSPoint(x:1024, y:0))
        shape.close()
        NSGradient(starting:color(a),ending:color(b))!.draw(in: shape,angle: 90)
    }
    ridge([(0,500),(195,406),(452,704),(750,396),(860,465),(1024,370)],0x1d6590,0xe3ffff)
    ridge([(0,290),(195,408),(452,704),(392,521),(450,458),(290,320),(0,280)],0x125575,0x258986)
    ridge([(0,220),(320,302),(540,420),(777,598),(1024,474)],0x052e54,0x188885)
    ridge([(0,492),(235,391),(500,235),(1024,155)],0x092241,0x0f4b67)
    ridge([(0,113),(571,189),(1024,427)],0x0b3354,0x0b2336)
    ctx.flushGraphics()
    try rep.representation(using: .png, properties: [:])!.write(to: root.appendingPathComponent(filename))
}
for n in [16,32,128,256,512] {
    try render(n,"icon_\(n)x\(n).png")
    try render(n*2,"icon_\(n)x\(n)@2x.png")
}
