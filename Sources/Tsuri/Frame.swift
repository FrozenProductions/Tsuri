import CoreGraphics
import Foundation

struct Reel {
  let center: Double
  let width: Double
  let fish: Double
  var row = 0
  var height = 0
}

// BGRA memory is borrowed only while the capture buffer is locked.
struct Frame {
  let pixels: UnsafePointer<UInt8>
  let strideBytes: Int
  let w: Int
  let h: Int

  private func rgb(_ x: Int, _ y: Int) -> (Int, Int, Int) {
    let p = pixels + y * strideBytes + x * 4
    return (Int(p[2]), Int(p[1]), Int(p[0]))
  }

  private func white(_ x: Int, _ y: Int, threshold: Int = 206) -> Bool {
    let (r, g, b) = rgb(x, y)
    return min(r, g, b) >= threshold && max(r, g, b) - min(r, g, b) < 32
  }

  // Selected slot has a thin bright square border, unlike the dark idle slots.
  func selected(slot: Int) -> Bool {
    for y in stride(from: h - 1, through: h * 3 / 4, by: -1) {
      var x = 0
      while x < w {
        guard white(x, y, threshold: 175) else {
          x += 1
          continue
        }
        let left = x
        while x < w && white(x, y, threshold: 175) { x += 1 }
        let size = x - left
        guard size >= 32, size <= w / 7, y > size,
          abs(left + size / 2 - w / 2 - (slot - 5) * (size + 2)) < size / 2
        else { continue }
        let hits = (1...9).filter { i in
          let row = y - size * i / 10
          return (-3...3).contains { dx in
            left + dx >= 0 && left + dx < w && white(left + dx, row, threshold: 165)
          }
        }
        if hits.count >= 7 { return true }
      }
    }
    return false
  }

  private func green(_ x: Int, _ y: Int) -> Bool {
    let (r, g, b) = rgb(x, y)
    return g > 65 && g > r + 22 && g > b + 22
  }

  func perfectCast() -> Bool {
    for x in stride(from: w / 6, to: w * 5 / 6, by: 2) {
      var y = 0
      while y < h - 48 {
        guard green(x, y) else {
          y += 1
          continue
        }
        let top = y
        while y < h && green(x, y) { y += 1 }
        let cap = y - top
        guard (2...40).contains(cap) else { continue }
        // Allow the dark separator between the cap and the filled column.
        var start = y
        while start < min(h, y + max(4, cap)) && !white(x, start) { start += 1 }
        let length = max(40, cap * 9)
        guard start - y <= max(4, cap), start + length < h,
          white(x, start), (1...10).allSatisfy({ white(x, start + length * $0 / 10) })
        else { continue }
        let offset = max(5, cap * 2)
        if x >= offset && x + offset < w && !white(x - offset, start + length / 2)
          && !white(x + offset, start + length / 2)
        {
          return true
        }
      }
    }
    return false
  }

  private func marker(_ x: Int, _ y: Int, locked: Bool = false) -> Bool {
    let (r, g, b) = rgb(x, y)
    if locked {
      return (35...88).contains(r) && (-3...19).contains(g - r) && (5...29).contains(b - g)
    }
    return (44...88).contains(r) && (3...17).contains(g - r) && (9...29).contains(b - g)
  }

  func reel(tracking last: Reel? = nil) -> Reel? {
    if let last, last.height > 0, let current = trackedReel(last) {
      return current
    }
    // Find the narrow blue-gray vertical cursor, including when outside the zone.
    for y in stride(from: h / 4, to: h * 19 / 20, by: 8) {
      var x = 0
      while x < w {
        guard marker(x, y) else {
          x += 2
          continue
        }
        let left = x
        while x < w && marker(x, y) { x += 1 }
        let thickness = x - left
        guard (3...36).contains(thickness) else { continue }
        let fish = left + thickness / 2
        var top = y
        var bottom = y
        while top > 0 && marker(fish, top - 1) { top -= 1 }
        while bottom + 1 < h && marker(fish, bottom + 1) { bottom += 1 }
        let height = bottom - top + 1
        guard height >= 4 * thickness, height <= 12 * thickness, height >= 22 else { continue }
        let mid = (top + bottom) / 2
        if let zone = zone(at: mid, height: height) {
          return Reel(
            center: Double(zone.midX), width: Double(zone.width), fish: Double(fish), row: mid,
            height: height)
        }
      }
    }
    return nil
  }

  // The marker can cross an arrow or leave the white zone. Measure the same
  // column at seven heights instead of requiring a continuous vertical run.
  private func trackedReel(_ last: Reel) -> Reel? {
    let y = last.row
    let height = last.height
    guard y >= height / 2, y + height / 2 < h,
      let bar = zone(at: y, height: height)
    else { return nil }
    var best: (x: Int, score: Double)?
    var start = 0
    for x in 0...w {
      if x < w {
        var matches = 0
        for offset in -3...3 {
          if marker(x, y + offset * height / 8, locked: true) { matches += 1 }
          if offset + 4 - matches > 2 { break }
        }
        if matches >= 5 { continue }
      }
      let thickness = x - start
      defer { start = x + 1 }
      guard thickness >= max(2, height / 15), thickness <= height / 3 else { continue }
      let mid = start + thickness / 2
      let score = abs(Double(mid) - last.fish) + Double(abs(height - 7 * thickness)) / 4
      if best == nil || score < (best?.score ?? .infinity) { best = (mid, score) }
    }
    guard let best else { return nil }
    return Reel(center: bar.midX, width: bar.width, fish: Double(best.x), row: y, height: height)
  }

