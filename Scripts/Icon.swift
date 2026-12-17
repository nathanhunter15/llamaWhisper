// Regenerate with Scripts/icon.sh. Coordinates use a 1024-point artboard.
import AppKit

func rgb(_ hex: Int) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat(hex >> 8 & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: 1)
}
func draw(_ width: Int, to url: URL) throws {
    let c = CGContext(data: nil, width: width, height: width, bitsPerComponent: 8, bytesPerRow: width * 4,
                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.translateBy(x: 0, y: CGFloat(width))
    c.scaleBy(x: CGFloat(width)/1024, y: -CGFloat(width)/1024)
    let ink = rgb(0x27212B), fur = rgb(0xFFFAEF), shadow = rgb(0xF4D5BC)
    func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat, _ color: CGColor) {
        c.addPath(CGPath(roundedRect: CGRect(x:x,y:y,width:w,height:h), cornerWidth:r,cornerHeight:r,transform:nil))
        c.setFillColor(color); c.fillPath()
    }
    func move(_ x: CGFloat, _ y: CGFloat) { c.move(to: .init(x:x,y:y)) }
    func line(_ x: CGFloat, _ y: CGFloat) { c.addLine(to: .init(x:x,y:y)) }
    func curve(_ a: CGFloat,_ b: CGFloat,_ d: CGFloat,_ e: CGFloat,_ x: CGFloat,_ y: CGFloat) {
        c.addCurve(to: .init(x:x,y:y), control1: .init(x:a,y:b), control2: .init(x:d,y:e))
    }
    func fill(_ color: CGColor) { c.closePath(); c.setFillColor(color); c.fillPath() }
    func stroke(_ color: CGColor,_ width: CGFloat) {
        c.setLineCap(.round); c.setLineJoin(.round); c.setStrokeColor(color); c.setLineWidth(width); c.strokePath()
    }
    let mask = CGPath(roundedRect: CGRect(x:100,y:100,width:824,height:824), cornerWidth:187,cornerHeight:187,transform:nil)
    c.saveGState()
    c.setShadow(offset: .init(width:0,height:-12), blur: 20, color: CGColor(gray:0,alpha:0.20))
    c.addPath(mask); c.setFillColor(rgb(0xEF5039)); c.fillPath()
    c.restoreGState()
    c.addPath(mask); c.clip()
    c.drawLinearGradient(CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [rgb(0xFF8057),rgb(0xE33A2A)] as CFArray, locations: [0,1])!,
                         start:.init(x:480,y:100),end:.init(x:550,y:924),options:[])
    // Far ear.
    move(474,370); curve(475,295,530,184,560,200); curve(586,212,582,312,566,376); fill(shadow)
    // Neck, forehead and muzzle.
    move(251,945); curve(328,827,313,659,328,506)
    curve(334,447,356,401,386,374)
    curve(355,299,350,193,378,182)
    curve(404,172,472,253,486,332)
    curve(583,319,656,375,672,456)
    curve(680,497,690,506,748,524)
    curve(804,542,825,586,800,642)
    curve(779,690,733,710,661,704)
    line(601,697); curve(595,764,603,869,668,948); fill(fur)
    // Fur under chin.
    move(600,697); line(678,705); curve(643,710,618,736,605,805); curve(600,777,598,739,600,697); fill(shadow)
    // Near ear, eye and smile.
    move(402,345); curve(386,304,383,248,392,245); curve(401,242,433,292,442,336); fill(rgb(0xF9AC85))
    box(584,468,38,44,19,ink)
    move(773,536); curve(807,548,822,584,806,598); curve(785,603,749,569,752,550); curve(753,542,761,537,773,536); fill(ink)
    move(705,614); curve(720,640,767,646,801,616); stroke(ink,14)
    // Headset.
    move(305,528); curve(295,339,419,288,540,332); stroke(ink,37)
    move(300,508); curve(300,416,334,360,387,338); stroke(rgb(0x554856),9)
    box(271,490,172,220,80,ink)
    box(305,506,123,186,59,rgb(0x423544))
    for (i, h) in [36,80,52].enumerated() { box(338+CGFloat(i)*23,601-CGFloat(h)/2,12,CGFloat(h),6,fur) }
    c.addPath(mask); stroke(CGColor(gray:1,alpha:0.18),7)
    let rep = NSBitmapImageRep(cgImage:c.makeImage()!)
    try rep.representation(using:.png,properties:[:])!.write(to:url)
}
let dir = URL(fileURLWithPath: CommandLine.arguments[1])
for size in [16,32,128,256,512] {
    try draw(size, to:dir.appendingPathComponent("icon_\(size)x\(size).png"))
    try draw(size * 2, to:dir.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
