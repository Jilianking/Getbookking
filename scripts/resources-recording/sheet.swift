// sheet dir out.jpg cols — tiles frame jpgs with their timestamps
import AppKit
let a = CommandLine.arguments
let dir = a[1], out = a[2], cols = Int(a[3]) ?? 12
let files = try! FileManager.default.contentsOfDirectory(atPath: dir).filter { $0.hasSuffix(".jpg") }.sorted()
let imgs = files.compactMap { NSImage(contentsOfFile: dir + "/" + $0) }
guard let first = imgs.first else { exit(1) }
let tw = first.size.width, th = first.size.height + 18
let rows = (imgs.count + cols - 1) / cols
let canvas = NSImage(size: NSSize(width: tw * CGFloat(cols), height: th * CGFloat(rows)))
canvas.lockFocus()
NSColor.white.setFill(); NSRect(origin: .zero, size: canvas.size).fill()
for (i, img) in imgs.enumerated() {
  let c = i % cols, r = i / cols
  let x = CGFloat(c) * tw, y = canvas.size.height - CGFloat(r + 1) * th
  img.draw(in: NSRect(x: x, y: y, width: tw, height: th - 18))
  let label = files[i].replacingOccurrences(of: "t", with: "").replacingOccurrences(of: ".jpg", with: "")
  (label as NSString).draw(at: NSPoint(x: x + 4, y: y + th - 16), withAttributes: [.font: NSFont.boldSystemFont(ofSize: 13), .foregroundColor: NSColor.red])
}
canvas.unlockFocus()
let rep = NSBitmapImageRep(data: canvas.tiffRepresentation!)!
try! rep.representation(using: .jpeg, properties: [.compressionFactor: 0.6])!.write(to: URL(fileURLWithPath: out))
