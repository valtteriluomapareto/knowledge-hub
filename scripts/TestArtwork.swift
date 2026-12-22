// Decode independently of the compositor and check the asymmetric test pattern.
import AppKit

for (index, path) in CommandLine.arguments.dropFirst().enumerated() {
  // Compare the encoded components without a second calibrated RGB conversion.
  let data = try Data(contentsOf: URL(fileURLWithPath: path))
  guard let bitmap = NSBitmapImageRep(data: data), bitmap.pixelsWide == 1320,
    bitmap.pixelsHigh == 2868, !bitmap.hasAlpha,
    let upper = bitmap.colorAt(x: 660, y: 980),
    let lower = bitmap.colorAt(x: 660, y: 2450),
    upper.redComponent > 0.98, lower.blueComponent > 0.98,
    abs(upper.greenComponent * 255 - CGFloat(index * 40)) < 2
  else { exit(1) }
}
