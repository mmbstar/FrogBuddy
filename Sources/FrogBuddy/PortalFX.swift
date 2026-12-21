import AppKit
import CoreGraphics
import Foundation
import SceneKit

// MARK: - Pure 3D Silver-White Spatial Door Rig (Shared by FrogView & Remote Portal Window)

final class SpatialDoor3DRig {
    let rootNode = SCNNode()
    let scalePivot = SCNNode()
    let doorLeafPivot = SCNNode()
    private let interiorPlaneNode: SCNNode
    private let interiorMat: SCNMaterial
    private let auraPlaneNode: SCNNode
    private let auraMat: SCNMaterial
    private var moteNodes: [(node: SCNNode, phase: CGFloat, radius: CGFloat, baseY: CGFloat, speed: CGFloat)] = []
    private let depthMaskRoot = SCNNode()

    /// Lighting category bit exclusively for the 3D Silver-White Door (so doorGleam NEVER over-brightens FrogBuddy!)
    static let doorLightMask: Int = (1 << 1)

    /// Door opening dimensions in FrogBuddy 3D world units (base sits flush at local y = 0)
    static let openingWidth: CGFloat  = 1.12
    static let openingHeight: CGFloat = 1.66

    /// Procedural high-contrast studio reflection environment map for authentic brushed silver-white & chrome 3D PBR!
    /// (Only affects `.physicallyBased` door materials; FrogBuddy's `.lambert` clay body stays 100% unchanged!)
    static func makeStudioSilverEnvImage() -> NSImage {
        let w = 256, h = 128
        let img = NSImage(size: NSSize(width: w, height: h))
        img.lockFocus()
        defer { img.unlockFocus() }
        guard let ctx = NSGraphicsContext.current?.cgContext else { return img }
        let cs = CGColorSpaceCreateDeviceRGB()

        // Cool-silver studio horizon gradient (bright softbox zenith -> crisp silver horizon -> deep slate floor bounce)
        let bgColors = [
            NSColor(calibratedRed: 0.96, green: 0.98, blue: 1.00, alpha: 1.0).cgColor,
            NSColor(calibratedRed: 0.72, green: 0.77, blue: 0.86, alpha: 1.0).cgColor,
            NSColor(calibratedRed: 0.28, green: 0.33, blue: 0.44, alpha: 1.0).cgColor,
            NSColor(calibratedRed: 0.46, green: 0.52, blue: 0.62, alpha: 1.0).cgColor,
        ] as CFArray
        if let g = CGGradient(colorsSpace: cs, colors: bgColors, locations: [0.0, 0.36, 0.56, 1.0]) {
            ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: CGFloat(h)), end: CGPoint(x: 0, y: 0), options: [])
        }

        // Studio specular softbox strips for crisp anisotropic-like silver gleams on beveled edges & chrome knob
        ctx.setFillColor(NSColor(calibratedRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.92).cgColor)
        ctx.fill(CGRect(x: 28, y: 74, width: 58, height: 34))
        ctx.setFillColor(NSColor(calibratedRed: 0.88, green: 0.94, blue: 1.0, alpha: 0.85).cgColor)
        ctx.fill(CGRect(x: 158, y: 66, width: 46, height: 42))
        return img
    }

    init(includeDepthMask: Bool) {
        rootNode.name = "SpatialDoorRoot"
        scalePivot.name = "SpatialDoorScalePivot"
        rootNode.addChildNode(scalePivot)

        // 1. Authentic Brushed Silver-White & Platinum Architectural PBR Materials (Rich 3D Bevel Contrast, Never Blown-Out!)
        let frameSilverMat = SCNMaterial()
        frameSilverMat.lightingModel = .physicallyBased
        frameSilverMat.diffuse.contents = NSColor(calibratedRed: 0.84, green: 0.87, blue: 0.92, alpha: 1.0)
        frameSilverMat.metalness.contents = NSNumber(value: 0.65)
        frameSilverMat.roughness.contents = NSNumber(value: 0.25)
        frameSilverMat.emission.contents = NSColor(calibratedRed: 0.04, green: 0.05, blue: 0.07, alpha: 1.0)

        let innerTrimMat = SCNMaterial()
        innerTrimMat.lightingModel = .physicallyBased
        innerTrimMat.diffuse.contents = NSColor(calibratedRed: 0.54, green: 0.59, blue: 0.68, alpha: 1.0)
        innerTrimMat.metalness.contents = NSNumber(value: 0.72)
        innerTrimMat.roughness.contents = NSNumber(value: 0.30)
        innerTrimMat.emission.contents = NSColor(calibratedRed: 0.02, green: 0.03, blue: 0.05, alpha: 1.0)

        let doorLeafMat = SCNMaterial()
        doorLeafMat.lightingModel = .physicallyBased
        doorLeafMat.diffuse.contents = NSColor(calibratedRed: 0.91, green: 0.93, blue: 0.97, alpha: 1.0)
        doorLeafMat.metalness.contents = NSNumber(value: 0.48)
        doorLeafMat.roughness.contents = NSNumber(value: 0.22)
        doorLeafMat.emission.contents = NSColor(calibratedRed: 0.05, green: 0.06, blue: 0.08, alpha: 1.0)

        let panelAccentMat = SCNMaterial()
        panelAccentMat.lightingModel = .physicallyBased
        panelAccentMat.diffuse.contents = NSColor(calibratedRed: 0.62, green: 0.67, blue: 0.75, alpha: 1.0)
        panelAccentMat.metalness.contents = NSNumber(value: 0.64)
        panelAccentMat.roughness.contents = NSNumber(value: 0.28)
        panelAccentMat.emission.contents = NSColor(calibratedRed: 0.02, green: 0.03, blue: 0.05, alpha: 1.0)

        let chromeMat = SCNMaterial()
        chromeMat.lightingModel = .physicallyBased
        chromeMat.diffuse.contents = NSColor(calibratedRed: 0.95, green: 0.97, blue: 1.00, alpha: 1.0)
        chromeMat.metalness.contents = NSNumber(value: 0.96)
        chromeMat.roughness.contents = NSNumber(value: 0.07)
        chromeMat.emission.contents = NSColor(calibratedRed: 0.06, green: 0.07, blue: 0.10, alpha: 1.0)

        let openW = Self.openingWidth
        let openH = Self.openingHeight
        let jambW: CGFloat = 0.14
        let frameDepth: CGFloat = 0.22
        let sillH: CGFloat = 0.055

        func addBox(w: CGFloat, h: CGFloat, l: CGFloat, chamfer: CGFloat, mat: SCNMaterial, pos: SCNVector3, parent: SCNNode, order: Int = 0) {
            let box = SCNBox(width: w, height: h, length: l, chamferRadius: chamfer)
            box.materials = [mat]
            let n = SCNNode(geometry: box)
            n.position = pos
            n.renderingOrder = order
            n.categoryBitMask = Self.doorLightMask | 1
            parent.addChildNode(n)
        }

        // Outer sculpted 3D silver-white jambs, top lintel, stepped crown cornice, & floor threshold sill
        let jambH = openH + 0.06
        addBox(w: jambW, h: jambH, l: frameDepth, chamfer: 0.024, mat: frameSilverMat,
               pos: SCNVector3(-(openW * 0.5 + jambW * 0.5), sillH + jambH * 0.5 - 0.02, 0), parent: scalePivot)
        addBox(w: jambW, h: jambH, l: frameDepth, chamfer: 0.024, mat: frameSilverMat,
               pos: SCNVector3(+(openW * 0.5 + jambW * 0.5), sillH + jambH * 0.5 - 0.02, 0), parent: scalePivot)

        // Inner platinum depth reveal strips along the doorway opening
        addBox(w: 0.032, h: openH, l: frameDepth * 0.92, chamfer: 0.008, mat: innerTrimMat,
               pos: SCNVector3(-(openW * 0.5 + 0.012), sillH + openH * 0.5, 0), parent: scalePivot)
        addBox(w: 0.032, h: openH, l: frameDepth * 0.92, chamfer: 0.008, mat: innerTrimMat,
               pos: SCNVector3(+(openW * 0.5 + 0.012), sillH + openH * 0.5, 0), parent: scalePivot)
        addBox(w: openW + 0.04, h: 0.032, l: frameDepth * 0.92, chamfer: 0.008, mat: innerTrimMat,
               pos: SCNVector3(0, sillH + openH + 0.01, 0), parent: scalePivot)

        // Top lintel & stepped architectural crown cornice
        let topY = sillH + openH + 0.075
        addBox(w: openW + jambW * 2.0 + 0.04, h: 0.13, l: frameDepth + 0.03, chamfer: 0.024, mat: frameSilverMat,
               pos: SCNVector3(0, topY, 0.008), parent: scalePivot)
        addBox(w: openW + jambW * 2.0 + 0.16, h: 0.065, l: frameDepth + 0.07, chamfer: 0.018, mat: frameSilverMat,
               pos: SCNVector3(0, topY + 0.082, 0.018), parent: scalePivot)

        // Floor threshold sill sitting flush on local y = 0
        addBox(w: openW + jambW * 2.0 + 0.10, h: sillH, l: frameDepth + 0.07, chamfer: 0.016, mat: frameSilverMat,
               pos: SCNVector3(0, sillH * 0.5, 0.016), parent: scalePivot)

        // Tiny gleaming 3D silver hinges on left jamb
        for hy in [sillH + openH * 0.24, sillH + openH * 0.76] {
            let hinge = SCNCylinder(radius: 0.022, height: 0.095)
            hinge.materials = [chromeMat]
            let hn = SCNNode(geometry: hinge)
            hn.position = SCNVector3(-openW * 0.5 - 0.005, hy, frameDepth * 0.42)
            hn.categoryBitMask = Self.doorLightMask | 1
            scalePivot.addChildNode(hn)
        }

        // 2. Real 3D Hinged Paneled Silver-White Door Leaf (Swings open outward-left around left jamb!)
        let leafW = openW - 0.015
        let leafH = openH - 0.015
        let leafT: CGFloat = 0.082
        doorLeafPivot.name = "DoorLeafPivot"
        doorLeafPivot.position = SCNVector3(-openW * 0.5 + 0.008, sillH, frameDepth * 0.36)
        scalePivot.addChildNode(doorLeafPivot)

        // Main chamfered 3D door leaf slab
        addBox(w: leafW, h: leafH, l: leafT, chamfer: 0.016, mat: doorLeafMat,
               pos: SCNVector3(leafW * 0.5, leafH * 0.5, -leafT * 0.5), parent: doorLeafPivot)

        // Sculpted 3D decorative molding panels on BOTH front & back faces of the door leaf
        for faceSign: CGFloat in [1.0, -1.0] {
            let zFace = -leafT * 0.5 + faceSign * (leafT * 0.5 + 0.006)
            // Upper panel border + raised center
            addBox(w: leafW * 0.72, h: leafH * 0.42, l: 0.018, chamfer: 0.006, mat: panelAccentMat,
                   pos: SCNVector3(leafW * 0.5, leafH * 0.70, zFace), parent: doorLeafPivot)
            addBox(w: leafW * 0.58, h: leafH * 0.32, l: 0.024, chamfer: 0.006, mat: doorLeafMat,
                   pos: SCNVector3(leafW * 0.5, leafH * 0.70, zFace + faceSign * 0.005), parent: doorLeafPivot)
            // Lower panel border + raised center
            addBox(w: leafW * 0.72, h: leafH * 0.33, l: 0.018, chamfer: 0.006, mat: panelAccentMat,
                   pos: SCNVector3(leafW * 0.5, leafH * 0.25, zFace), parent: doorLeafPivot)
            addBox(w: leafW * 0.58, h: leafH * 0.23, l: 0.024, chamfer: 0.006, mat: doorLeafMat,
                   pos: SCNVector3(leafW * 0.5, leafH * 0.25, zFace + faceSign * 0.005), parent: doorLeafPivot)

            // Real 3D Chrome-Silver Doorknob (escutcheon plate + cylindrical stem + spherical knob) on BOTH sides!
            let knobX = leafW * 0.85
            let knobY = leafH * 0.48
            let plate = SCNCylinder(radius: 0.048, height: 0.014)
            plate.materials = [panelAccentMat]
            let plateNode = SCNNode(geometry: plate)
            plateNode.eulerAngles = SCNVector3(CGFloat.pi * 0.5, 0, 0)
            plateNode.position = SCNVector3(knobX, knobY, zFace + faceSign * 0.006)
            plateNode.categoryBitMask = Self.doorLightMask | 1
            doorLeafPivot.addChildNode(plateNode)

            let stem = SCNCylinder(radius: 0.017, height: 0.062)
            stem.materials = [chromeMat]
            let stemNode = SCNNode(geometry: stem)
            stemNode.eulerAngles = SCNVector3(CGFloat.pi * 0.5, 0, 0)
            stemNode.position = SCNVector3(knobX, knobY, zFace + faceSign * 0.036)
            stemNode.categoryBitMask = Self.doorLightMask | 1
            doorLeafPivot.addChildNode(stemNode)

            let knob = SCNSphere(radius: 0.050)
            knob.segmentCount = 24
            knob.materials = [chromeMat]
            let knobNode = SCNNode(geometry: knob)
            knobNode.position = SCNVector3(knobX, knobY, zFace + faceSign * 0.072)
            knobNode.categoryBitMask = Self.doorLightMask | 1
            doorLeafPivot.addChildNode(knobNode)
        }

        // 3. Recessed 3D Luminous Silver-White Dimensional Interior (Strictly clipped to doorway opening by depth mask!)
        // Placed at z = -1.12 so FrogBuddy physically walks INTO the 3D silver-white light chamber!
        let intPlane = SCNPlane(width: openW * 2.10, height: openH * 1.65)
        interiorMat = SCNMaterial()
        interiorMat.lightingModel = .constant
        interiorMat.diffuse.contents = NSColor(calibratedRed: 0.94, green: 0.97, blue: 1.0, alpha: 1.0)
        interiorMat.isDoubleSided = true
        interiorMat.writesToDepthBuffer = false
        interiorMat.readsFromDepthBuffer = true
        interiorMat.shaderModifiers = [.fragment: """
            #pragma body
            vec2 uv = _surface.diffuseTexcoord * 2.0 - 1.0;
            float r = length(uv * vec2(1.05, 0.82));
            float ang = atan2(uv.y, uv.x);
            float t = u_time;
            float swirl1 = sin(ang * 3.0 - t * 2.3 + r * 5.0) * 0.5 + 0.5;
            float swirl2 = sin(ang * 5.0 + t * 1.7 - r * 6.5) * 0.5 + 0.5;
            float shimmer = mix(swirl1, swirl2, 0.45);
            vec3 deepSilver = vec3(0.20, 0.27, 0.40);
            vec3 pearlWhite = vec3(0.76, 0.82, 0.90);
            vec3 coreGlow   = vec3(0.88, 0.92, 0.96);
            float centerMix = clamp(1.0 - smoothstep(0.0, 1.18, r), 0.0, 1.0);
            vec3 col = mix(deepSilver, pearlWhite, clamp(centerMix * 0.72 + shimmer * 0.22, 0.0, 1.0));
            col = mix(col, coreGlow, pow(centerMix, 2.3) * 0.44);
            // Gentle twinkling starlight dust inside the silver-white portal depth
            vec2 st = (_surface.diffuseTexcoord + vec2(0.0, t * 0.025)) * 16.0;
            vec2 g = floor(st);
            float h = fract(sin(dot(g, vec2(127.1, 311.7))) * 43758.5453);
            vec2 f = fract(st) - 0.5;
            float star = step(0.90, h) * (1.0 - smoothstep(0.04, 0.24, length(f))) * (0.50 + 0.50 * sin(t * 4.0 + h * 28.0));
            col += vec3(0.92, 0.96, 1.0) * star * 0.65;
            _output.color = vec4(col, _surface.diffuse.a);
        """]
        intPlane.materials = [interiorMat]
        interiorPlaneNode = SCNNode(geometry: intPlane)
        interiorPlaneNode.position = SCNVector3(0, sillH + openH * 0.5, -1.12)
        interiorPlaneNode.renderingOrder = -22
        scalePivot.addChildNode(interiorPlaneNode)

        // 4. Ultra-Soft Strictly Radial Silver-White Rim Halo (Guaranteed alpha == 0.000 well inside quad & 240x240 window!)
        let auraPlane = SCNPlane(width: 2.30, height: 2.60)
        auraMat = SCNMaterial()
        auraMat.lightingModel = .constant
        auraMat.diffuse.contents = NSColor(calibratedRed: 0.90, green: 0.95, blue: 1.0, alpha: 1.0)
        auraMat.isDoubleSided = true
        auraMat.writesToDepthBuffer = false
        auraMat.readsFromDepthBuffer = false
        auraMat.blendMode = .alpha
        auraMat.shaderModifiers = [.fragment: """
            #pragma body
            vec2 p = (_surface.diffuseTexcoord - 0.5) * 2.0;
            float d = length(p);
            float edge = 1.0 - smoothstep(0.08, 0.82, d);
            float falloff = edge * edge * edge * edge;
            float a = falloff * 0.16 * _surface.diffuse.a;
            _output.color = vec4(0.86, 0.92, 0.98, a);
        """]
        auraPlane.materials = [auraMat]
        auraPlaneNode = SCNNode(geometry: auraPlane)
        auraPlaneNode.position = SCNVector3(0, sillH + openH * 0.5, -0.14)
        auraPlaneNode.renderingOrder = -28
        scalePivot.addChildNode(auraPlaneNode)

        // 5. Real 3D Floating Silver-White Starlight Motes drifting gently around the open threshold!
        let moteMat = SCNMaterial()
        moteMat.lightingModel = .constant
        moteMat.diffuse.contents = NSColor(calibratedRed: 0.96, green: 0.99, blue: 1.0, alpha: 0.95)
        for i in 0..<10 {
            let r = 0.018 + CGFloat(i % 3) * 0.009
            let sph = SCNSphere(radius: r)
            sph.segmentCount = 10
            sph.materials = [moteMat]
            let mn = SCNNode(geometry: sph)
            mn.renderingOrder = 10
            scalePivot.addChildNode(mn)
            moteNodes.append((
                node: mn,
                phase: CGFloat(i) * 0.68,
                radius: 0.28 + CGFloat(i % 4) * 0.14,
                baseY: sillH + 0.18 + CGFloat(i) * (openH * 0.082),
                speed: 1.15 + CGFloat(i % 3) * 0.35
            ))
        }

        // 6. Invisible 3D Depth-Mask Cutout Wall (True 3D Portal Occlusion!)
        // Renders at order -20 BEFORE frog's outline (-10) and body (0) and interior (-22 is behind it? Wait:
        // depth-mask MUST write depth BEFORE interior (-22) AND BEFORE frog (-10, 0), so put depth-mask at -25!)
        if includeDepthMask {
            buildDepthMask(openW: openW, openH: openH, sillH: sillH)
            scalePivot.addChildNode(depthMaskRoot)
        }

        // Crisp cool-silver local omni highlight EXCLUSIVE to the 3D Silver-White Door (`doorLightMask`)
        // -> Keeps the 3D silver-white door gleaming while casting ZERO harsh glare onto FrogBuddy's green body!
        let doorGleam = SCNNode()
        doorGleam.light = SCNLight()
        doorGleam.light?.type = .omni
        doorGleam.light?.categoryBitMask = Self.doorLightMask
        doorGleam.light?.color = NSColor(calibratedRed: 0.92, green: 0.96, blue: 1.0, alpha: 1.0)
        doorGleam.light?.intensity = 175
        doorGleam.light?.attenuationStartDistance = 0.5
        doorGleam.light?.attenuationEndDistance = 3.2
        doorGleam.position = SCNVector3(0.95, 1.65, 1.35)
        scalePivot.addChildNode(doorGleam)

        rootNode.isHidden = true
    }

    private func buildDepthMask(openW: CGFloat, openH: CGFloat, sillH: CGFloat) {
        let maskMat = SCNMaterial()
        maskMat.lightingModel = .constant
        maskMat.diffuse.contents = NSColor.black
        maskMat.colorBufferWriteMask = [] // Invisible! Writes ONLY to depth buffer!
        maskMat.writesToDepthBuffer = true
        maskMat.readsFromDepthBuffer = true
        maskMat.isDoubleSided = true

        func addMaskPlane(w: CGFloat, h: CGFloat, pos: SCNVector3, rotY: CGFloat = 0) {
            let p = SCNPlane(width: w, height: h)
            p.materials = [maskMat]
            let n = SCNNode(geometry: p)
            n.position = pos
            n.eulerAngles = SCNVector3(0, rotY, 0)
            n.renderingOrder = -25
            depthMaskRoot.addChildNode(n)
        }

        let maskZ: CGFloat = -0.02
        let sideW: CGFloat = 4.2
        let fullH: CGFloat = 6.0
        let halfW = openW * 0.5
        let topEdge = sillH + openH

        // Left wall mask (outside left jamb)
        addMaskPlane(w: sideW, h: fullH, pos: SCNVector3(-(halfW + sideW * 0.5), 1.0, maskZ))
        // Right wall mask (outside right jamb)
        addMaskPlane(w: sideW, h: fullH, pos: SCNVector3(+(halfW + sideW * 0.5), 1.0, maskZ))
        // Top wall mask (above lintel)
        addMaskPlane(w: openW + 0.04, h: 3.0, pos: SCNVector3(0, topEdge + 1.5, maskZ))
        // Bottom floor mask (below sill)
        addMaskPlane(w: openW + 0.04, h: 2.5, pos: SCNVector3(0, sillH - 1.25, maskZ))
    }

    /// Updates the 3D silver-white door appearance, hinged door swing, and 3D floating light motes.
    /// - Parameters:
    ///   - visible: Whether the door is currently active
    ///   - appear: 0..1 smooth 3D materialization scale & opacity
    ///   - swing: 0 = closed, 1 = fully swung open outward-left (-106°)
    ///   - glow: 0..1 portal interior glow & mote energy
    ///   - time: Running animation clock (seconds)
    func update(visible: Bool, appear: CGFloat, swing: CGFloat, glow: CGFloat, time: CGFloat) {
        guard visible && appear > 0.01 else {
            rootNode.isHidden = true
            return
        }
        rootNode.isHidden = false

        // Smooth vertical & radial 3D rise from threshold y=0
        let sx = max(0.02, appear)
        let sy = max(0.02, appear)
        scalePivot.scale = SCNVector3(sx, sy, sx)
        scalePivot.opacity = min(1.0, appear * 1.25)

        // Physically swing the 3D hinged silver-white door leaf outward-left (0° -> -106°)
        let maxSwingRad: CGFloat = -1.85
        doorLeafPivot.eulerAngles = SCNVector3(0, maxSwingRad * max(0.0, min(1.05, swing)), 0)

        // Luminous silver-white portal interior & strictly radial halo
        let portalOpenAlpha = max(0.0, min(1.0, glow * min(1.0, swing * 1.8 + 0.15)))
        interiorPlaneNode.isHidden = (portalOpenAlpha <= 0.01)
        interiorMat.diffuse.contents = NSColor(calibratedRed: 0.94, green: 0.97, blue: 1.0, alpha: portalOpenAlpha)

        let auraAlpha = max(0.0, min(1.0, (0.35 + 0.65 * glow) * appear))
        auraPlaneNode.isHidden = (auraAlpha <= 0.01)
        auraMat.diffuse.contents = NSColor(calibratedRed: 0.92, green: 0.96, blue: 1.0, alpha: auraAlpha)

        // Animate 3D silver-white starlight motes floating gently out of the open doorway
        let moteScale = max(0.0, min(1.0, glow * swing))
        for m in moteNodes {
            if moteScale <= 0.02 {
                m.node.isHidden = true
            } else {
                m.node.isHidden = false
                let a = time * m.speed + m.phase
                let mx = cos(a) * m.radius
                let my = m.baseY + sin(a * 1.4) * 0.10
                let mz = -0.18 + (0.5 + 0.5 * sin(a * 0.9 + m.phase)) * 0.56
                m.node.position = SCNVector3(mx, my, mz)
                let pulse = (0.55 + 0.45 * sin(time * 4.0 + m.phase * 2.0)) * moteScale
                m.node.scale = SCNVector3(pulse, pulse, pulse)
            }
        }
    }
}

