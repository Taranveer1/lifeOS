import AppKit
import CoreGraphics

let directory = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
for points in [16,32,128,256,512] {
    for scale in [1,2] {
        let pixels = points * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:pixels,pixelsHigh:pixels,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep:bitmap)
        let context = NSGraphicsContext.current!.cgContext
        context.scaleBy(x:CGFloat(pixels)/1024,y:CGFloat(pixels)/1024)
        let frame = NSRect(x:70,y:70,width:884,height:884)
        NSColor(white:0.065,alpha:1).setFill(); NSBezierPath(roundedRect:frame,xRadius:205,yRadius:205).fill()
        NSColor(red:1,green:0.37,blue:0.25,alpha:1).setFill()
        NSBezierPath(ovalIn:NSRect(x:372,y:372,width:280,height:280)).fill()
        for ray in 0..<8 {
            context.saveGState(); context.translateBy(x:512,y:512); context.rotate(by:CGFloat(ray)*(.pi/4))
            NSBezierPath(roundedRect:NSRect(x:-22,y:180,width:44,height:94),xRadius:22,yRadius:22).fill()
            context.restoreGState()
        }
        NSGraphicsContext.restoreGraphicsState()
        let suffix = scale == 2 ? "@2x" : ""
        try bitmap.representation(using:.png,properties:[:])!.write(to:directory.appendingPathComponent("icon_\(points)x\(points)\(suffix).png"))
    }
}
