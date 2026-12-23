// Focal · 流光。命令行打包生成 .iconset，Xcode 工程生成双端 .xcassets。
import AppKit
import ImageIO
import UniformTypeIdentifiers

let space = CGColorSpace(name: CGColorSpace.sRGB)!

func ink(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor {
    let rgb = [16, 8, 0].map { CGFloat((hex >> $0) & 255) / 255 }
    return CGColor(colorSpace: space, components: rgb + [alpha])!
}

func artwork(size: Int, mac: Bool) -> CGImage {
    let alpha: CGImageAlphaInfo = mac ? .premultipliedLast : .noneSkipLast
    let c = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                      bytesPerRow: 0, space: space, bitmapInfo: alpha.rawValue)!
    let scale = CGFloat(size) / 1024
    c.translateBy(x: 0, y: CGFloat(size))
    c.scaleBy(x: scale, y: -scale)
    let small = size <= 32
    let plate = CGRect(x: 0, y: 0, width: 1024, height: 1024)
    func wash(_ colors: [CGColor], _ start: CGPoint, _ end: CGPoint) {
        let gradient = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil)!
        c.drawLinearGradient(gradient, start: start, end: end,
                             options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }
    func shadow(_ y: CGFloat, _ blur: CGFloat, _ opacity: CGFloat) {
        c.setShadow(offset: CGSize(width: 0, height: -y * scale),
                    blur: blur * scale, color: ink(0x001434, opacity))
    }
    func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
    func glow(_ center: CGPoint, _ radius: CGFloat, _ color: Int, _ power: CGFloat) {
        let colors = [ink(color, power), ink(color, power * 0.46), ink(color, 0)]
        let gradient = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil)!
        c.drawRadialGradient(gradient, startCenter: center, startRadius: 0,
                             endCenter: center, endRadius: radius, options: [])
    }
    func fill(_ path: CGPath, _ color: CGColor) {
        c.addPath(path)
        c.setFillColor(color)
        c.fillPath()
    }
    func line(_ path: CGPath, _ width: CGFloat, _ color: CGColor) {
        c.addPath(path)
        c.setStrokeColor(color)
        c.setLineWidth(width)
        c.setLineCap(.round)
        c.strokePath()
    }
    func surface(_ path: CGPath, _ colors: [CGColor], _ from: CGPoint, _ to: CGPoint,
                 shade: CGFloat = 0.3, detail: () -> Void = {}) {
        c.saveGState()
        if !small && shade > 0 {
            shadow(20, 32, shade)
            fill(path, colors.last!)
            c.setShadow(offset: .zero, blur: 0, color: nil)
        }
        c.addPath(path)
        c.clip()
        wash(colors, from, to)
        if !small {
            detail()
            line(path, 5, ink(0xFFFFFF, 0.36))
        }
        c.restoreGState()
    }
    if mac {
        let inset: CGFloat = small ? 64 : 100
        c.translateBy(x: inset, y: inset)
        let shrink = 1 - inset / 512
        c.scaleBy(x: shrink, y: shrink)
        let tile = CALayer()
        tile.bounds = plate
        tile.cornerRadius = 228
        tile.cornerCurve = .continuous
        tile.backgroundColor = ink(0x144383)
        c.saveGState()
        shadow(14, 25, 0.32)
        c.beginTransparencyLayer(auxiliaryInfo: nil)
        tile.render(in: c)
        c.setBlendMode(.sourceAtop)
    }
    wash([ink(0x206BC8), ink(0x1140A1), ink(0x112D76), ink(0x091838)],
         p(370, 0), p(620, 1024))
    glow(p(0, 30), 820, 0x49F7FF, 0.63)
    glow(p(983, 30), 760, 0x7998FF, 0.53)
    glow(p(45, 970), 626, 0x00BABC, 0.36)
    glow(p(978, 878), 532, 0x395DF6, 0.51)
    if mac {
        c.endTransparencyLayer()
        c.restoreGState()
    }
    func orbit(front: Bool) {
        if small { return }
        c.saveGState()
        c.translateBy(x: 512, y: 481)
        c.rotate(by: -0.43)
        let sweep = CGMutablePath()
        sweep.move(to: p(-479, 0))
        if front {
            sweep.addCurve(to: p(479, 0), control1: p(-479, 240), control2: p(479, 240))
            sweep.addLine(to: p(470, 0))
            sweep.addCurve(to: p(-469, 0), control1: p(470, 201), control2: p(-469, 201))
        } else {
            sweep.addCurve(to: p(479, 0), control1: p(-479, -336), control2: p(479, -336))
            sweep.addLine(to: p(470, 0))
            sweep.addCurve(to: p(-469, 0), control1: p(470, -308), control2: p(-469, -308))
        }
        sweep.closeSubpath()
        let colors = front
            ? [ink(0x69D7FF), ink(0xB1FFFF), ink(0xFAFFFF), ink(0x8DF2FF), ink(0x72B9FF)]
            : [ink(0x69D7FF), ink(0x62BFFF, 0.31), ink(0x8DDCFF, 0.54), ink(0x72B9FF)]
        if front {
            c.beginTransparencyLayer(auxiliaryInfo: nil)
            shadow(8, 16, 0.38)
            fill(sweep, ink(0x6EF4FF))
            c.endTransparencyLayer()
        }
        surface(sweep, colors, p(-481, 0), p(481, 0), shade: 0)
        c.restoreGState()
    }
    orbit(front: false)
    c.saveGState()
    c.translateBy(x: 0, y: small ? 21 : 42)
    let fold = CGMutablePath()
    fold.move(to: p(172, 522))
    fold.addCurve(to: p(301, 429), control1: p(117, 412), control2: p(197, 352))
    fold.addCurve(to: p(523, 581), control1: p(382, 481), control2: p(431, 540))
    fold.addLine(to: p(417, 743))
    fold.addCurve(to: p(323, 735), control1: p(366, 753), control2: p(348, 751))
    fold.addCurve(to: p(172, 522), control1: p(254, 690), control2: p(194, 580))
    surface(fold, [ink(0xF0FFF5), ink(0x74FEE3), ink(0x13DFCE), ink(0x0094BA)],
            p(181, 389), p(380, 741)) {
        glow(p(223, 442), 127, 0xFFFFFF, 0.44)
        glow(p(482, 613), 211, 0x00276F, 0.76)
    }
    let silk = CGMutablePath()
    silk.move(to: p(323, 735))
    silk.addCurve(to: p(745, 237), control1: p(415, 795), control2: p(477, 417))
    silk.addCurve(to: p(859, 327), control1: p(838, 179), control2: p(909, 254))
    silk.addCurve(to: p(554, 729), control1: p(704, 520), control2: p(678, 653))
    silk.addCurve(to: p(323, 735), control1: p(483, 773), control2: p(389, 778))
    surface(silk, [ink(0xFFFFFF), ink(0xF2FDFF), ink(0x96EBFF), ink(0x498EFF)],
            p(597, 332), p(758, 491)) {
        glow(p(794, 274), 165, 0xFFFFFF, 0.58)
        glow(p(415, 743), 178, 0xA4E3FF, 0.87)
    }
    c.restoreGState()
    orbit(front: true)
    return c.makeImage()!
}