// MARK: - Remote 3D Silver-White Door Overlay Window (100% Click-Through, Exact Matching 3D Camera!)

final class PortalOverlayWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class PortalEffectController {
    private let remoteWindow: PortalOverlayWindow
    private let scnView: SCNView
    private let doorRig: SpatialDoor3DRig

    /// Must match FrogBuddyApp.windowBoxSize & FrogView camera so Entry/Exit 3D doors match 1:1 pixel-for-pixel!
    static let boxSize: CGFloat = 240.0
    static let groundY: CGFloat = 56.0

    init() {
        let rect = NSRect(x: 0, y: 0, width: Self.boxSize, height: Self.boxSize)
        remoteWindow = PortalOverlayWindow(contentRect: rect, styleMask: [.borderless], backing: .buffered, defer: false)
        remoteWindow.isOpaque = false
        remoteWindow.backgroundColor = .clear
        remoteWindow.hasShadow = false
        remoteWindow.level = .floating
        remoteWindow.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        remoteWindow.isMovable = false
        remoteWindow.ignoresMouseEvents = true

        scnView = SCNView(frame: NSRect(origin: .zero, size: rect.size), options: [
            SCNView.Option.preferredRenderingAPI.rawValue: SCNRenderingAPI.metal.rawValue
        ])
        scnView.wantsLayer = true
        scnView.backgroundColor = .clear
        scnView.layer?.backgroundColor = NSColor.clear.cgColor
        scnView.antialiasingMode = .multisampling4X
        scnView.rendersContinuously = false
        scnView.autoenablesDefaultLighting = false

        let scene = SCNScene()
        scene.background.contents = NSColor.clear
        scene.lightingEnvironment.contents = SpatialDoor3DRig.makeStudioSilverEnvImage()
        scene.lightingEnvironment.intensity = 1.15

        // Identical studio lighting rig as FrogView so Entry/Exit 3D silver-white doors match 1:1 on handoff!
        let amb = SCNNode(); amb.light = SCNLight(); amb.light?.type = .ambient
        amb.light?.color = NSColor(calibratedRed: 0.95, green: 0.97, blue: 0.91, alpha: 1.0); amb.light?.intensity = 280
        scene.rootNode.addChildNode(amb)

        let topKey = SCNNode(); topKey.light = SCNLight(); topKey.light?.type = .directional
        topKey.light?.color = NSColor(calibratedRed: 1.0, green: 0.99, blue: 0.94, alpha: 1.0); topKey.light?.intensity = 340
        topKey.position = SCNVector3(-0.6, 3.2, 1.4); topKey.look(at: SCNVector3(0, 0.42, 0))
        scene.rootNode.addChildNode(topKey)

        let eyeSlash = SCNNode(); eyeSlash.light = SCNLight(); eyeSlash.light?.type = .directional
        eyeSlash.light?.color = NSColor(calibratedRed: 1.0, green: 0.98, blue: 0.90, alpha: 1.0); eyeSlash.light?.intensity = 360
        eyeSlash.position = SCNVector3(-2.4, 1.15, 2.2); eyeSlash.look(at: SCNVector3(0, 0.55, 0.25))
        scene.rootNode.addChildNode(eyeSlash)

        let bottomFill = SCNNode(); bottomFill.light = SCNLight(); bottomFill.light?.type = .directional
        bottomFill.light?.color = NSColor(calibratedRed: 0.92, green: 0.96, blue: 1.0, alpha: 1.0); bottomFill.light?.intensity = 340
        bottomFill.position = SCNVector3(0.8, -2.6, 1.9); bottomFill.look(at: SCNVector3(0, 0.35, 0.05))
        scene.rootNode.addChildNode(bottomFill)

        doorRig = SpatialDoor3DRig(includeDepthMask: true)
        scene.rootNode.addChildNode(doorRig.rootNode)

        let cam = SCNNode()
        cam.camera = SCNCamera()
        cam.camera?.fieldOfView = 30
        cam.camera?.zNear = 0.1
        cam.camera?.zFar = 30
        cam.position = SCNVector3(0, 1.70, 8.344)
        cam.look(at: SCNVector3(0, 0.932, 0))
        scene.rootNode.addChildNode(cam)

        scnView.scene = scene
        scnView.pointOfView = cam

        remoteWindow.contentView = scnView
        remoteWindow.orderOut(nil)
    }

