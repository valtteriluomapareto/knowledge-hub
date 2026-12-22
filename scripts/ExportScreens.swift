import Foundation
import ImageIO
import UniformTypeIdentifiers

// ImageIO also decodes the final web PNGs. Header dimensions alone can accept a broken file.
func decode(_ file: URL, width: Int, height: Int) -> CGImage {
  guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
    CGImageSourceGetType(source) == UTType.png.identifier as CFString,
    CGImageSourceGetCount(source) == 1,
    let image = CGImageSourceCreateImageAtIndex(
      source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
    CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete,
    image.width == width, image.height == height
  else {
    FileHandle.standardError.write(Data("Expected a complete \(width) × \(height) PNG.\n".utf8))
    exit(1)
  }
  return image
}

func resize(_ image: CGImage, to file: URL, scale: Int) throws {
  let width = image.width * scale / 3
  let height = image.height * scale / 3
  guard
    let context = CGContext(
      data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
  else { throw CocoaError(.fileWriteUnknown) }
  context.interpolationQuality = .high
  context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
  guard let resized = context.makeImage(),
    let destination = CGImageDestinationCreateWithURL(
      file as CFURL, UTType.png.identifier as CFString, 1, nil)
  else { throw CocoaError(.fileWriteUnknown) }
  CGImageDestinationAddImage(destination, resized, nil)
  guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
  _ = decode(file, width: width, height: height)
}

let args = CommandLine.arguments
guard args.count >= 6, let width = Int(args[2]), let height = Int(args[3]) else { exit(2) }
let folder = URL(fileURLWithPath: args[1], isDirectory: true)
let web = folder.appendingPathComponent("web")
if args[4] == "design" {
  try FileManager.default.createDirectory(at: web, withIntermediateDirectories: false)
}
for name in args.dropFirst(5) {
  try autoreleasepool {
    let image = decode(
      folder.appendingPathComponent("raw/\(name).png"), width: width, height: height)
    if args[4] == "design" {
      try resize(image, to: web.appendingPathComponent("\(name).png"), scale: 1)
      try resize(image, to: web.appendingPathComponent("\(name)@2x.png"), scale: 2)
    }
  }
}
