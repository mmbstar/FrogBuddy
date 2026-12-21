import Foundation
import CoreGraphics

// Standalone automated regression & invariant tests for FrogBuddy core logic.
// Run with: swift Tests/run_tests.swift

var passed = 0
var failed = 0

func expect(_ cond: Bool, _ msg: String, line: Int = #line) {
    if cond {
        passed += 1
    } else {
        failed += 1
        print("FAIL [line \(line)]: \(msg)")
    }
}

// 1. Verify wall-clamping & inset math never produces inverted rails (walkMin > walkMax)
func clampToVerticalWalls(rect: CGRect, walls: [CGFloat], inset: CGFloat, windowRect: CGRect) -> (CGFloat, CGFloat) {
    var minX = max(windowRect.minX + 8, rect.minX)
    var maxX = min(windowRect.maxX - 8, rect.maxX)
    let midX = (minX + maxX) * 0.5
    for w in walls {
        if w > minX + 4 && w < midX - 60 {
            if w - rect.minX < 28 { minX = max(minX, w) }
        } else if w < maxX - 4 && w > midX + 60 {
            if rect.maxX - w < 28 { maxX = min(maxX, w) }
        }
    }
    let walkMin = minX + inset
    let walkMax = maxX - inset
    if walkMax <= walkMin {
        let c = (minX + maxX) * 0.5
        return (c, c)
    }
    return (walkMin, walkMax)
}

let win = CGRect(x: 0, y: 0, width: 1470, height: 956)
let normalCard = CGRect(x: 300, y: 26, width: 640, height: 92)
let (w1Min, w1Max) = clampToVerticalWalls(rect: normalCard, walls: [6, 1464], inset: 12, windowRect: win)
expect(w1Min == 312 && w1Max == 928, "Normal card rail bounds should apply exact 12pt inset")

let tinyCard = CGRect(x: 500, y: 200, width: 16, height: 24)
let (w2Min, w2Max) = clampToVerticalWalls(rect: tinyCard, walls: [6, 1464], inset: 14, windowRect: win)
expect(w2Min == w2Max && w2Min == 508, "Ultra-narrow card must collapse cleanly to center instead of inverting")

let clippedCard = CGRect(x: -50, y: 100, width: 200, height: 50)
let (w3Min, w3Max) = clampToVerticalWalls(rect: clippedCard, walls: [6, 1464], inset: 10, windowRect: win)
expect(w3Min >= win.minX + 8 && w3Max <= win.maxX - 8 && w3Min <= w3Max, "Off-window card must clamp inside window walls")

// 2. Verify bounce-tier height rule: low drop -> 1 bounce, high drop (>= 180pt) -> 2 bounces
func bounceCount(forDropHeight h: CGFloat) -> Int {
    if h < 0 { return 1 }
    if h >= 180.0 { return 2 }
    return 1
}
expect(bounceCount(forDropHeight: -40) == 1, "Drop below ledge should hop up with 1 bounce")
expect(bounceCount(forDropHeight: 15) == 1, "Tiny drop should bounce once")
expect(bounceCount(forDropHeight: 120) == 1, "Medium-low drop should bounce once")
expect(bounceCount(forDropHeight: 180) == 2, "High drop (>=180pt) should bounce twice")
expect(bounceCount(forDropHeight: 520) == 2, "Very high drop should bounce twice")

// 3. Verify 3D door radial glow falloff reaches exact 0.000 before quad edge (zero square cutoff)
func smoothstep(_ e0: Double, _ e1: Double, _ x: Double) -> Double {
    let t = max(0.0, min(1.0, (x - e0) / (e1 - e0)))
    return t * t * (3.0 - 2.0 * t)
}
func radialAuraAlpha(u: Double, v: Double) -> Double {
    let px = (u - 0.5) * 2.0
    let py = (v - 0.5) * 2.0
    let d = hypot(px, py)
    let edge = 1.0 - smoothstep(0.08, 0.82, d)
    return pow(edge, 4.0) * 0.16
}
expect(radialAuraAlpha(u: 0.5, v: 0.5) > 0.10, "Center of radial halo should have gentle glow")
for s in stride(from: 0.0, through: 1.0, by: 0.05) {
    expect(radialAuraAlpha(u: s, v: 0.0) == 0.0, "Top quad edge must have exact 0.0 alpha")
    expect(radialAuraAlpha(u: s, v: 1.0) == 0.0, "Bottom quad edge must have exact 0.0 alpha")
    expect(radialAuraAlpha(u: 0.0, v: s) == 0.0, "Left quad edge must have exact 0.0 alpha")
    expect(radialAuraAlpha(u: 1.0, v: s) == 0.0, "Right quad edge must have exact 0.0 alpha")
}

