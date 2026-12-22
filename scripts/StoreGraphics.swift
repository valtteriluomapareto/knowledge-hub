// Local macOS composition only. Coordinates are native Store pixels.
import AppKit
import ImageIO
import UniformTypeIdentifiers

let width = 1320
let height = 2868
let canvas = CGRect(x: 0, y: 0, width: width, height: height)

func color(_ hex: Int) -> NSColor {
  NSColor(
    srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat(hex >> 8 & 255) / 255,
    blue: CGFloat(hex & 255) / 255, alpha: 1)
}

let ink = color(0x212327)
let paper = color(0xF7F5EE)
let orange = color(0xFF633C)
struct Cover {
  let lines: [String]
  let background: NSColor
  let text: NSColor
  let fold: NSColor
}

let covers = [
  "new-capture": Cover(
    lines: ["Save notes", "to GitHub."], background: orange, text: ink, fold: paper),
  "attachment-large": Cover(
    lines: ["Attach files", "and photos."], background: paper, text: ink, fold: orange),
  "history-mixed": Cover(
    lines: ["Track your", "uploads."], background: ink, text: paper, fold: orange),
  "saved": Cover(
    lines: ["Keep notes", "in Markdown."], background: color(0xAFE4CA), text: ink, fold: ink),
]

func headline(_ cover: Cover) throws {
  let font = NSFont.systemFont(ofSize: 158, weight: .heavy)
  let attributes: [NSAttributedString.Key: Any] = [
    .font: font, .kern: -3, .foregroundColor: cover.text,
  ]
  guard cover.lines.count == 2 else { throw CocoaError(.formatting) }
  for (index, line) in cover.lines.enumerated() {
    let title = NSAttributedString(string: line, attributes: attributes)
    guard !line.isEmpty, title.size().width <= (index == 0 ? 950 : 1120) else {
      throw CocoaError(.formatting)
    }
    title.draw(at: CGPoint(x: 100, y: 2590 - index * 159))
  }

  // The clipped corner echoes the folded page in Uplink's wordmark.
  let corner = NSBezierPath()
  corner.move(to: NSPoint(x: 1068, y: 2760))
  corner.line(to: NSPoint(x: 1212, y: 2760))
  corner.line(to: NSPoint(x: 1212, y: 2616))
  corner.close()
  cover.fold.setFill()
  corner.fill()
}

func phone(_ screen: CGImage, context: CGContext) {
  let display = CGRect(x: 160, y: 126, width: 1000, height: 1000 * 2868 / 1320.0)
  let edge = display.insetBy(dx: -28, dy: -28)
  let body = NSBezierPath(roundedRect: edge, xRadius: 167, yRadius: 167)
  context.saveGState()
  context.setShadow(
    offset: CGSize(width: 0, height: -30), blur: 55,
    color: NSColor.black.withAlphaComponent(0.28).cgColor)
  NSColor.black.setFill()
  body.fill()
  context.restoreGState()

  let metal = NSGradient(colors: [
    color(0x393A3D), color(0xB5B5B6), color(0x5C5D60),
    color(0x3D3F41), color(0x9C9D9F), color(0x343538),
  ])
  for (x, y, length) in [(125, 1932, 83), (125, 1705, 151), (125, 1520, 151), (1179, 1598, 244)] {
    let button = NSBezierPath(
      roundedRect: CGRect(x: x, y: y, width: 16, height: length),
      xRadius: 7, yRadius: 7)
    metal?.draw(in: button, angle: 90)
  }
  metal?.draw(in: body, angle: 18)
  color(0x08090A).setFill()
  NSBezierPath(roundedRect: edge.insetBy(dx: 6, dy: 6), xRadius: 161, yRadius: 161).fill()

  context.saveGState()
  NSBezierPath(roundedRect: display, xRadius: 139, yRadius: 139).addClip()
  context.interpolationQuality = .high
  context.draw(screen, in: display)
  context.restoreGState()
  NSColor.black.setFill()
  NSBezierPath(
    roundedRect: CGRect(x: 517, y: display.maxY - 112, width: 286, height: 84),
    xRadius: 42, yRadius: 42
  ).fill()
}

func draw(_ cover: Cover, source: URL, output: URL) throws {
  guard let input = CGImageSourceCreateWithURL(source as CFURL, nil),
    CGImageSourceGetType(input) == UTType.png.identifier as CFString,
    CGImageSourceGetCount(input) == 1,
    let screen = CGImageSourceCreateImageAtIndex(
      input, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
    CGImageSourceGetStatusAtIndex(input, 0) == .statusComplete,
    screen.width == width, screen.height == height,
    let space = CGColorSpace(name: CGColorSpace.sRGB),
    let context = CGContext(
      data: nil, width: width, height: height, bitsPerComponent: 8,
      bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
  else { throw CocoaError(.fileReadCorruptFile) }
  NSGraphicsContext.saveGraphicsState()
  defer { NSGraphicsContext.restoreGraphicsState() }
  NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
  context.setFillColor(cover.background.cgColor)
  context.fill(canvas)
  try headline(cover)
  phone(screen, context: context)
  guard let image = context.makeImage(),
    let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]),
    let result = NSBitmapImageRep(data: png), result.pixelsWide == width,
    result.pixelsHigh == height, !result.hasAlpha
  else { throw CocoaError(.fileWriteUnknown) }
  try png.write(to: output, options: .atomic)
}

let args = CommandLine.arguments
guard args.count >= 3 else { exit(2) }
let directory = URL(fileURLWithPath: args[1], isDirectory: true)
for (index, name) in args.dropFirst(2).enumerated() {
  do {
    try autoreleasepool {
      guard let cover = covers[name] else { throw CocoaError(.formatting) }
      let file = String(format: "%02d-", index + 1) + name + ".png"
      try draw(
        cover, source: directory.appendingPathComponent(name + ".png"),
        output: directory.appendingPathComponent("en-US/" + file))
    }
  } catch {
    FileHandle.standardError.write(
      Data("Check input size, headline fit and opaque PNG output.\n".utf8))
    exit(1)
  }
}