func save(_ image: CGImage, to url: URL) throws {
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else { throw CocoaError(.fileWriteUnknown) }
}

let info: [String: Any] = ["author": "xcode", "version": 1]
func manifest(_ fields: [String: Any], in directory: URL) throws {
    let data = try JSONSerialization.data(withJSONObject: fields, options: [.prettyPrinted, .sortedKeys])
    try data.write(to: directory.appendingPathComponent("Contents.json"))
}

guard CommandLine.arguments.count == 2 else { exit(64) }
let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let catalog = output.pathExtension == "xcassets"
guard catalog || output.pathExtension == "iconset" else { exit(64) }
let icons = catalog ? output.appendingPathComponent("AppIcon.appiconset") : output
try FileManager.default.createDirectory(at: icons, withIntermediateDirectories: true)

var images = [[String: String]]()
for points in [16, 32, 128, 256, 512] {
    for factor in 1...2 {
        let size = "\(points)x\(points)"
        let name = "icon_\(size)" + (factor == 2 ? "@2x" : "") + ".png"
        try save(artwork(size: points * factor, mac: true), to: icons.appendingPathComponent(name))
        images.append(["idiom": "mac", "size": size, "scale": "\(factor)x", "filename": name])
    }
}

if catalog {
    try save(artwork(size: 1024, mac: false), to: icons.appendingPathComponent("Focal.png"))
    images.append(["idiom": "universal", "platform": "ios", "size": "1024x1024", "filename": "Focal.png"])
    try manifest(["info": info], in: output)
    try manifest(["images": images, "info": info], in: icons)
}
