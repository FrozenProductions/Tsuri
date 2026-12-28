import Foundation

struct Steering {
  private struct Sample {
    let time: Double
    let bar: Double
    let fish: Double
    let right: Bool
  }

  private var samples: [Sample] = []
  // Observed delay from input to visible acceleration, in seconds.
  private let latency = 0.095
  private let velocityWindow = 0.065

  mutating func shouldHold(_ reel: Reel, now: Double, holding: Bool) -> Bool {
    if let last = samples.last, now - last.time > 0.15 { samples.removeAll() }
    samples.removeAll { now - $0.time > latency + velocityWindow + 0.05 }
    let right = direction(reel, now: now, holding: holding)
    samples.append(Sample(time: now, bar: reel.center, fish: reel.fish, right: right))
    return right
  }

  private func direction(_ reel: Reel, now: Double, holding: Bool) -> Bool {
    let error = reel.fish - reel.center
    // While the initial prompt slides in both controls are stationary.
    if abs(error) <= 1,
      samples.allSatisfy({ abs($0.bar - reel.center) <= 1 && abs($0.fish - reel.fish) <= 1 })
    {
      return false
    }
    guard let past = samples.last(where: { now - $0.time >= velocityWindow }) ?? samples.first,
      now - past.time > 0.004
    else { return error > 0 }
    let dt = now - past.time
    let scale = reel.height > 0 ? Double(reel.height) / 52 : 1
    let targetSpeed = min(420 * scale, max(-420 * scale, (reel.fish - past.fish) / dt))
    var speed = (reel.center - past.bar) / dt
    var bar = reel.center

    // A measured velocity represents the midpoint of the sampling interval.
    // Integrate pending key changes up to the moment the next command takes effect.
    var start = now - dt / 2
    for (index, sample) in samples.enumerated() {
      let end = index + 1 < samples.count ? samples[index + 1].time + latency : now + latency
      guard end > start else { continue }
      let acceleration = (sample.right ? 900.0 : -1090.0) * scale
      let visible = max(0, now - start)
      let duration = end - start
      if duration > visible {
        bar += (duration - visible) * (speed + acceleration * (duration + visible) / 2)
      }
      speed += acceleration * duration
      start = end
    }

    let projectedError = reel.fish + targetSpeed * latency - bar
    let desiredSpeed = targetSpeed + projectedError * 5
    let correction = desiredSpeed - speed
    if abs(correction) < 10 * scale { return holding }
    return correction > 0
  }
}
