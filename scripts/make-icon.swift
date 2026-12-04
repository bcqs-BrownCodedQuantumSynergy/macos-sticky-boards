import AppKit
let destination = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let side = points * scale
        let image = NSImage(size: NSSize(width: side, height: side))
        image.lockFocus()
        let factor = CGFloat(side) / 1024
        let context = NSGraphicsContext.current!.cgContext
        context.scaleBy(x: factor, y: factor)
        NSColor(calibratedRed: 0.99, green: 0.93, blue: 0.68, alpha: 1).setFill()
        NSBezierPath(roundedRect: NSRect(x: 70, y: 70, width: 884, height: 884), xRadius: 190, yRadius: 190).fill()
        NSColor(calibratedRed: 0.31, green: 0.37, blue: 0.24, alpha: 1).setFill()
        NSBezierPath(roundedRect: NSRect(x: 230, y: 652, width: 500, height: 48), xRadius: 24, yRadius: 24).fill()
        NSColor(calibratedRed: 0.31, green: 0.37, blue: 0.24, alpha: 0.45).setFill()
        NSBezierPath(roundedRect: NSRect(x: 230, y: 530, width: 360, height: 42), xRadius: 21, yRadius: 21).fill()
        NSColor(calibratedRed: 0.31, green: 0.37, blue: 0.24, alpha: 1).setStroke()
        let check = NSBezierPath()
        check.move(to: NSPoint(x: 390, y: 340)); check.line(to: NSPoint(x: 485, y: 250)); check.line(to: NSPoint(x: 735, y: 455))
        check.lineWidth = 58; check.lineCapStyle = .round; check.lineJoinStyle = .round; check.stroke()
        image.unlockFocus()
        let bitmap = NSBitmapImageRep(data: image.tiffRepresentation!)!
        let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        try bitmap.representation(using: .png, properties: [:])!.write(to: destination.appendingPathComponent(name))
    }
}
