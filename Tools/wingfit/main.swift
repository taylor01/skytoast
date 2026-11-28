import Foundation
import simd

// Is the lofted surface itself expensive, or is the cost in the shape nodes?
let beat = WingBeat()
var chain = WingChain(upperArm: 58, forearm: 52, hand: 65)
chain.primaryPlumage.innerLength *= 1.5
chain.primaryPlumage.outerLength *= 1.5
chain.secondaryPlumage.innerLength *= 1.5
chain.secondaryPlumage.outerLength *= 1.5

let pose = beat.pose(atPhase: 1.0)
let solution = chain.solve(for: pose)

var clock = Date()
func lap(_ label: String, _ n: Int) {
    let ms = -clock.timeIntervalSinceNow * 1000
    print(String(format: "  %-34@ %8.2f ms for %d calls  (%.4f ms each)",
                 label as NSString, ms, n, ms / Double(n)))
    clock = Date()
}

clock = Date()
for _ in 0..<1000 { _ = chain.solve(for: pose) }
lap("chain.solve", 1000)

for _ in 0..<1000 { _ = chain.primaries(for: pose, from: solution) }
lap("chain.primaries", 1000)

for _ in 0..<100 { _ = chain.surface(for: pose, from: solution, spanSteps: 9, chordSteps: 4) }
lap("chain.surface 9x4", 100)

for _ in 0..<100 { _ = chain.surface(for: pose, from: solution, spanSteps: 18, chordSteps: 6) }
lap("chain.surface 18x6", 100)

let g = chain.surface(for: pose, from: solution, spanSteps: 9, chordSteps: 4)
print("\n  grid: \(g.count) stations x \(g.first?.count ?? 0) chord samples")
print("  finite: \(g.allSatisfy { $0.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite } })")