    func updateRemoteDoor(
        worldFloorPos: NSPoint?,
        frogScaleFactor: CGFloat,
        doorLocalPos: SCNVector3,
        doorYaw: CGFloat,
        appear: CGFloat,
        swing: CGFloat,
        glow: CGFloat,
        time: CGFloat,
        frogWindow: NSWindow
    ) {
        if let wp = worldFloorPos, appear > 0.01 {
            let origin = NSPoint(x: round(wp.x - Self.boxSize / 2.0), y: round(wp.y - Self.groundY))
            if remoteWindow.frame.origin != origin {
                remoteWindow.setFrameOrigin(origin)
            }
            doorRig.rootNode.position = doorLocalPos
            doorRig.rootNode.eulerAngles = SCNVector3(0, doorYaw, 0)
            let s = frogScaleFactor
            doorRig.rootNode.scale = SCNVector3(s, s, s)
            doorRig.update(visible: true, appear: appear, swing: swing, glow: glow, time: time)
            scnView.setNeedsDisplay(scnView.bounds)
            if !remoteWindow.isVisible {
                remoteWindow.order(.below, relativeTo: frogWindow.windowNumber)
            }
        } else {
            doorRig.update(visible: false, appear: 0, swing: 0, glow: 0, time: time)
            if remoteWindow.isVisible {
                remoteWindow.orderOut(nil)
            }
        }
    }

    func hideAll() {
        doorRig.update(visible: false, appear: 0, swing: 0, glow: 0, time: 0)
        if remoteWindow.isVisible {
            remoteWindow.orderOut(nil)
        }
    }
}