  // The control bar changes from white to an amber/brown tint when the fish escapes.
  // Its green component fades toward red as the progress meter drains.
  private func missedZone(_ x: Int, _ y: Int) -> Bool {
    let (r, g, b) = rgb(x, y)
    return (50...92).contains(r) && (30...80).contains(g) && (27...66).contains(b)
      && r - b >= 9 && r + 4 >= g && g + 5 >= b
  }

  private func zone(at y: Int, height: Int) -> CGRect? {
    guard y >= height / 2, y + height / 2 < h else { return nil }
    var left = 0
    var end = -height
    var count = 0
    var best = CGRect.zero
    let dy = height / 5
    // Text and bright scenery can span more pixels than a low-control rod.
    // Check both sides of the arrow and exclude scenery extending beyond the track.
    for x in 0..<w
    where
      (white(x, y - dy, threshold: 165) && white(x, y + dy, threshold: 165)
      && !white(x, y - height / 2) && !white(x, y + height / 2))
      || (missedZone(x, y - dy) && missedZone(x, y + dy)
        && !missedZone(x, y - height / 2) && !missedZone(x, y + height / 2))
    {
      if x - end > height / 2 {
        left = x
        count = 0
      }
      end = x
      count += 1
      let width = end - left + 1
      if width > Int(best.width), count * 2 >= width {
        best = CGRect(x: left, y: y, width: width, height: height)
      }
    }
    guard best.width > Double(height) * 0.72, best.width < Double(w) * 0.9 else { return nil }
    return best
  }

  func shake() -> CGPoint? {
    // The middle of SHAKE contains several thin white strokes inside a dark disk.
    for y in stride(from: 24, to: h - 24, by: 2) {
      var strokes = [Int]()
      var x = 0
      while x < w {
        guard white(x, y, threshold: 108) else {
          x += 1
          continue
        }
        let start = x
        while x < w && white(x, y, threshold: 108) { x += 1 }
        if x - start > 12 {
          strokes.removeAll()
          continue
        }
        strokes.append(start)
        guard strokes.count >= 6 else { continue }
        for count in 6...min(14, strokes.count) {
          let first = strokes[strokes.count - count]
          let span = x - first
          guard span >= 48, span <= 320 else { continue }
          let cx = (first + x) / 2
          let radius = Int(Double(span) * 0.675)
          guard cx > radius, cx + radius < w, y > radius, y + radius < h,
            dark(cx, y - radius / 2), dark(cx, y + radius / 2)
          else { continue }
          if let point = ring(cx, y, radius) { return point }
        }
      }
    }
    return nil
  }

  private func dark(_ x: Int, _ y: Int) -> Bool {
    let (r, g, b) = rgb(x, y)
    return max(r, g, b) < 112
  }

  private func intensity(_ x: Int, _ y: Int) -> Int {
    let (r, g, b) = rgb(x, y)
    return (r + g + b) / 3
  }

  private func ring(_ x: Int, _ y: Int, _ r: Int) -> CGPoint? {
    func edge(_ dx: Int, _ dy: Int) -> Int? {
      for d in (r * 83 / 100)...(r * 14 / 10) {
        let px = x + d * dx
        let py = y + d * dy
        guard px >= 0, px < w, py >= 0, py < h else { break }
        let inner = intensity(px - 3 * dx, py - 3 * dy)
        if intensity(px, py) > inner + 38 { return d }
      }
      return nil
    }
    guard let l = edge(-1, 0), let right = edge(1, 0),
      let t = edge(0, -1), let b = edge(0, 1),
      abs(l + right - t - b) <= max(4, r / 10)
    else { return nil }
    let cx = x + (right - l) / 2
    let cy = y + (b - t) / 2
    let radius = (l + right + t + b) / 4
    // Text occupies only the middle band of the button. Reject groups of hotbar labels.
    for sign in [-1, 1] {
      let row = cy + sign * radius * 2 / 5
      guard row >= 0, row < h, cx >= radius / 2, cx + radius / 2 < w else { return nil }
      var bright = 0
      for col in (cx - radius / 2)...(cx + radius / 2) where intensity(col, row) > 120 {
        bright += 1
      }
      if bright > radius / 12 { return nil }
    }
    guard cx >= radius, cx + radius < w, cy >= radius, cy + radius < h else { return nil }
    var letters = 0
    for row in (cy - radius / 5)...(cy + radius / 5) {
      for col in (cx - radius * 3 / 4)...(cx + radius * 3 / 4) where white(col, row, threshold: 165)
      { letters += 1 }
    }
    guard letters > radius * radius / 50 else { return nil }
    var hits = 0
    var interior = 0
    for i in 0..<24 {
      let angle = Double(i) * Double.pi / 12
      let ix = cx + Int(cos(angle) * Double(radius) * 0.81)
      let iy = cy + Int(sin(angle) * Double(radius) * 0.81)
      guard ix >= 0, ix < w, iy >= 0, iy < h else { continue }
      if dark(ix, iy) { interior += 1 }
      let baseline = intensity(ix, iy)
      for d in (radius - 3)...(radius + 3) {
        let px = cx + Int(cos(angle) * Double(d))
        let py = cy + Int(sin(angle) * Double(d))
        let ox = cx + Int(cos(angle) * Double(d + 3))
        let oy = cy + Int(sin(angle) * Double(d + 3))
        guard ox >= 0, ox < w, oy >= 0, oy < h else { continue }
        if intensity(px, py) > max(baseline + 39, intensity(ox, oy) + 27) {
          hits += 1
          break
        }
      }
    }
    return interior >= 20 && hits >= 21 ? CGPoint(x: cx, y: cy) : nil
  }
}
