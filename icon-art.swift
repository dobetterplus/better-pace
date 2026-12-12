import AppKit

let N: CGFloat = 1024
let gold = CGColor(red: 0.988, green: 0.737, blue: 0.016, alpha: 1)
let tally = CGColor(red: 1, green: 0.22, blue: 0.16, alpha: 1)
func gray(_ w: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(gray: w, alpha: a) }

func squircle(_ ctx: CGContext, top: CGColor, bottom: CGColor) -> CGPath {
    let r = CGRect(x: 100, y: 100, width: 824, height: 824)
    let path = CGPath(roundedRect: r, cornerWidth: 186, cornerHeight: 186, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: gray(0, 0.45))
    ctx.addPath(path); ctx.setFillColor(bottom); ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addPath(path); ctx.clip()
    let g = CGGradient(colorsSpace: nil, colors: [top, bottom] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: 924), end: CGPoint(x: 0, y: 100), options: [])
    ctx.restoreGState()
    return path
}

func bar(_ ctx: CGContext, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ c: CGColor, glow: CGFloat = 0) {
    ctx.saveGState()
    if glow > 0 { ctx.setShadow(offset: .zero, blur: glow, color: c) }
    ctx.addPath(CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: min(w, h)/2, cornerHeight: min(w, h)/2, transform: nil))
    ctx.setFillColor(c); ctx.fillPath()
    ctx.restoreGState()
}

func triangle(_ ctx: CGContext, x: CGFloat, y: CGFloat, s: CGFloat, glow: CGFloat) {
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: glow, color: gold)
    ctx.move(to: CGPoint(x: x, y: y - s)); ctx.addLine(to: CGPoint(x: x + s * 1.15, y: y)); ctx.addLine(to: CGPoint(x: x, y: y + s))
    ctx.closePath(); ctx.setFillColor(gold); ctx.fillPath()
    ctx.restoreGState()
}

// A — "Glass": an angled prompter pane with lines on it, one lit gold at the marker.
func optionA(_ ctx: CGContext) {
    let clip = squircle(ctx, top: CGColor(red: 0.17, green: 0.17, blue: 0.20, alpha: 1), bottom: CGColor(red: 0.03, green: 0.03, blue: 0.04, alpha: 1))
    ctx.saveGState(); ctx.addPath(clip); ctx.clip()
    // the pane, sheared as if tilted back
    ctx.saveGState()
    ctx.concatenate(CGAffineTransform(a: 1, b: 0, c: -0.32, d: 0.86, tx: 150, ty: 60))
    let pane = CGRect(x: 250, y: 230, width: 560, height: 620)
    let panePath = CGPath(roundedRect: pane, cornerWidth: 26, cornerHeight: 26, transform: nil)
    ctx.addPath(panePath); ctx.setFillColor(gray(1, 0.07)); ctx.fillPath()
    ctx.saveGState(); ctx.addPath(panePath); ctx.clip()
    let sheen = CGGradient(colorsSpace: nil, colors: [gray(1, 0.22), gray(1, 0.0)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(sheen, start: CGPoint(x: 250, y: 850), end: CGPoint(x: 560, y: 480), options: [])
    ctx.restoreGState()
    ctx.addPath(panePath); ctx.setStrokeColor(gray(1, 0.35)); ctx.setLineWidth(5); ctx.strokePath()
    let rows: [(CGFloat, CGFloat, CGColor, CGFloat)] = [
        (740, 400, gray(1, 0.28), 0), (650, 450, gray(1, 0.28), 0),
        (548, 470, gold, 26), (450, 380, gray(1, 0.9), 0), (360, 430, gray(1, 0.9), 0),
    ]
    for (y, w, c, g) in rows { bar(ctx, 310, y, w, 44, c, glow: g) }
    ctx.restoreGState()
    triangle(ctx, x: 128, y: 548 * 0.86 + 60 + 22, s: 40, glow: 22)
    ctx.restoreGState()
}

// B — "Tally": text lines with a glowing red on-air light.
func optionB(_ ctx: CGContext) {
    let clip = squircle(ctx, top: CGColor(red: 0.12, green: 0.12, blue: 0.14, alpha: 1), bottom: CGColor(red: 0.02, green: 0.02, blue: 0.025, alpha: 1))
    ctx.saveGState(); ctx.addPath(clip); ctx.clip()
    // tally light
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: 60, color: tally)
    ctx.addEllipse(in: CGRect(x: 690, y: 690, width: 130, height: 130)); ctx.setFillColor(tally); ctx.fillPath()
    ctx.restoreGState()
    let hi = CGGradient(colorsSpace: nil, colors: [gray(1, 0.55), gray(1, 0)] as CFArray, locations: [0, 1])!
    ctx.saveGState(); ctx.addEllipse(in: CGRect(x: 690, y: 690, width: 130, height: 130)); ctx.clip()
    ctx.drawRadialGradient(hi, startCenter: CGPoint(x: 730, y: 785), startRadius: 0, endCenter: CGPoint(x: 730, y: 785), endRadius: 60, options: [])
    ctx.restoreGState()
    bar(ctx, 250, 600, 360, 56, gray(1, 0.25))
    bar(ctx, 250, 490, 540, 64, gray(1, 1), glow: 0)
    bar(ctx, 250, 390, 450, 56, gray(1, 0.6))
    bar(ctx, 250, 290, 500, 56, gray(1, 0.6))
    triangle(ctx, x: 165, y: 522, s: 44, glow: 26)
    ctx.restoreGState()
}

// C — "Voice to words": gold sound wave flowing into lines of text.
func optionC(_ ctx: CGContext) {
    let clip = squircle(ctx, top: CGColor(red: 0.07, green: 0.12, blue: 0.24, alpha: 1), bottom: CGColor(red: 0.01, green: 0.02, blue: 0.06, alpha: 1))
    ctx.saveGState(); ctx.addPath(clip); ctx.clip()
    let heights: [CGFloat] = [70, 150, 260, 380, 250, 420, 300, 170]
    let cy: CGFloat = 512
    for (i, h) in heights.enumerated() {
        bar(ctx, 190 + CGFloat(i) * 46, cy - h / 2, 26, h, gold, glow: 14)
    }
    // text lines to the right, middle one aligned with the wave's center
    bar(ctx, 590, 640, 220, 40, gray(1, 0.35))
    bar(ctx, 590, 572, 250, 40, gray(1, 0.35))
    bar(ctx, 590, 492, 260, 44, gray(1, 1))
    bar(ctx, 590, 420, 200, 40, gray(1, 0.7))
    bar(ctx, 590, 352, 240, 40, gray(1, 0.7))
    ctx.restoreGState()
}

func render(_ f: (CGContext) -> Void, _ path: String) {
    let cs = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(data: nil, width: Int(N), height: Int(N), bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    f(ctx)
    let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}

let dir = CommandLine.arguments[1]
render(optionA, "\(dir)/iconA.png")
render(optionB, "\(dir)/iconB.png")
render(optionC, "\(dir)/iconC.png")