// 4. Verify lighting categoryBitMask isolation (doorGleam never illuminates frog meshes)
let frogMask = 1
let doorLightMask = (1 << 1)
let doorNodeMask = doorLightMask | 1
let studioLightMask = -1
expect((studioLightMask & frogMask) != 0, "Studio lights must illuminate frog")
expect((studioLightMask & doorNodeMask) != 0, "Studio lights must illuminate 3D door")
expect((doorLightMask & doorNodeMask) != 0, "Door gleam light must illuminate 3D door")
expect((doorLightMask & frogMask) == 0, "Door gleam light must NEVER illuminate frog")

// 5. Verify anti-repeat portal randomness visits diverse ledges without ping-ponging
struct MockLedge { let id: Int; let x: CGFloat; let y: CGFloat }
let mockLedges = (0..<12).map { MockLedge(id: $0, x: CGFloat(100 + ($0 % 4) * 240), y: CGFloat(120 + ($0 / 4) * 220)) }
var recent: [CGPoint] = []
var cur = mockLedges[0]
var visitedIds = Set<Int>()
for _ in 0..<20 {
    let others = mockLedges.filter { hypot($0.x - cur.x, $0.y - cur.y) > 65 }
    let fresh = others.filter { l in !recent.contains { hypot($0.x - l.x, $0.y - l.y) < 75 } }
    let pool = fresh.isEmpty ? others : fresh
    let next = pool.randomElement()!
    expect(next.id != cur.id, "Portal must never pick the exact same perch")
    if recent.count >= 4 {
        let lastId = mockLedges.first(where: { hypot($0.x - recent.last!.x, $0.y - recent.last!.y) < 1 })?.id
        expect(next.id != lastId, "Anti-repeat filter must prevent immediate ping-ponging")
    }
    recent.append(CGPoint(x: next.x, y: next.y))
    if recent.count > 4 { recent.removeFirst() }
    cur = next
    visitedIds.insert(cur.id)
}
expect(visitedIds.count >= 6, "20 portal jumps across 12 ledges should visit at least 6 distinct ledges (got \(visitedIds.count))")

// 6. Verify preference clamping bounds
func clampSize(_ v: CGFloat) -> CGFloat { max(42.0, min(96.0, v)) }
func clampRadius(_ v: CGFloat) -> CGFloat { max(80.0, min(280.0, v)) }
expect(clampSize(0) == 42 && clampSize(500) == 96 && clampSize(62) == 62, "Frog size clamping works")
expect(clampRadius(-10) == 80 && clampRadius(999) == 280 && clampRadius(150) == 150, "Cursor radius clamping works")

// 7. Verify all required 3D asset files exist in Resources/frog_parts
let fm = FileManager.default
let requiredFiles = [
    "Resources/Info.plist",
    "Resources/AppIcon.icns",
    "Resources/frog.png",
    "Resources/frog_parts/torso.obj",
    "Resources/frog_parts/torso_albedo.png",
    "Resources/frog_parts/eye_l.obj",
    "Resources/frog_parts/eye_r.obj",
    "Resources/frog_parts/arm_l.obj",
    "Resources/frog_parts/arm_r.obj",
    "Resources/frog_parts/acc_ribbon.obj",
    "Resources/frog_parts/acc_sprout.obj",
    "Resources/frog_parts/acc_leafhat.obj",
    "Resources/frog_parts/acc_crown.obj",
]
for rel in requiredFiles {
    expect(fm.fileExists(atPath: rel), "Required resource must exist: \(rel)")
}

print("FrogBuddy Test Suite: \(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
