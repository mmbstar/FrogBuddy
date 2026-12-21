import AppKit
import ApplicationServices
import CoreGraphics
import ModelIO
import QuartzCore
import SceneKit
import SceneKit.ModelIO

enum FrogAccessory: String, CaseIterable {
    case ribbon  = "ribbon"
    case sprout  = "sprout"
    case leafHat = "leafhat"
    case crown   = "crown"
    case none    = "none"

    var menuTitle: String {
        switch self {
        case .ribbon:  return "🎀 Pastel Ribbon"
        case .sprout:  return "🌱 Twin Sprout"
        case .leafHat: return "🍀 Lily-Pad Hat"
        case .crown:   return "👑 Pastel Mini Crown"
        case .none:    return "None (Natural Frog)"
        }
    }
}

enum FrogTrick: String, CaseIterable {
    case waveHello   = "waveHello"
    case happySpin   = "happySpin"
    case tippyTaps   = "tippyTaps"
    case stretch     = "stretch"
    case curiousTilt = "curiousTilt"
    case sleepyNap   = "sleepyNap"

    var menuTitle: String {
        switch self {
        case .waveHello:   return "👋 Wave Hello"
        case .happySpin:   return "✨ Happy 360° Spin"
        case .tippyTaps:   return "🐾 Excited Tippy-Taps"
        case .stretch:     return "🧘 Cozy Wiggle"
        case .curiousTilt: return "🤔 Curious Head-Tilt"
        case .sleepyNap:   return "💤 Cozy Nap"
        }
    }

    var duration: Double {
        switch self {
        case .waveHello:   return 1.85
        case .happySpin:   return 1.05
        case .tippyTaps:   return 1.55
        case .stretch:     return 1.75
        case .curiousTilt: return 1.80
        case .sleepyNap:   return 3.60
        }
    }
}

struct LimbPose {
    var rotX: CGFloat = 0
    var rotY: CGFloat = 0
    var rotZ: CGFloat = 0
    var offsetX: CGFloat = 0
    var offsetY: CGFloat = 0
    var offsetZ: CGFloat = 0
}

// MARK: - Non-intercepting Transparent SCNView (Delegates clicks/drags to FrogView)

final class PassthroughSCNView: SCNView {
    override func hitTest(_ point: NSPoint) -> NSView? {
        return nil
    }
}

// MARK: - GPU-Accelerated Frog View (2.5D SceneKit Live 3D + Instant 2D Fallback)

final class FrogView: NSView {
    var use3DMode: Bool = true {
        didSet {
            scnView?.isHidden = !use3DMode
            frogLayer.isHidden = use3DMode
            updateVisuals()
        }
    }
    var frogWidth: CGFloat = 62 { didSet { layoutLayers() } }
    var frogHeight: CGFloat = 50 { didSet { layoutLayers() } }
    var facingRight: Bool = false
    var yawRadians: CGFloat = -0.68      // Smooth 3D turn angle (-0.68 left .. 0 front .. +0.68 right)
    var lookPitchRadians: CGFloat = 0.0  // Subtle 3D head tilt toward cursor
    var hopOffsetY: CGFloat = 0
    var subpixelY: CGFloat = 0
    var fallHeightAboveFloor: CGFloat = 0
    var scaleX: CGFloat = 1.0
    var scaleY: CGFloat = 1.0
    var portalScale: CGFloat = 1.0
    var portalAlpha: CGFloat = 1.0
    var portalFrogOffset = SCNVector3Zero
    var localDoorVisible: Bool = false
    var localDoorPos = SCNVector3(-0.18, -0.26, -0.68)
    var localDoorYaw: CGFloat = 0.26
    var localDoorAppear: CGFloat = 0.0
    var localDoorSwing: CGFloat = 0.0
    var localDoorGlow: CGFloat = 0.0
    var localDoorTime: CGFloat = 0.0
    var tiltRadians: CGFloat = 0.0
    var isDragging: Bool = false
    var isFalling: Bool = false

    // Articulated 3D front-paw poses & matching pastel-clay accessory
    var armLPose = LimbPose()
    var armRPose = LimbPose()
    var accessoryBounceY: CGFloat = 0.0
    var accessoryRoll: CGFloat = 0.0
    var accessoryPitch: CGFloat = 0.0
    var selectedAccessory: FrogAccessory = .ribbon {
        didSet { updateAccessoryVisibility() }
    }

    // Wink state (driven by controller)
    var winkAmount: CGFloat = 0.0
    var farEyeBlink: CGFloat = 0.0

    var onDragStart: ((NSPoint) -> Void)?
    var onDragMove: ((NSPoint) -> Void)?
    var onDragEnd: ((NSPoint) -> Void)?
    var onTap: (() -> Void)?
    var contextMenuProvider: (() -> NSMenu)?

    private var mouseDownScreenPos = NSPoint.zero
    private var didMoveBeyondTap = false

    // 2D GPU layers (kept intact for instant fallback!)
    private let shadowLayer = CAShapeLayer()
    private var lastShadowScale: CGFloat = -1
    private var lastShadowDragging: Bool = false
    private let frogLayer = CALayer()
    private let frontWinkLayer = CALayer()
    private let frontWinkMask = CALayer()
    private let farWinkLayer = CALayer()
    private let farWinkMask = CALayer()

    // Live 2.5D 3D SceneKit articulated rig nodes & pre-baked zero-clip eye wink textures
    private var scnView: PassthroughSCNView?
    private var frog3DPivot: SCNNode?
    private var frog3DRoot: SCNNode?
    private var eyeLeftNode: SCNNode?
    private var eyeRightNode: SCNNode?
    private var armLeftNode: SCNNode?
    private var armRightNode: SCNNode?
    private var accessoryNodes: [FrogAccessory: SCNNode] = [:]
    private let armLeftOrigin  = SCNVector3(0.270, 0.098, 0.258)
    private let armRightOrigin = SCNVector3(-0.270, 0.098, 0.258)
    private let accOrigins: [FrogAccessory: SCNVector3] = [
        .ribbon:  SCNVector3(0.140, 0.942, 0.115),
        .sprout:  SCNVector3(0.000, 0.955, 0.030),
        .leafHat: SCNVector3(0.000, 0.958, 0.015),
        .crown:   SCNVector3(0.000, 0.952, 0.040),
    ]
    private var eyeLeftMat: SCNMaterial?
    private var eyeRightMat: SCNMaterial?
    private var outlineMaterials: [SCNMaterial] = []
    private var localDoorRig: SpatialDoor3DRig?
    private var eyeFramesWink: [NSImage] = []
    private var eyeFramesBlink: [NSImage] = []
    private var lastLeftEyeIdx: Int = -1
    private var lastRightEyeIdx: Int = -1

    // Normalized eye positions for 2D fallback (measured from 324x263 frog.png)
    private let frontEyeU: CGFloat = 0.5015
    private let frontEyeV: CGFloat = 0.6483
    private let frontEyeRU: CGFloat = 0.092
    private let frontEyeRV: CGFloat = 0.128

    private let farEyeU: CGFloat = 0.0503
    private let farEyeV: CGFloat = 0.7901
    private let farEyeRU: CGFloat = 0.036
    private let farEyeRV: CGFloat = 0.104

    override var isFlipped: Bool { false }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        setupLayers()
        setup3DScene()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    func setFrogImage(_ img: NSImage) {
        if let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            frogLayer.contents = cg
        }
    }

    private func loadArticulatedPart(named name: String, texName: String?, isEye: Bool = false) -> (SCNNode, SCNMaterial?)? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "obj", subdirectory: "frog_parts") else {
            return nil
        }
        let asset = MDLAsset(url: url)
        let sc = SCNScene(mdlAsset: asset)
        let tex: NSImage? = texName.flatMap { fn in
            let stem = (fn as NSString).deletingPathExtension
            let ext = (fn as NSString).pathExtension
            guard let turl = Bundle.main.url(forResource: stem, withExtension: ext, subdirectory: "frog_parts") else { return nil }
            return NSImage(contentsOf: turl)
        }

        let container = SCNNode()
        container.name = name
        container.categoryBitMask = 1
        var mainMatRef: SCNMaterial? = nil

        func splitAndStyle(_ node: SCNNode) {
            node.categoryBitMask = 1
            for c in node.childNodes { splitAndStyle(c) }
            guard let geom = node.geometry else { return }
            if geom.materials.count > 1,
               let outIdx = geom.materials.firstIndex(where: { ($0.name ?? "").lowercased().contains("outline") }) {
                let outGeom = SCNGeometry(sources: geom.sources, elements: [geom.elements[outIdx]])
                let outMat = SCNMaterial()
                outMat.name = "FrogWhiteOutlineMat"
                outMat.lightingModel = .constant
                outMat.diffuse.contents = NSColor(calibratedWhite: 1.0, alpha: 1.0)
                outMat.isDoubleSided = true
                outMat.readsFromDepthBuffer = false
                outMat.writesToDepthBuffer = false
                outGeom.materials = [outMat]
                outlineMaterials.append(outMat)
                let outNode = SCNNode(geometry: outGeom)
                outNode.name = "\(name)_Outline"
                outNode.categoryBitMask = 1
                outNode.renderingOrder = -10

                var keptElems: [SCNGeometryElement] = []
                var keptMats: [SCNMaterial] = []
                for i in 0..<geom.elements.count where i != outIdx {
                    keptElems.append(geom.elements[i])
                    keptMats.append(geom.materials[i])
                }
                let mainGeom = SCNGeometry(sources: geom.sources, elements: keptElems)
                mainGeom.materials = keptMats
                node.geometry = mainGeom
                node.renderingOrder = 0
                node.addChildNode(outNode)
            }
            for mat in (node.geometry?.materials ?? []) {
                let mn = (mat.name ?? "").lowercased()
                if mn.contains("outline") { continue }
                node.renderingOrder = 0
                mat.writesToDepthBuffer = true
                mat.readsFromDepthBuffer = true
                mat.lightingModel = .lambert
                if isEye {
                    mat.diffuse.contents = eyeFramesWink[0]
                    mat.emission.contents = eyeFramesWink[0]
                    mat.emission.intensity = 0.42
                    // View-space locked TOP-RIGHT crisp catchlight dot — NEVER drifts to middle at ANY 360° angle!
                    mat.shaderModifiers = [.fragment: """
                        #pragma body
                        vec3 vNorm = normalize(_surface.normal);
                        vec3 topRightDir = normalize(vec3(0.42, 0.46, 0.78));
                        float dDot = dot(vNorm, topRightDir);
                        float dotMask = smoothstep(0.968, 0.980, dDot);
                        float isIris = step(_output.color.g, 0.30);
                        _output.color.rgb = mix(_output.color.rgb, vec3(1.0, 1.0, 1.0), dotMask * isIris * 0.98);
                    """]
                } else if let tex = tex {
                    mat.diffuse.contents = tex
                    mat.diffuse.wrapS = .repeat
                    mat.diffuse.wrapT = .clamp
                    mat.emission.contents = tex
                    mat.emission.intensity = 0.24
                }
                mainMatRef = mat
            }
        }

        splitAndStyle(sc.rootNode)
        for c in sc.rootNode.childNodes { container.addChildNode(c) }
        return (container, mainMatRef)
    }

    private func updateAccessoryVisibility() {
        for (acc, node) in accessoryNodes {
            node.isHidden = (acc != selectedAccessory)
        }
        scnView?.setNeedsDisplay(scnView?.bounds ?? .zero)
    }

    private func setup3DScene() {
        let sv = PassthroughSCNView(frame: bounds, options: [
            SCNView.Option.preferredRenderingAPI.rawValue: SCNRenderingAPI.metal.rawValue
        ])
        sv.wantsLayer = true
        sv.layer?.backgroundColor = NSColor.clear.cgColor
        sv.backgroundColor = .clear
        sv.antialiasingMode = .multisampling4X
        sv.rendersContinuously = false
        sv.autoenablesDefaultLighting = false
        sv.allowsCameraControl = false

        // Pre-bake 9 crisp texture frames (0=open .. 8=closed) for zero-clipping curved 3D winking!
        eyeFramesWink = (0...8).map { make3DEyeTexture(closure: CGFloat($0) / 8.0, drawArc: true) }
        eyeFramesBlink = (0...8).map { make3DEyeTexture(closure: CGFloat($0) / 8.0, drawArc: false) }

        let scene = SCNScene()
        scene.background.contents = NSColor.clear
        scene.lightingEnvironment.contents = SpatialDoor3DRig.makeStudioSilverEnvImage()
        scene.lightingEnvironment.intensity = 1.15

        // Balanced multi-light studio rig: soft top key + eye-angle slash light + evenly matched bottom bounce light!
        let amb = SCNNode()
        amb.light = SCNLight()
        amb.light?.type = .ambient
        amb.light?.color = NSColor(calibratedRed: 0.95, green: 0.97, blue: 0.91, alpha: 1.0)
        amb.light?.intensity = 280
        scene.rootNode.addChildNode(amb)

        let topKey = SCNNode()
        topKey.light = SCNLight()
        topKey.light?.type = .directional
        topKey.light?.color = NSColor(calibratedRed: 1.0, green: 0.99, blue: 0.94, alpha: 1.0)
        topKey.light?.intensity = 340
        topKey.position = SCNVector3(-0.6, 3.2, 1.4)
        topKey.look(at: SCNVector3(0, 0.42, 0))
        scene.rootNode.addChildNode(topKey)

        // Eye-angle grazing slash light
        let eyeSlash = SCNNode()
        eyeSlash.light = SCNLight()
        eyeSlash.light?.type = .directional
        eyeSlash.light?.color = NSColor(calibratedRed: 1.0, green: 0.98, blue: 0.90, alpha: 1.0)
        eyeSlash.light?.intensity = 360
        eyeSlash.position = SCNVector3(-2.4, 1.15, 2.2)
        eyeSlash.look(at: SCNVector3(0, 0.55, 0.25))
        scene.rootNode.addChildNode(eyeSlash)

        // Balanced bottom bounce / under-fill light
        let bottomFill = SCNNode()
        bottomFill.light = SCNLight()
        bottomFill.light?.type = .directional
        bottomFill.light?.color = NSColor(calibratedRed: 0.92, green: 0.96, blue: 1.0, alpha: 1.0)
        bottomFill.light?.intensity = 340
        bottomFill.position = SCNVector3(0.8, -2.6, 1.9)
        bottomFill.look(at: SCNVector3(0, 0.35, 0.05))
        scene.rootNode.addChildNode(bottomFill)

        // Pivot at frog's ground feet (0, 0, 0) for clean squash/stretch, hop & 3D yaw turn
        let root = SCNNode()
        let pivot = SCNNode()

        // Prefer seamless articulated rig (`frog_parts/torso.obj` with implanted hind legs + spherical-socket front paws, eyes, & 4 clay accessories)!
        if let (torso, _) = loadArticulatedPart(named: "torso", texName: "torso_albedo.png"),
           let (el, elMat) = loadArticulatedPart(named: "eye_l", texName: nil, isEye: true),
           let (er, erMat) = loadArticulatedPart(named: "eye_r", texName: nil, isEye: true),
           let (al, _) = loadArticulatedPart(named: "arm_l", texName: "arm_l_albedo.png"),
           let (ar, _) = loadArticulatedPart(named: "arm_r", texName: "arm_r_albedo.png") {

            pivot.addChildNode(torso)

            // Mount eyeballs at exact spherical centers with base ±30° frog yaw
            let elBase = SCNNode()
            elBase.position = SCNVector3(0.362, 0.616, 0.482)
            elBase.eulerAngles = SCNVector3(0, CGFloat(30.0 * .pi / 180.0), 0)
            elBase.addChildNode(el)
            pivot.addChildNode(elBase)

            let erBase = SCNNode()
            erBase.position = SCNVector3(-0.362, 0.616, 0.482)
            erBase.eulerAngles = SCNVector3(0, CGFloat(-30.0 * .pi / 180.0), 0)
            erBase.addChildNode(er)
            pivot.addChildNode(erBase)

            eyeLeftNode = el; eyeRightNode = er
            eyeLeftMat = elMat; eyeRightMat = erMat

            al.position = armLeftOrigin;  pivot.addChildNode(al); armLeftNode = al
            ar.position = armRightOrigin; pivot.addChildNode(ar); armRightNode = ar

            // Load all 4 matching pastel-clay accessories (Ribbon default ON!)
            let accFiles: [(FrogAccessory, String, String)] = [
                (.ribbon,  "acc_ribbon",  "acc_ribbon_albedo.png"),
                (.sprout,  "acc_sprout",  "acc_sprout_albedo.png"),
                (.leafHat, "acc_leafhat", "acc_leafhat_albedo.png"),
                (.crown,   "acc_crown",   "acc_crown_albedo.png"),
            ]
            for (acc, partName, texName) in accFiles {
                if let (node, _) = loadArticulatedPart(named: partName, texName: texName),
                   let origin = accOrigins[acc] {
                    node.position = origin
                    node.isHidden = (acc != selectedAccessory)
                    pivot.addChildNode(node)
                    accessoryNodes[acc] = node
                }
            }
        } else {
            use3DMode = false
            return
        }

        root.addChildNode(pivot)
        scene.rootNode.addChildNode(root)
        frog3DRoot = root
        frog3DPivot = pivot

        // Embedded True 3D Silver-White Spatial Door inside FrogView's own depth buffer for genuine 3D walk-in/walk-out occlusion!
        let doorRig = SpatialDoor3DRig(includeDepthMask: true)
        scene.rootNode.addChildNode(doorRig.rootNode)
        localDoorRig = doorRig

        // Exact matching camera scale (53.67 pt/world-unit at z=0) across expanded 240x240 viewport (groundY = 56pt)!
        let cam = SCNNode()
        cam.camera = SCNCamera()
        cam.camera?.fieldOfView = 30
        cam.camera?.zNear = 0.1
        cam.camera?.zFar = 30
        cam.position = SCNVector3(0, 1.70, 8.344)
        cam.look(at: SCNVector3(0, 0.932, 0))
        scene.rootNode.addChildNode(cam)

        sv.scene = scene
        sv.pointOfView = cam
        sv.isHidden = !use3DMode
        frogLayer.isHidden = use3DMode
        addSubview(sv)
        scnView = sv
        layoutLayers()
    }

    /// Pre-bakes a crisp 256x256 curved-UV eye texture (0 = dewy dark olive eye with ONE sharp focused white dot in upper-left, 1 = closed lid with ⌒ wink)
    private func make3DEyeTexture(closure t: CGFloat, drawArc: Bool) -> NSImage {
        let sz = 256
        let img = NSImage(size: NSSize(width: sz, height: sz))
        img.lockFocus()
        defer { img.unlockFocus() }
        guard let ctx = NSGraphicsContext.current?.cgContext else { return img }
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        let w = CGFloat(sz), h = CGFloat(sz)

        // Rich watery dark-olive iris (single crisp pure-white TOP-RIGHT highlight is view-space locked by fragment shader!)
        let cs = CGColorSpaceCreateDeviceRGB()
        let irisColors = [
            NSColor(calibratedRed: 0.145, green: 0.165, blue: 0.045, alpha: 1.0).cgColor,
            NSColor(calibratedRed: 0.095, green: 0.110, blue: 0.024, alpha: 1.0).cgColor,
            NSColor(calibratedRed: 0.062, green: 0.072, blue: 0.014, alpha: 1.0).cgColor
        ] as CFArray
        if let irisGrad = CGGradient(colorsSpace: cs, colors: irisColors, locations: [0.0, 0.55, 1.0]) {
            ctx.drawRadialGradient(
                irisGrad,
                startCenter: CGPoint(x: w * 0.45, y: h * 0.36),
                startRadius: 0,
                endCenter: CGPoint(x: w * 0.50, y: h * 0.50),
                endRadius: w * 0.54,
                options: [.drawsAfterEndLocation]
            )
        }

        if t > 0.01 {
            // Matching lighter pastel pistachio + warm eye-halo yellow eyelid
            let lidH = h * min(1.0, t)
            ctx.setFillColor(NSColor(calibratedRed: 0.67, green: 0.78, blue: 0.38, alpha: 1.0).cgColor)
            ctx.fill(CGRect(x: 0, y: h - lidH, width: w, height: lidH))

            if drawArc && t > 0.55 {
                let alpha = min(1.0, (t - 0.55) / 0.40)
                let arc = CGMutablePath()
                let cy = h * 0.48
                arc.move(to: CGPoint(x: w * 0.20, y: cy - h * 0.05))
                arc.addQuadCurve(
                    to: CGPoint(x: w * 0.80, y: cy - h * 0.05),
                    control: CGPoint(x: w * 0.50, y: cy + h * 0.16)
                )
                ctx.addPath(arc)
                ctx.setStrokeColor(NSColor(calibratedRed: 0.22, green: 0.28, blue: 0.09, alpha: alpha * 0.92).cgColor)
                ctx.setLineWidth(w * 0.075)
                ctx.setLineCap(.round)
                ctx.strokePath()
            }
        }
        return img
    }

    private func apply3DEyeFrame(mat: SCNMaterial?, closure: CGFloat, isFullBlink: Bool, lastIdx: inout Int) {
        guard let mat, eyeFramesWink.count == 9 else { return }
        let idx = max(0, min(8, Int(round(closure * 8.0))))
        let key = isFullBlink ? (idx + 100) : idx
        guard key != lastIdx else { return }
        lastIdx = key

        let tex = isFullBlink ? eyeFramesBlink[idx] : eyeFramesWink[idx]
        mat.lightingModel = .lambert
        mat.diffuse.contents = tex
        mat.emission.contents = tex
        mat.emission.intensity = (idx > 0) ? 0.34 : 0.42
    }

    private func setupLayers() {
        guard let root = layer else { return }

        shadowLayer.fillColor = NSColor(calibratedWhite: 0.0, alpha: 1.0).cgColor
        root.addSublayer(shadowLayer)

        frogLayer.contentsGravity = .resize
        frogLayer.contentsScale = 2.0
        frogLayer.anchorPoint = CGPoint(x: 0.5, y: 0.0)
        root.addSublayer(frogLayer)

        // Pre-bake feathered sage-green eyelid textures ONCE on startup (0 CPU cost per frame!)
        frontWinkLayer.contents = makeFeatheredEyelidImage(size: 128, withSmileArc: true)
        frontWinkLayer.contentsGravity = .resize
        frontWinkMask.backgroundColor = NSColor.white.cgColor
        frontWinkLayer.mask = frontWinkMask
        frontWinkLayer.isHidden = true
        frogLayer.addSublayer(frontWinkLayer)

        farWinkLayer.contents = makeFeatheredEyelidImage(size: 64, withSmileArc: false)
        farWinkLayer.contentsGravity = .resize
        farWinkMask.backgroundColor = NSColor.white.cgColor
        farWinkLayer.mask = farWinkMask
        farWinkLayer.isHidden = true
        frogLayer.addSublayer(farWinkLayer)

        layoutLayers()
    }

    private func makeFeatheredEyelidImage(size: Int, withSmileArc: Bool) -> CGImage? {
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: size,
            height: size,
            bitsPerComponent: 8,
            bytesPerRow: size * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        let s = CGFloat(size)
        let cx = s * 0.5
        let cy = s * 0.5
        let colors = [
            NSColor(calibratedRed: 0.66, green: 0.76, blue: 0.37, alpha: 1.0).cgColor,
            NSColor(calibratedRed: 0.61, green: 0.72, blue: 0.34, alpha: 0.98).cgColor,
            NSColor(calibratedRed: 0.60, green: 0.71, blue: 0.33, alpha: 0.0).cgColor
        ] as CFArray
        let locs: [CGFloat] = [0.0, 0.72, 1.0]

        if let grad = CGGradient(colorsSpace: cs, colors: colors, locations: locs) {
            ctx.drawRadialGradient(
                grad,
                startCenter: CGPoint(x: cx - s * 0.05, y: cy + s * 0.07),
                startRadius: 0,
                endCenter: CGPoint(x: cx, y: cy),
                endRadius: s * 0.5,
                options: []
            )
        }

        if withSmileArc {
            let rx = s * 0.36
            let ry = s * 0.36
            let creaseY = cy - ry * 0.06
            let arc = CGMutablePath()
            arc.move(to: CGPoint(x: cx - rx * 0.62, y: creaseY - ry * 0.12))
            arc.addQuadCurve(
                to: CGPoint(x: cx + rx * 0.62, y: creaseY - ry * 0.08),
                control: CGPoint(x: cx, y: creaseY + ry * 0.36)
            )
            ctx.addPath(arc)
            ctx.setStrokeColor(NSColor(calibratedRed: 0.24, green: 0.31, blue: 0.11, alpha: 0.90).cgColor)
            ctx.setLineWidth(max(2.0, s * 0.065))
            ctx.setLineCap(.round)
            ctx.strokePath()
        }

        return ctx.makeImage()
    }

    private func layoutLayers() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)

        frogLayer.bounds = CGRect(x: 0, y: 0, width: frogWidth, height: frogHeight)

        let feW = frontEyeRU * frogWidth * 2.64
        let feH = frontEyeRV * frogHeight * 2.56
        frontWinkLayer.frame = CGRect(
            x: frontEyeU * frogWidth - feW * 0.5,
            y: frontEyeV * frogHeight - feH * 0.5,
            width: feW,
            height: feH
        )

        let leW = farEyeRU * frogWidth * 2.64
        let leH = farEyeRV * frogHeight * 2.56
        farWinkLayer.frame = CGRect(
            x: farEyeU * frogWidth - leW * 0.5,
            y: farEyeV * frogHeight - leH * 0.5,
            width: leW,
            height: leH
        )

        CATransaction.commit()
        updateVisuals()
    }

    func updateVisuals() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)

        let cx = bounds.midX
        let groundY: CGFloat = PortalEffectController.groundY

        // Contact shadow (smoothly fades with bounce height & portal walk-in instead of harshly popping on/off!)
        let effectiveLift = isFalling ? fallHeightAboveFloor : hopOffsetY
        let insideFade = max(0.0, min(1.0, (portalFrogOffset.z + 0.62) / 0.35))
        let portalVisibility = max(0.0, min(1.0, (portalScale - 0.55) / 0.45)) * portalAlpha * insideFade
        let shadowProximity = (isDragging ? 0.40 : max(0.0, 1.0 - effectiveLift / 34.0)) * portalVisibility
        if shadowProximity <= 0.02 {
            shadowLayer.isHidden = true
        } else {
            shadowLayer.isHidden = false
            let shadowScale = isDragging ? 0.55 : (0.52 + 0.48 * shadowProximity)
            if abs(shadowScale - lastShadowScale) > 0.006 || isDragging != lastShadowDragging || abs(portalFrogOffset.x) > 0.005 {
                lastShadowScale = shadowScale
                lastShadowDragging = isDragging
                let shadowAlpha: Float = isDragging ? 0.16 : Float(0.40 * shadowProximity * shadowProximity)
                let shadowW = frogWidth * 0.66 * shadowScale
                let shadowH = max(4.0, frogHeight * 0.14 * shadowScale)
                let shadowShiftX = portalFrogOffset.x * 53.67
                let shadowRect = CGRect(
                    x: cx + shadowShiftX - shadowW / 2.0,
                    y: groundY - shadowH * 0.35,
                    width: shadowW,
                    height: shadowH
                )
                shadowLayer.opacity = shadowAlpha
                shadowLayer.path = CGPath(ellipseIn: shadowRect, transform: nil)
            }
        }

        // Always keep SceneKit view visible when either 3D frog OR the 3D Silver-White Door is active
        // (so 2D Classic Frog also gets the full 3D Silver-White Door during Spatial Portal travel!)
        let ps = max(0.001, portalScale)
        if let sv = scnView, let root = frog3DRoot, let pivot = frog3DPivot {
            sv.isHidden = !(use3DMode || localDoorVisible)
            root.isHidden = !use3DMode

            if use3DMode {
                let baseScale = (frogWidth / 62.0) * 0.90 * ps
                // Map 2D hopOffsetY + subpixelY (pts) into 3D world units (~53.67 pt per world unit) for true Retina sub-pixel smoothness!
                let hopWorld = (hopOffsetY + subpixelY + (isDragging ? 5.0 : 0.0)) / 53.67
                root.position = SCNVector3(
                    portalFrogOffset.x,
                    -0.26 + hopWorld + portalFrogOffset.y,
                    portalFrogOffset.z
                )
                root.scale = SCNVector3(baseScale * scaleX, baseScale * scaleY, baseScale * scaleX)
                pivot.eulerAngles = SCNVector3(lookPitchRadians, yawRadians, tiltRadians)
                root.opacity = portalAlpha

                // Enable depth-buffer reading on FrogWhiteOutlineMat ONLY while stepping through the 3D doorway
                // so the 3D doorway depth-mask (order -25) cleanly occludes the frog's outline as she walks inside!
                for om in outlineMaterials {
                    if om.readsFromDepthBuffer != localDoorVisible {
                        om.readsFromDepthBuffer = localDoorVisible
                    }
                }

                // Apply live articulated 3D front-paw poses (implanted hind legs stay seamlessly fused!)
                if let al = armLeftNode {
                    al.position = SCNVector3(armLeftOrigin.x + armLPose.offsetX, armLeftOrigin.y + armLPose.offsetY, armLeftOrigin.z + armLPose.offsetZ)
                    al.eulerAngles = SCNVector3(armLPose.rotX, armLPose.rotY, armLPose.rotZ)
                }
                if let ar = armRightNode {
                    ar.position = SCNVector3(armRightOrigin.x + armRPose.offsetX, armRightOrigin.y + armRPose.offsetY, armRightOrigin.z + armRPose.offsetZ)
                    ar.eulerAngles = SCNVector3(armRPose.rotX, armRPose.rotY, armRPose.rotZ)
                }

                // Apply secondary spring bounce & flutter to active accessory (Ribbon / Sprout / Lily-Pad Hat / Crown!)
                if let accNode = accessoryNodes[selectedAccessory], let basePos = accOrigins[selectedAccessory] {
                    accNode.position = SCNVector3(basePos.x, basePos.y + accessoryBounceY, basePos.z)
                    accNode.eulerAngles = SCNVector3(accessoryPitch, 0, accessoryRoll)
                }

                // Smooth zero-clipping 3D texture wink (near eye winks with ⌒ smile; both close on double-blink!)
                let isBlink = farEyeBlink > 0.02
                let leftEyeClose: CGFloat
                let rightEyeClose: CGFloat
                if isBlink {
                    leftEyeClose = winkAmount
                    rightEyeClose = farEyeBlink
                } else if yawRadians <= 0 {
                    leftEyeClose = winkAmount
                    rightEyeClose = 0
                } else {
                    leftEyeClose = 0
                    rightEyeClose = winkAmount
                }

                // Keep eyeballs steady & pure (view-space shader locks highlight strictly to TOP-RIGHT!)
                eyeLeftNode?.eulerAngles = SCNVector3Zero
                eyeRightNode?.eulerAngles = SCNVector3Zero

                apply3DEyeFrame(mat: eyeLeftMat, closure: leftEyeClose, isFullBlink: isBlink, lastIdx: &lastLeftEyeIdx)
                apply3DEyeFrame(mat: eyeRightMat, closure: rightEyeClose, isFullBlink: isBlink, lastIdx: &lastRightEyeIdx)
            }

            if let doorRig = localDoorRig {
                let dScale = frogWidth / 62.0
                doorRig.rootNode.position = localDoorPos
                doorRig.rootNode.eulerAngles = SCNVector3(0, localDoorYaw, 0)
                doorRig.rootNode.scale = SCNVector3(dScale, dScale, dScale)
                doorRig.update(
                    visible: localDoorVisible,
                    appear: localDoorAppear,
                    swing: localDoorSwing,
                    glow: localDoorGlow,
                    time: localDoorTime
                )
            }
            sv.alphaValue = 1.0
            if !sv.isHidden {
                sv.setNeedsDisplay(sv.bounds)
            }
        }

        if !use3DMode {
            // GPU transform for 2D classic frog layer (also supports smooth walk-in/out through the 3D Silver-White Door!)
            let liftY = groundY + hopOffsetY + subpixelY + (isDragging ? 5.0 : 0.0)
            let shiftX = portalFrogOffset.x * 53.67
            let depthScale = max(0.35, 1.0 + portalFrogOffset.z * 0.24)
            frogLayer.position = CGPoint(x: cx + shiftX, y: liftY)
            let flip: CGFloat = facingRight ? -1.0 : 1.0
            var t = CATransform3DIdentity
            t = CATransform3DRotate(t, tiltRadians, 0, 0, 1)
            t = CATransform3DScale(t, flip * scaleX * ps * depthScale, scaleY * ps * depthScale, 1.0)
            frogLayer.transform = t
            frogLayer.opacity = Float(portalAlpha)

            // GPU mask sweep for 2D wink / blink
            if winkAmount > 0.02 {
                frontWinkLayer.isHidden = false
                let h = frontWinkLayer.bounds.height
                let sweep = h * min(1.0, winkAmount * 1.05)
                frontWinkMask.frame = CGRect(x: 0, y: h - sweep, width: frontWinkLayer.bounds.width, height: sweep)
            } else {
                frontWinkLayer.isHidden = true
            }

            if farEyeBlink > 0.02 {
                farWinkLayer.isHidden = false
                let h = farWinkLayer.bounds.height
                let sweep = h * min(1.0, farEyeBlink * 1.05)
                farWinkMask.frame = CGRect(x: 0, y: h - sweep, width: farWinkLayer.bounds.width, height: sweep)
            } else {
                farWinkLayer.isHidden = true
            }
        }

        CATransaction.commit()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        if isDragging { return self }
        if localDoorVisible || portalScale < 0.85 || portalAlpha < 0.85 { return nil }
        // Only capture clicks directly on the visible frog body oval (never transparent padding or text box below!)
        let cx = bounds.midX
        let groundY: CGFloat = PortalEffectController.groundY
        let cy = groundY + hopOffsetY + frogHeight * 0.48
        let rx = max(12.0, frogWidth * 0.44)
        let ry = max(12.0, frogHeight * 0.48)
        let nx = (point.x - cx) / rx
        let ny = (point.y - cy) / ry
        if point.y >= groundY + 2.0 && (nx * nx + ny * ny <= 1.0) {
            return self
        }
        return nil
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownScreenPos = NSEvent.mouseLocation
        didMoveBeyondTap = false
        isDragging = true
        onDragStart?(mouseDownScreenPos)
        updateVisuals()
    }

    override func mouseDragged(with event: NSEvent) {
        guard isDragging else { return }
        let cur = NSEvent.mouseLocation
        if hypot(cur.x - mouseDownScreenPos.x, cur.y - mouseDownScreenPos.y) > 4.0 {
            didMoveBeyondTap = true
        }
        if didMoveBeyondTap {
            onDragMove?(cur)
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard isDragging else { return }
        isDragging = false
        if didMoveBeyondTap {
            onDragEnd?(NSEvent.mouseLocation)
        } else {
            onTap?()
        }
        updateVisuals()
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        return contextMenuProvider?()
    }
}

// MARK: - Borderless Floating Window

final class FrogWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

// MARK: - Detected Horizontal Ledges & Vertical Boundaries

enum LedgeKind: Equatable {
    case textBox
    case textBubble
    case uiNode
}

struct Ledge: Equatable {
    let kind: LedgeKind
    let rect: NSRect           // Full card/bubble bounds in AppKit coordinates (bottom-left origin)
    let walkableMinX: CGFloat  // Left vertical boundary limit (clamped against walls)
    let walkableMaxX: CGFloat  // Right vertical boundary limit (clamped against walls)
    let topY: CGFloat          // Exact horizontal bar Y where frog's feet rest

    var label: String {
        switch kind {
        case .textBox: return "Text Box"
        case .textBubble: return "Text Bubble"
        case .uiNode: return "Text Line"
        }
    }
}

struct WindowGeometrySnapshot {
    let windowRect: NSRect
    let ledges: [Ledge]
    let verticalWalls: [CGFloat]
    let isLiveAX: Bool
}

// MARK: - Antigravity Full-Window Ledge & Vertical-Boundary Scanner

final class AntigravityLedgeScanner {
    private var enabledManualAXForPid: pid_t = 0

    // Cached AXUIElements for O(1) ultra-fast geometry updates (~0.5 ms vs full tree walk!)
    private var cachedPid: pid_t = 0
    private var cachedTextBoxEl: AXUIElement?
    private var cachedTextAreaEl: AXUIElement?
    private var cachedBubbleEls: [AXUIElement] = []
    private var cachedNodeEls: [AXUIElement] = []
    private var cachedWalls: [CGFloat] = []
    private var lastFullScanTime: TimeInterval = 0
    private var lastWindowSize: CGSize = .zero

    func hasAccessibilityPermission() -> Bool {
        return AXIsProcessTrusted()
    }

    func promptAccessibilityPermission() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
    }

    /// Fast O(1) geometry refresh of already-discovered elements (~0.5ms), falling back to a full
    /// tree scan only every 2.0s or when forced (drag start/end, window resized, or cache empty).
    /// Note: `primaryHeight` MUST be captured on the main thread (AppKit `NSScreen`) and passed in.
    func scan(agPid: pid_t, agWindowRect: NSRect, primaryHeight: CGFloat, frogHalfWidth: CGFloat, forceFullScan: Bool = false) -> WindowGeometrySnapshot {
        guard AXIsProcessTrusted() else {
            clearCache()
            return makeFallbackSnapshot(agWindowRect: agWindowRect, frogHalfWidth: frogHalfWidth)
        }

        let now = ProcessInfo.processInfo.systemUptime
        let sizeChanged = abs(agWindowRect.width - lastWindowSize.width) > 2 || abs(agWindowRect.height - lastWindowSize.height) > 2
        let needsFull = forceFullScan
            || (cachedPid != agPid)
            || sizeChanged
            || (cachedTextBoxEl == nil && cachedTextAreaEl == nil)
            || (now - lastFullScanTime >= 2.0)

        if !needsFull {
            if let fast = fastRefresh(agWindowRect: agWindowRect, primaryHeight: primaryHeight, frogHalfWidth: frogHalfWidth) {
                return fast
            }
        }

        return fullScan(agPid: agPid, agWindowRect: agWindowRect, primaryHeight: primaryHeight, frogHalfWidth: frogHalfWidth, now: now)
    }

    private func clearCache() {
        cachedPid = 0
        cachedTextBoxEl = nil
        cachedTextAreaEl = nil
        cachedBubbleEls = []
        cachedNodeEls = []
        cachedWalls = []
    }

    private func fastRefresh(agWindowRect: NSRect, primaryHeight: CGFloat, frogHalfWidth: CGFloat) -> WindowGeometrySnapshot? {
        let visibleTopY = agWindowRect.maxY - 52.0
        let visibleBottomY = agWindowRect.minY + 4.0
        let inset = min(14.0, max(8.0, frogHalfWidth * 0.35))

        var textBoxCard: NSRect?
        if let tbEl = cachedTextBoxEl,
           let r = copyAXRectAppKit(tbEl, primaryHeight: primaryHeight),
           r.width >= 120, r.height >= 36, r.intersects(agWindowRect), r.maxY <= visibleTopY {
            textBoxCard = r
        } else if let taEl = cachedTextAreaEl,
                  let r = copyAXRectAppKit(taEl, primaryHeight: primaryHeight),
                  r.width >= 120, r.height >= 16, r.intersects(agWindowRect), r.maxY <= visibleTopY {
            textBoxCard = NSRect(
                x: r.minX - 6,
                y: max(agWindowRect.minY + 12, r.minY - 40),
                width: r.width + 12,
                height: r.height + 45
            )
        } else {
            return nil // Element disappeared -> trigger full scan
        }

        var ledges: [Ledge] = []
        let walls = cachedWalls.isEmpty ? [agWindowRect.minX + 6, agWindowRect.maxX - 6] : cachedWalls

        if let tb = textBoxCard {
            let (wMin, wMax) = clampToVerticalWalls(rect: tb, walls: walls, inset: inset, windowRect: agWindowRect)
            ledges.append(Ledge(kind: .textBox, rect: tb, walkableMinX: wMin, walkableMaxX: wMax, topY: tb.maxY))
        }

        var uniqueBubbles: [NSRect] = []
        for bEl in cachedBubbleEls {
            guard let b = copyAXRectAppKit(bEl, primaryHeight: primaryHeight),
                  b.height >= 20, b.width >= 32,
                  b.maxY <= visibleTopY, b.maxY >= visibleBottomY + 20 else { continue }
            if let tb = textBoxCard, b.maxY <= tb.maxY + 28 { continue }
            let isDup = uniqueBubbles.contains { abs($0.minX - b.minX) < 12 && abs($0.maxY - b.maxY) < 12 }
            if !isDup { uniqueBubbles.append(b) }
        }

        for b in uniqueBubbles {
            let bInset = min(inset, max(4.0, b.width * 0.14))
            let (wMin, wMax) = clampToVerticalWalls(rect: b, walls: walls, inset: bInset, windowRect: agWindowRect)
            if wMax - wMin >= 2 {
                ledges.append(Ledge(kind: .textBubble, rect: b, walkableMinX: wMin, walkableMaxX: wMax, topY: b.maxY))
            }
        }

        // Fast O(1) refresh for discovered real word-bearing text lines, headings, & sidebar items
        var uniqueNodes: [NSRect] = []
        for nEl in cachedNodeEls {
            guard let r = copyAXRectAppKit(nEl, primaryHeight: primaryHeight),
                  r.width >= 64, r.width <= agWindowRect.width * 0.84,
                  r.height >= 12, r.height <= 260,
                  r.minX >= agWindowRect.minX + 6, r.maxX <= agWindowRect.maxX - 6,
                  r.maxY <= visibleTopY - 8, r.maxY >= visibleBottomY + 42 else { continue }
            if let tb = textBoxCard, abs(r.maxY - tb.maxY) < 24 && abs(r.midX - tb.midX) < 120 { continue }
            if uniqueBubbles.contains(where: { abs($0.maxY - r.maxY) < 20 && abs($0.midX - r.midX) < 90 }) { continue }
            if uniqueNodes.contains(where: { abs($0.maxY - r.maxY) < 30 && abs($0.midX - r.midX) < 95 }) { continue }
            uniqueNodes.append(r)
        }
        for n in uniqueNodes {
            let nInset = min(inset, max(4.0, n.width * 0.12))
            let (wMin, wMax) = clampToVerticalWalls(rect: n, walls: walls, inset: nInset, windowRect: agWindowRect)
            if wMax - wMin >= 10 {
                ledges.append(Ledge(kind: .uiNode, rect: n, walkableMinX: wMin, walkableMaxX: wMax, topY: n.maxY))
            }
        }

        return WindowGeometrySnapshot(
            windowRect: agWindowRect,
            ledges: ledges,
            verticalWalls: walls,
            isLiveAX: true
        )
    }

    private func fullScan(agPid: pid_t, agWindowRect: NSRect, primaryHeight: CGFloat, frogHalfWidth: CGFloat, now: TimeInterval) -> WindowGeometrySnapshot {
        let appEl = AXUIElementCreateApplication(agPid)
        if enabledManualAXForPid != agPid {
            AXUIElementSetAttributeValue(appEl, "AXManualAccessibility" as CFString, kCFBooleanTrue)
            enabledManualAXForPid = agPid
        }

        let winEl = copyAXElement(appEl, attr: kAXFocusedWindowAttribute as CFString)
            ?? copyAXElement(appEl, attr: kAXMainWindowAttribute as CFString)
            ?? copyFirstAXWindow(appEl)

        guard let rootWin = winEl else {
            return makeFallbackSnapshot(agWindowRect: agWindowRect, frogHalfWidth: frogHalfWidth)
        }

        var queue: [AXUIElement] = [rootWin]
        var head = 0
        let maxNodes = 3500

        var textAreaCandidate: (el: AXUIElement, rect: NSRect)?
        var bubbleItems: [(el: AXUIElement, rect: NSRect)] = []
        var nodeCandidates: [(el: AXUIElement, rect: NSRect)] = []
        let verticalWalls: [CGFloat] = [agWindowRect.minX + 6, agWindowRect.maxX - 6]

        let visibleTopY = agWindowRect.maxY - 52.0
        let visibleBottomY = agWindowRect.minY + 4.0

        while head < queue.count && head < maxNodes {
            let el = queue[head]
            head += 1

            let role = copyAXString(el, attr: kAXRoleAttribute as CFString) ?? ""

            if role == "AXImage" || role == "AXMenuBar" || role == "AXScrollBar" || role == "AXButton" {
                continue
            }

            // Detect real word-bearing text lines / paragraphs / headings / sidebar titles so the frog lands on actual WORDS!
            if role == "AXStaticText" || role == "AXHeading" || role == "AXLink" || role == "AXRow" || role == "AXOutlineRow" {
                if nodeCandidates.count < 120 {
                    let rawText = (copyAXString(el, attr: kAXValueAttribute as CFString)
                        ?? copyAXString(el, attr: kAXTitleAttribute as CFString)
                        ?? copyAXString(el, attr: kAXDescriptionAttribute as CFString)
                        ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    let hasRealWords = rawText.count >= 4 || role == "AXHeading" || role == "AXRow" || role == "AXOutlineRow"
                    if hasRealWords,
                       let r = copyAXRectAppKit(el, primaryHeight: primaryHeight),
                       r.width >= 68, r.width <= agWindowRect.width * 0.82,
                       r.height >= 12, r.height <= 220,
                       r.minX >= agWindowRect.minX + 8, r.maxX <= agWindowRect.maxX - 8,
                       r.maxY <= visibleTopY - 10, r.maxY >= visibleBottomY + 46 {
                        nodeCandidates.append((el, r))
                    }
                }
                if role == "AXStaticText" { continue }
            }

            if role == (kAXTextAreaRole as String) {
                if let r = copyAXRectAppKit(el, primaryHeight: primaryHeight),
                   r.width >= 140, r.height >= 16, r.height <= agWindowRect.height * 0.72,
                   r.intersects(agWindowRect), r.maxY <= visibleTopY {
                    if textAreaCandidate == nil || r.width > textAreaCandidate!.rect.width {
                        textAreaCandidate = (el, r)
                    }
                }
                continue
            }

            if role == (kAXGroupRole as String) {
                let classes = copyAXStringArray(el, attr: "AXDOMClassList" as CFString)
                if classes.contains("agy-user-bubble-frame") {
                    if let r = copyAXRectAppKit(el, primaryHeight: primaryHeight),
                       r.height >= 20, r.width >= 32,
                       r.maxY <= visibleTopY, r.maxY >= visibleBottomY + 20 {
                        bubbleItems.append((el, r))
                    }
                    // No need to descend inside a user bubble!
                    continue
                }
            }

            if let kids = copyAXChildren(el) {
                for c in kids {
                    if queue.count < maxNodes + 500 {
                        queue.append(c)
                    }
                }
            }
        }

        // Build primary Text Box card by walking up to 8 ancestors from AXTextArea
        var textBoxEl: AXUIElement?
        var textBoxCard: NSRect?
        if let ta = textAreaCandidate {
            var cur: AXUIElement? = ta.el
            for _ in 0..<8 {
                guard let parent = cur.flatMap({ copyAXElement($0, attr: kAXParentAttribute as CFString) }) else { break }
                cur = parent
                if let pr = copyAXRectAppKit(parent, primaryHeight: primaryHeight) {
                    let extraW = pr.width - ta.rect.width
                    let extraH = pr.height - ta.rect.height
                    if extraW >= 0 && extraW <= 90 && extraH >= 16 && extraH <= 240 && pr.width <= agWindowRect.width - 12 && pr.height < agWindowRect.height * 0.75 {
                        textBoxEl = parent
                        textBoxCard = pr
                    }
                }
            }
            if textBoxCard == nil {
                textBoxCard = NSRect(
                    x: ta.rect.minX - 6,
                    y: max(agWindowRect.minY + 12, ta.rect.minY - 40),
                    width: ta.rect.width + 12,
                    height: ta.rect.height + 45
                )
            }
        }

        let cleanWalls = deduplicateCoords(verticalWalls, tolerance: 4.0)

        // Update O(1) element cache
        cachedPid = agPid
        cachedTextBoxEl = textBoxEl
        cachedTextAreaEl = textAreaCandidate?.el
        cachedBubbleEls = bubbleItems.map { $0.el }
        cachedWalls = cleanWalls
        lastFullScanTime = now
        lastWindowSize = agWindowRect.size

        var ledges: [Ledge] = []
        let inset = min(14.0, max(8.0, frogHalfWidth * 0.35))

        if let tb = textBoxCard {
            let (wMin, wMax) = clampToVerticalWalls(rect: tb, walls: cleanWalls, inset: inset, windowRect: agWindowRect)
            ledges.append(Ledge(kind: .textBox, rect: tb, walkableMinX: wMin, walkableMaxX: wMax, topY: tb.maxY))
        }

        var uniqueBubbles: [NSRect] = []
        for item in bubbleItems {
            let b = item.rect
            if let tb = textBoxCard, b.maxY <= tb.maxY + 28 { continue }
            let isDup = uniqueBubbles.contains { abs($0.minX - b.minX) < 12 && abs($0.maxY - b.maxY) < 12 }
            if !isDup { uniqueBubbles.append(b) }
        }

        for b in uniqueBubbles {
            let bInset = min(inset, max(4.0, b.width * 0.14))
            let (wMin, wMax) = clampToVerticalWalls(rect: b, walls: cleanWalls, inset: bInset, windowRect: agWindowRect)
            if wMax - wMin >= 2 {
                ledges.append(Ledge(kind: .textBubble, rect: b, walkableMinX: wMin, walkableMaxX: wMax, topY: b.maxY))
            }
        }

        // Select up to 24 spatially diverse word-bearing text lines, headings, & sidebar items across Antigravity!
        var selectedNodeItems: [(el: AXUIElement, rect: NSRect)] = []
        for item in nodeCandidates {
            let r = item.rect
            if let tb = textBoxCard, abs(r.maxY - tb.maxY) < 24 && abs(r.midX - tb.midX) < 120 { continue }
            if uniqueBubbles.contains(where: { abs($0.maxY - r.maxY) < 20 && abs($0.midX - r.midX) < 90 }) { continue }
            if selectedNodeItems.contains(where: { abs($0.rect.maxY - r.maxY) < 30 && abs($0.rect.midX - r.midX) < 95 }) { continue }
            selectedNodeItems.append(item)
            if selectedNodeItems.count >= 24 { break }
        }
        cachedNodeEls = selectedNodeItems.map { $0.el }

        for item in selectedNodeItems {
            let n = item.rect
            let nInset = min(inset, max(4.0, n.width * 0.12))
            let (wMin, wMax) = clampToVerticalWalls(rect: n, walls: cleanWalls, inset: nInset, windowRect: agWindowRect)
            if wMax - wMin >= 10 {
                ledges.append(Ledge(kind: .uiNode, rect: n, walkableMinX: wMin, walkableMaxX: wMax, topY: n.maxY))
            }
        }

        if ledges.isEmpty {
            return makeFallbackSnapshot(agWindowRect: agWindowRect, frogHalfWidth: frogHalfWidth)
        }

        return WindowGeometrySnapshot(
            windowRect: agWindowRect,
            ledges: ledges,
            verticalWalls: cleanWalls,
            isLiveAX: true
        )
    }

    private func clampToVerticalWalls(rect: NSRect, walls: [CGFloat], inset: CGFloat, windowRect: NSRect) -> (CGFloat, CGFloat) {
        // Horizontal bar runs from rect.minX to rect.maxX (its own left/right vertical borders),
        // clipped further if any outer window edge or interior vertical boundary cuts inside it.
        var minX = max(windowRect.minX + 8, rect.minX)
        var maxX = min(windowRect.maxX - 8, rect.maxX)

        // Check if any vertical divider slices near the ends (leaving the main walkable interior unobstructed)
        let midX = (minX + maxX) * 0.5
        for w in walls {
            if w > minX + 4 && w < midX - 60 {
                // Ignore walls outside the card; only clamp if a tall divider genuinely clips inside the card's left edge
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

    private func deduplicateCoords(_ coords: [CGFloat], tolerance: CGFloat) -> [CGFloat] {
        let sorted = coords.sorted()
        var out: [CGFloat] = []
        for c in sorted {
            if let last = out.last, abs(c - last) <= tolerance { continue }
            out.append(c)
        }
        return out
    }

    private func makeFallbackSnapshot(agWindowRect: NSRect, frogHalfWidth: CGFloat) -> WindowGeometrySnapshot {
        // Fallback when Accessibility hasn't been enabled yet: anchor strictly to text-bearing regions (text box, chat column, sidebar titles)
        let w = min(640.0, max(240.0, agWindowRect.width * 0.44))
        let cx = agWindowRect.minX + agWindowRect.width * 0.43
        let rect = NSRect(x: cx - w / 2.0, y: agWindowRect.minY + 26.0, width: w, height: 92.0)
        let inset = min(14.0, max(8.0, frogHalfWidth * 0.35))
        let textBoxLedge = Ledge(
            kind: .textBox,
            rect: rect,
            walkableMinX: rect.minX + inset,
            walkableMaxX: rect.maxX - inset,
            topY: rect.maxY
        )

        let chatLeft = agWindowRect.minX + agWindowRect.width * 0.22
        let chatW = min(460.0, agWindowRect.width * 0.34)
        let sideW = min(180.0, agWindowRect.width * 0.14)
        let fallbackTextRegions = [
            NSRect(x: chatLeft + 40, y: agWindowRect.minY + agWindowRect.height * 0.44, width: chatW, height: 34.0),
            NSRect(x: chatLeft + 90, y: agWindowRect.minY + agWindowRect.height * 0.64, width: chatW * 0.85, height: 38.0),
            NSRect(x: chatLeft,      y: agWindowRect.minY + agWindowRect.height * 0.78, width: chatW * 0.90, height: 30.0),
            NSRect(x: agWindowRect.minX + 20, y: agWindowRect.minY + agWindowRect.height * 0.62, width: sideW, height: 24.0),
            NSRect(x: agWindowRect.minX + 20, y: agWindowRect.minY + agWindowRect.height * 0.32, width: sideW, height: 24.0),
        ].map { r in
            Ledge(kind: .uiNode, rect: r, walkableMinX: r.minX + inset, walkableMaxX: max(r.minX + inset, r.maxX - inset), topY: r.maxY)
        }

        return WindowGeometrySnapshot(
            windowRect: agWindowRect,
            ledges: [textBoxLedge] + fallbackTextRegions,
            verticalWalls: [agWindowRect.minX + 6, agWindowRect.maxX - 6],
            isLiveAX: false
        )
    }

    private func copyFirstAXWindow(_ appEl: AXUIElement) -> AXUIElement? {
        var val: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appEl, kAXWindowsAttribute as CFString, &val) == .success,
              let arr = val as? [AXUIElement] else { return nil }
        return arr.first
    }

    private func copyAXElement(_ el: AXUIElement, attr: CFString) -> AXUIElement? {
        var val: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, attr, &val) == .success, let v = val else { return nil }
        guard CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return unsafeBitCast(v, to: AXUIElement.self)
    }

    private func copyAXString(_ el: AXUIElement, attr: CFString) -> String? {
        var val: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, attr, &val) == .success, let s = val as? String else { return nil }
        return s
    }

    private func copyAXStringArray(_ el: AXUIElement, attr: CFString) -> [String] {
        var val: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, attr, &val) == .success, let arr = val as? [String] else { return [] }
        return arr
    }

    private func copyAXChildren(_ el: AXUIElement) -> [AXUIElement]? {
        var val: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString, &val) == .success,
              let arr = val as? [AXUIElement] else { return nil }
        return arr
    }

    private func copyAXRectAppKit(_ el: AXUIElement, primaryHeight: CGFloat) -> NSRect? {
        var posVal: CFTypeRef?
        var sizeVal: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXPositionAttribute as CFString, &posVal) == .success,
              AXUIElementCopyAttributeValue(el, kAXSizeAttribute as CFString, &sizeVal) == .success,
              let pv = posVal, let sv = sizeVal,
              CFGetTypeID(pv) == AXValueGetTypeID(),
              CFGetTypeID(sv) == AXValueGetTypeID() else {
            return nil
        }
        var pt = CGPoint.zero
        var sz = CGSize.zero
        guard AXValueGetValue(unsafeBitCast(pv, to: AXValue.self), .cgPoint, &pt),
              AXValueGetValue(unsafeBitCast(sv, to: AXValue.self), .cgSize, &sz) else {
            return nil
        }
        let appKitY = primaryHeight - (pt.y + sz.height)
        return NSRect(x: pt.x, y: appKitY, width: sz.width, height: sz.height)
    }
}

// MARK: - Main App Controller

final class FrogBuddyApp: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var window: FrogWindow!
    private var frogView: FrogView!
    private var statusItem: NSStatusItem!
    private let statusMenu = NSMenu()
    private var timer: Timer?
    private let scanner = AntigravityLedgeScanner()
    private let portalFX = PortalEffectController()

    // Persistent preferences
    private let defaults = UserDefaults.standard
    private let kFrogSize = "FrogBuddy.size"
    private let kOnlyAntigravity = "FrogBuddy.onlyAntigravity"
    private let kPaused = "FrogBuddy.paused"
    private let kDetectRadius = "FrogBuddy.detectRadius"
    private let kUse3DMode = "FrogBuddy.use3DMode"
    private let kAccessory = "FrogBuddy.accessory"
    private let kAutoRoam = "FrogBuddy.autoRoam"
    private let kAutoTricks = "FrogBuddy.autoTricks"
    private let kAutoPortal = "FrogBuddy.autoPortal"

    private let settingsModel = FrogSettingsModel()
    private var studioController: FrogStudioWindowController!

    private var frogSize: CGFloat = 62.0
    private var onlyOverAntigravity: Bool = true
    private var isPaused: Bool = false
    private var detectRadius: CGFloat = 150.0  // Cozy default wake radius around the frog
    private var use3DMode: Bool = true         // 2.5D 3D Frog active by default, 2D Classic kept 1 click away!
    private var selectedAccessory: FrogAccessory = .ribbon
    private var autoRoamEnabled: Bool = true
    private var autoTricksEnabled: Bool = true
    private var autoPortalEnabled: Bool = true
    private var smoothYaw: CGFloat = -0.68     // Smooth 3D facing angle
    private var smoothPitch: CGFloat = 0.0

    // Traveling Frog Pure-3D Silver-White Door state (3D door opens -> frog walks inside -> emerges from exit 3D door!)
    private var isPortalTraveling: Bool = false
    private var portalElapsed: Double = 0.0
    private let portalDuration: Double = 2.65
    private var portalEntryFloorPos = NSPoint.zero
    private var portalExitFloorPos = NSPoint.zero
    private var portalDestLedge: Ledge? = nil
    private var portalDestX: CGFloat = 0
    private var portalHasWarped: Bool = false
    private var portalStartYaw: CGFloat = -0.68
    private var portalArrivalWinked: Bool = false
    private var recentPortalTargets: [NSPoint] = []
    private let doorOffsetPos = SCNVector3(-0.18, -0.26, -0.68)
    private let doorAngleYaw: CGFloat = 0.36

    // Autonomous roaming state (stroll, mini-hop patrol, & curious pauses along current ledge)
    private var autoWalkTargetX: CGFloat? = nil
    private var autoWalkSpeed: CGFloat = 92.0
    private var autoWalkHopMode: Bool = false
    private var nextAutoActionAt: Double = 2.6
    private var nextAutoHopAt: Double = 0.0
    private var lastMousePos = NSPoint.zero
    private var lastMouseMoveAt: Double = -10.0

    // Live articulated front-paw smoothing & expressive animation trick state
    private var activeTrick: FrogTrick? = nil
    private var trickElapsed: Double = 0.0
    private var nextIdleTrickAt: Double = 14.0
    private var tapCycleIndex: Int = 0
    private var curArmL = LimbPose()
    private var curArmR = LimbPose()
    private var accBouncePos: CGFloat = 0.0
    private var accBounceVel: CGFloat = 0.0

    // Live physics state
    private var frogWorldX: CGFloat = 620
    private var frogWorldY: CGFloat = 180
    private var velocityX: CGFloat = 0
    private var hasInitializedPos: Bool = false

    // Gravity drop & height-adaptive silky mochi bounce physics (low drop -> 1 bounce, high drop -> 2 bounces!)
    private var isFalling: Bool = false
    private var fallVelY: CGFloat = 0
    private var remainingBounces: Int = 0
    private var nextBounceVelY: CGFloat = 0
    private var fallTargetLedge: Ledge?
    private var landingSquash: CGFloat = 0
    // Smooth contact-cushion dwell + damped jelly spring (eliminates 1-frame squash flash & sharp snaps!)
    private var hasBouncedYet: Bool = false
    private var bounceContactTimer: TimeInterval = 0
    private var bounceContactDuration: TimeInterval = 0.065
    private var pendingLaunchVelY: CGFloat = 0
    private var contactSquashPeak: CGFloat = 0
    private var squashSpringPos: CGFloat = 0
    private var squashSpringVel: CGFloat = 0
    private var smoothTilt: CGFloat = 0

    // Current standing ledge (tracks text box or whichever text bubble frog landed on!)
    private var activeLedge: Ledge?
    private var smoothMinX: CGFloat = 310
    private var smoothMaxX: CGFloat = 920
    private var smoothTopY: CGFloat = 180
    private var hasSmoothRail: Bool = false

    // Drag state
    private var dragStartMouse = NSPoint.zero
    private var dragStartFrog = NSPoint.zero

    // Polling caches
    private let axQueue = DispatchQueue(label: "\(Bundle.main.bundleIdentifier ?? "com.frogbuddy.app").ax", qos: .utility)
    private var axScanInFlight: Bool = false
    private var cachedAgPid: pid_t?
    private var cachedWindowRect: NSRect?
    private var cachedSnapshot: WindowGeometrySnapshot?
    private var lastWindowPoll: TimeInterval = 0
    private var lastAXPoll: TimeInterval = 0
    private var isTargetFrontmost: Bool = false
    private var lastMenuStatus: String = ""

    // Animation & wink state
    private var timeAccum: Double = 0
    private var hopPhase: Double = 0
    private var lastTick: TimeInterval = ProcessInfo.processInfo.systemUptime
    private var winkTimer: Double = 0
    private var winkDuration: Double = 0.34
    private var isDoubleBlink: Bool = false
    private var nextAutoWinkAt: Double = 3.0
    private var tapHopVelocity: CGFloat = 0
    private var tapHopY: CGFloat = 0
    private var wasCursorTracking: Bool = false
    private var idleFrameCounter: Int = 0

    private let windowBoxSize: CGFloat = PortalEffectController.boxSize
    private let spriteAspect: CGFloat = 263.0 / 324.0
    private let footSinkOffset: CGFloat = -2.0 // Tuck tiny feet 2px flush onto the horizontal border

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Single-instance guard: terminate any other running copy of FrogBuddy so two frogs NEVER appear on screen!
        let myPid = ProcessInfo.processInfo.processIdentifier
        if let bid = Bundle.main.bundleIdentifier {
            for other in NSRunningApplication.runningApplications(withBundleIdentifier: bid) where other.processIdentifier != myPid {
                other.terminate()
            }
        }

        loadPrefs()
        setupStudioUI()
        setupStatusBar()
        setupWindow()

        // Prompt once for Accessibility if not yet granted so exact live text box + bubble detection works immediately
        if !scanner.hasAccessibilityPermission() {
            scanner.promptAccessibilityPermission()
        }

        // Optional test-hook observer (disabled in normal usage; enabled only when FROGBUDDY_TEST_HOOKS=1)
        if ProcessInfo.processInfo.environment["FROGBUDDY_TEST_HOOKS"] == "1" {
            let bid = Bundle.main.bundleIdentifier ?? "com.frogbuddy.app"
            DistributedNotificationCenter.default().addObserver(
                self,
                selector: #selector(triggerSpatialPortal),
                name: Notification.Name("\(bid).portal"),
                object: nil
            )
        }

        startLoop()
    }

    func applicationWillTerminate(_ notification: Notification) {
        timer?.invalidate()
        timer = nil
        portalFX.hideAll()
        DistributedNotificationCenter.default().removeObserver(self)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openStudioWindow()
        return true
    }

    private func setupStudioUI() {
        studioController = FrogStudioWindowController(model: settingsModel)
        syncModelFromState()
        settingsModel.onApplySettings = { [weak self] in
            self?.applySettingsFromModel()
        }
        settingsModel.onPlayTrick = { [weak self] trick in
            self?.startTrick(trick)
        }
        settingsModel.onWink = { [weak self] in
            self?.startWink(fullBlink: false, duration: 0.36, littleHop: true)
        }
        settingsModel.onSpatialPortal = { [weak self] in
            self?.beginSpatialPortal()
        }
        settingsModel.onDropToTextBox = { [weak self] in
            self?.dropToTextBox()
        }
        settingsModel.onOpenAccessibility = { [weak self] in
            self?.requestAccessibility()
        }
        settingsModel.onQuit = { [weak self] in
            self?.quitApp()
        }
    }

    private func syncModelFromState() {
        settingsModel.frogSize = Double(frogSize)
        settingsModel.detectRadius = Double(detectRadius)
        settingsModel.use3DMode = use3DMode
        settingsModel.selectedAccessory = selectedAccessory
        settingsModel.walkingEnabled = !isPaused
        settingsModel.onlyOverAntigravity = onlyOverAntigravity
        settingsModel.autoRoamEnabled = autoRoamEnabled
        settingsModel.autoTricksEnabled = autoTricksEnabled
        settingsModel.autoPortalEnabled = autoPortalEnabled
        settingsModel.statusText = statusSummary()
        settingsModel.hasAccessibility = scanner.hasAccessibilityPermission()
    }

    private func applySettingsFromModel() {
        let newAcc = settingsModel.selectedAccessory
        let accChanged = (newAcc != selectedAccessory)
        frogSize = CGFloat(settingsModel.frogSize)
        detectRadius = CGFloat(settingsModel.detectRadius)
        use3DMode = settingsModel.use3DMode
        selectedAccessory = newAcc
        isPaused = !settingsModel.walkingEnabled
        onlyOverAntigravity = settingsModel.onlyOverAntigravity
        autoRoamEnabled = settingsModel.autoRoamEnabled
        if !autoRoamEnabled {
            autoWalkTargetX = nil
            autoWalkHopMode = false
        }
        autoTricksEnabled = settingsModel.autoTricksEnabled
        autoPortalEnabled = settingsModel.autoPortalEnabled

        if frogView != nil {
            frogView.frogWidth = frogSize
            frogView.frogHeight = frogSize * spriteAspect
            frogView.use3DMode = use3DMode
            frogView.selectedAccessory = selectedAccessory
            if accChanged { accBounceVel = 0.55 }
            frogView.updateVisuals()
        }
        savePrefs()
        refreshMenus()
    }

    @objc private func openStudioWindow() {
        syncModelFromState()
        studioController.show()
    }

    private func loadPrefs() {
        if defaults.object(forKey: kFrogSize) != nil {
            frogSize = max(42.0, min(96.0, CGFloat(defaults.double(forKey: kFrogSize))))
        }
        if defaults.object(forKey: kOnlyAntigravity) != nil {
            onlyOverAntigravity = defaults.bool(forKey: kOnlyAntigravity)
        }
        if defaults.object(forKey: kPaused) != nil {
            isPaused = defaults.bool(forKey: kPaused)
        }
        if defaults.object(forKey: kDetectRadius) != nil {
            detectRadius = max(80.0, min(280.0, CGFloat(defaults.double(forKey: kDetectRadius))))
        }
        if defaults.object(forKey: kUse3DMode) != nil {
            use3DMode = defaults.bool(forKey: kUse3DMode)
        }
        if let accRaw = defaults.string(forKey: kAccessory), let acc = FrogAccessory(rawValue: accRaw) {
            selectedAccessory = acc
        }
        if defaults.object(forKey: kAutoRoam) != nil {
            autoRoamEnabled = defaults.bool(forKey: kAutoRoam)
        }
        if defaults.object(forKey: kAutoTricks) != nil {
            autoTricksEnabled = defaults.bool(forKey: kAutoTricks)
        }
        if defaults.object(forKey: kAutoPortal) != nil {
            autoPortalEnabled = defaults.bool(forKey: kAutoPortal)
        }
    }

    private func savePrefs() {
        defaults.set(Double(frogSize), forKey: kFrogSize)
        defaults.set(onlyOverAntigravity, forKey: kOnlyAntigravity)
        defaults.set(isPaused, forKey: kPaused)
        defaults.set(Double(detectRadius), forKey: kDetectRadius)
        defaults.set(use3DMode, forKey: kUse3DMode)
        defaults.set(selectedAccessory.rawValue, forKey: kAccessory)
        defaults.set(autoRoamEnabled, forKey: kAutoRoam)
        defaults.set(autoTricksEnabled, forKey: kAutoTricks)
        defaults.set(autoPortalEnabled, forKey: kAutoPortal)
    }

    private func setupStatusBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let btn = statusItem.button {
            btn.title = scanner.hasAccessibilityPermission() ? "🐸" : "🐸⚠️"
            btn.toolTip = "FrogBuddy — drag & drop onto the text box or any text bubble!"
        }
        statusMenu.delegate = self
        populateMenu(statusMenu)
        statusItem.menu = statusMenu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        populateMenu(menu)
    }

    private func statusSummary() -> String {
        guard let snap = cachedSnapshot else {
            return "Waiting for Antigravity window…"
        }
        if !snap.isLiveAX {
            return "Needs Accessibility for exact box/bubbles"
        }
        let tb = snap.ledges.first(where: { $0.kind == .textBox })
        let bubbleCount = snap.ledges.filter({ $0.kind == .textBubble }).count
        let nodeCount = snap.ledges.filter({ $0.kind == .uiNode }).count
        let standing = isPortalTraveling ? "Spatial Portal" : (activeLedge?.label ?? "Falling")
        if let tb = tb {
            return "On \(standing) · \(bubbleCount)b · \(nodeCount)n · \(Int(tb.rect.width))px"
        }
        return "On \(standing) · \(bubbleCount)b · \(nodeCount)n"
    }

    private func buildMenu() -> NSMenu {
        let m = NSMenu()
        populateMenu(m)
        return m
    }

    private func populateMenu(_ m: NSMenu) {
        m.removeAllItems()

        let status = NSMenuItem(title: statusSummary(), action: nil, keyEquivalent: "")
        status.isEnabled = false
        m.addItem(status)

        if !scanner.hasAccessibilityPermission() {
            let axItem = NSMenuItem(title: "Open Accessibility Settings (Enable Live Auto-Fit)…", action: #selector(requestAccessibility), keyEquivalent: "")
            axItem.target = self
            m.addItem(axItem)
        }

        m.addItem(.separator())

        let studioItem = NSMenuItem(title: "Open FrogBuddy Studio…", action: #selector(openStudioWindow), keyEquivalent: ",")
        studioItem.target = self
        m.addItem(studioItem)

        m.addItem(.separator())

        let winkItem = NSMenuItem(title: "Wink 😉", action: #selector(triggerWink), keyEquivalent: "")
        winkItem.target = self
        m.addItem(winkItem)

        let portalItem = NSMenuItem(title: "Open Spatial Portal 🌀", action: #selector(triggerSpatialPortal), keyEquivalent: "")
        portalItem.target = self
        m.addItem(portalItem)

        let trickMenu = NSMenu()
        for trick in FrogTrick.allCases {
            let it = NSMenuItem(title: trick.menuTitle, action: #selector(playTrickAction(_:)), keyEquivalent: "")
            it.target = self
            it.representedObject = trick.rawValue
            trickMenu.addItem(it)
        }
        let trickRoot = NSMenuItem(title: "Play Animation ✨", action: nil, keyEquivalent: "")
        trickRoot.submenu = trickMenu
        m.addItem(trickRoot)

        let accMenu = NSMenu()
        for acc in FrogAccessory.allCases {
            let it = NSMenuItem(title: acc.menuTitle, action: #selector(setAccessoryAction(_:)), keyEquivalent: "")
            it.target = self
            it.representedObject = acc.rawValue
            it.state = (selectedAccessory == acc) ? .on : .off
            accMenu.addItem(it)
        }
        let accRoot = NSMenuItem(title: "Accessories 🎀", action: nil, keyEquivalent: "")
        accRoot.submenu = accMenu
        m.addItem(accRoot)

        let dropItem = NSMenuItem(title: "Drop Back onto Text Box", action: #selector(dropToTextBox), keyEquivalent: "")
        dropItem.target = self
        m.addItem(dropItem)

        let pauseItem = NSMenuItem(title: isPaused ? "Resume Walking" : "Pause Walking", action: #selector(togglePause), keyEquivalent: "")
        pauseItem.target = self
        m.addItem(pauseItem)

        let roamItem = NSMenuItem(title: "Autonomous Roaming", action: #selector(toggleAutoRoam), keyEquivalent: "")
        roamItem.target = self
        roamItem.state = autoRoamEnabled ? .on : .off
        m.addItem(roamItem)

        let autoPortalItem = NSMenuItem(title: "Spatial Portal Travel", action: #selector(toggleAutoPortal), keyEquivalent: "")
        autoPortalItem.target = self
        autoPortalItem.state = autoPortalEnabled ? .on : .off
        m.addItem(autoPortalItem)

        let onlyItem = NSMenuItem(title: "Show Only Over Antigravity", action: #selector(toggleOnlyAntigravity), keyEquivalent: "")
        onlyItem.target = self
        onlyItem.state = onlyOverAntigravity ? .on : .off
        m.addItem(onlyItem)

        m.addItem(.separator())

        let sizeMenu = NSMenu()
        for (label, val) in [("Small (48 px)", CGFloat(48)), ("Medium (62 px)", CGFloat(62)), ("Large (78 px)", CGFloat(78))] {
            let it = NSMenuItem(title: label, action: #selector(setSizeAction(_:)), keyEquivalent: "")
            it.target = self
            it.representedObject = val
            it.state = abs(frogSize - val) < 1 ? .on : .off
            sizeMenu.addItem(it)
        }
        let sizeRoot = NSMenuItem(title: "Frog Size", action: nil, keyEquivalent: "")
        sizeRoot.submenu = sizeMenu
        m.addItem(sizeRoot)

        let styleMenu = NSMenu()
        let item3D = NSMenuItem(title: "2.5D 3D Frog", action: #selector(setStyle3D), keyEquivalent: "")
        item3D.target = self
        item3D.state = use3DMode ? .on : .off
        styleMenu.addItem(item3D)
        let item2D = NSMenuItem(title: "2D Classic Frog", action: #selector(setStyle2D), keyEquivalent: "")
        item2D.target = self
        item2D.state = !use3DMode ? .on : .off
        styleMenu.addItem(item2D)
        let styleRoot = NSMenuItem(title: "Frog Style", action: nil, keyEquivalent: "")
        styleRoot.submenu = styleMenu
        m.addItem(styleRoot)

        let zoneMenu = NSMenu()
        for (label, val) in [("Close (100 px)", CGFloat(100)), ("Nearby (150 px)", CGFloat(150)), ("Wide (240 px)", CGFloat(240))] {
            let it = NSMenuItem(title: label, action: #selector(setDetectRadiusAction(_:)), keyEquivalent: "")
            it.target = self
            it.representedObject = val
            it.state = abs(detectRadius - val) < 1 ? .on : .off
            zoneMenu.addItem(it)
        }
        let zoneRoot = NSMenuItem(title: "Cursor Detection Area", action: nil, keyEquivalent: "")
        zoneRoot.submenu = zoneMenu
        m.addItem(zoneRoot)

        m.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit FrogBuddy", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        m.addItem(quitItem)
    }

    private func refreshMenus() {
        let trusted = scanner.hasAccessibilityPermission()
        statusItem.button?.title = trusted ? "🐸" : "🐸⚠️"
        syncModelFromState()
    }

    @objc private func requestAccessibility() {
        scanner.promptAccessibilityPermission()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func triggerWink() {
        startWink(fullBlink: false, duration: 0.36, littleHop: true)
    }

    @objc private func triggerSpatialPortal() {
        beginSpatialPortal()
    }

    @objc private func toggleAutoPortal() {
        autoPortalEnabled.toggle()
        savePrefs()
        refreshMenus()
    }

    private func cancelPortalIfNeeded() {
        guard isPortalTraveling else { return }
        isPortalTraveling = false
        portalFX.hideAll()
        frogView.localDoorVisible = false
        frogView.portalFrogOffset = SCNVector3Zero
        frogView.portalScale = 1.0
        frogView.portalAlpha = 1.0
        smoothYaw = frogView.facingRight ? 0.66 : -0.66
        if portalHasWarped, let dest = portalDestLedge {
            activeLedge = dest
            let destY = dest.topY + footSinkOffset
            frogWorldX = portalDestX
            frogWorldY = destY
            smoothMinX = dest.walkableMinX
            smoothMaxX = dest.walkableMaxX
            smoothTopY = destY
            hasSmoothRail = true
        }
        applyWindowOrigin()
        frogView.updateVisuals()
        refreshMenus()
    }

    private func beginSpatialPortal(preferredTarget: Ledge? = nil) {
        guard !isPortalTraveling && !frogView.isDragging && !isFalling else { return }

        // Kick off a fresh background node scan so future portal jumps see newly rendered Antigravity nodes
        scheduleAXScan(forceFull: true)

        let ledges = cachedSnapshot?.ledges ?? []
        let destLedge: Ledge
        let destX: CGFloat

        if let pref = preferredTarget {
            destLedge = pref
            let span = max(0, pref.walkableMaxX - pref.walkableMinX)
            destX = pref.walkableMinX + span * CGFloat.random(in: 0.25...0.75)
        } else {
            // Collect all distinct visible text bubbles, word-bearing text lines, & text box away from current spot!
            let otherLedges = ledges.filter { l in
                let dy = abs(l.topY - frogWorldY)
                let dx = abs(l.rect.midX - frogWorldX)
                return hypot(dx, dy) > 65.0
            }

            // Anti-repeat filter: avoid ping-ponging back to the last 4 visited locations whenever fresh options exist!
            let freshLedges = otherLedges.filter { l in
                let pt = NSPoint(x: l.rect.midX, y: l.topY)
                return !recentPortalTargets.contains { hypot($0.x - pt.x, $0.y - pt.y) < 75.0 }
            }
            let pool = freshLedges.isEmpty ? otherLedges : freshLedges

            if !pool.isEmpty {
                // Strongly favor real text bubbles & word-bearing text lines; occasionally return home to Text Box (~18%)!
                let bubbles = pool.filter { $0.kind == .textBubble }
                let words = pool.filter { $0.kind == .uiNode }
                let wordsAndBubbles = bubbles + words
                let homeTB = pool.first(where: { $0.kind == .textBox })

                let picked: Ledge?
                if activeLedge?.kind == .textBox, !wordsAndBubbles.isEmpty {
                    // Slight boost for user text bubbles when present, otherwise uniformly random across all words & bubbles
                    if !bubbles.isEmpty && Double.random(in: 0...1) < 0.45 {
                        picked = bubbles.randomElement()
                    } else {
                        picked = wordsAndBubbles.randomElement()
                    }
                } else if activeLedge?.kind != .textBox, let home = homeTB, Double.random(in: 0...1) < 0.18 {
                    picked = home
                } else if !wordsAndBubbles.isEmpty {
                    if !bubbles.isEmpty && Double.random(in: 0...1) < 0.42 {
                        picked = bubbles.randomElement()
                    } else {
                        picked = wordsAndBubbles.randomElement()
                    }
                } else {
                    picked = pool.randomElement()
                }
                guard let chosenLedge = picked else { return }
                destLedge = chosenLedge

                let span = max(0, destLedge.walkableMaxX - destLedge.walkableMinX)
                destX = destLedge.walkableMinX + span * CGFloat.random(in: 0.16...0.84)
            } else if let cur = activeLedge ?? ledges.first {
                // Only 1 ledge visible: teleport to a genuinely different random position along it
                destLedge = cur
                let mid = (cur.walkableMinX + cur.walkableMaxX) * 0.5
                if frogWorldX >= mid {
                    destX = cur.walkableMinX + max(0, (mid - cur.walkableMinX) * CGFloat.random(in: 0.12...0.58))
                } else {
                    destX = mid + max(0, (cur.walkableMaxX - mid) * CGFloat.random(in: 0.42...0.88))
                }
            } else {
                return
            }
        }

        recentPortalTargets.append(NSPoint(x: destLedge.rect.midX, y: destLedge.topY))
        if recentPortalTargets.count > 4 {
            recentPortalTargets.removeFirst()
        }

        let destY = destLedge.topY + footSinkOffset

        activeTrick = nil
        autoWalkTargetX = nil
        autoWalkHopMode = false
        velocityX = 0

        portalEntryFloorPos = NSPoint(x: frogWorldX, y: frogWorldY)
        portalExitFloorPos = NSPoint(x: destX, y: destY)
        portalDestLedge = destLedge
        portalDestX = destX
        portalHasWarped = false
        portalArrivalWinked = false
        portalStartYaw = smoothYaw
        portalElapsed = 0.0
        isPortalTraveling = true
        window.ignoresMouseEvents = true
        nextAutoActionAt = timeAccum + portalDuration + Double.random(in: 5.0...10.5)
        refreshMenus()
    }

    @objc private func playTrickAction(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let trick = FrogTrick(rawValue: raw) {
            startTrick(trick)
        }
    }

    @objc private func setAccessoryAction(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let acc = FrogAccessory(rawValue: raw) {
            selectedAccessory = acc
            frogView.selectedAccessory = acc
            accBounceVel = 0.55 // Cute pop-in bounce when switching accessories!
            savePrefs()
            refreshMenus()
            frogView.updateVisuals()
        }
    }

    private func startTrick(_ trick: FrogTrick) {
        guard !isFalling && !isPortalTraveling && !frogView.isDragging else { return }
        activeTrick = trick
        trickElapsed = 0.0
        autoWalkTargetX = nil
        autoWalkHopMode = false
        nextIdleTrickAt = timeAccum + Double.random(in: 14.0...22.0)
        nextAutoActionAt = timeAccum + trick.duration + Double.random(in: 3.5...8.5)
        if trick == .happySpin {
            tapHopVelocity = 215.0
            accBounceVel = 0.7
        } else if trick == .waveHello {
            startWink(fullBlink: false, duration: 0.55, littleHop: false)
        }
    }

    private func blendPose(_ cur: inout LimbPose, toward target: LimbPose, rate: CGFloat) {
        cur.rotX += (target.rotX - cur.rotX) * rate
        cur.rotY += (target.rotY - cur.rotY) * rate
        cur.rotZ += (target.rotZ - cur.rotZ) * rate
        cur.offsetX += (target.offsetX - cur.offsetX) * rate
        cur.offsetY += (target.offsetY - cur.offsetY) * rate
        cur.offsetZ += (target.offsetZ - cur.offsetZ) * rate
    }

    @objc private func dropToTextBox() {
        cancelPortalIfNeeded()
        guard let tb = cachedSnapshot?.ledges.first(where: { $0.kind == .textBox }) else { return }
        frogWorldY = max(frogWorldY, tb.topY + 90)
        beginFall(preferredLedge: tb)
    }

    @objc private func togglePause() {
        isPaused.toggle()
        if isPaused {
            autoWalkTargetX = nil
            autoWalkHopMode = false
        }
        savePrefs()
        refreshMenus()
    }

    @objc private func toggleAutoRoam() {
        autoRoamEnabled.toggle()
        if !autoRoamEnabled {
            autoWalkTargetX = nil
            autoWalkHopMode = false
        } else {
            nextAutoActionAt = timeAccum + 1.0
        }
        savePrefs()
        refreshMenus()
    }

    @objc private func toggleOnlyAntigravity() {
        onlyOverAntigravity.toggle()
        savePrefs()
        refreshMenus()
    }

    @objc private func setSizeAction(_ sender: NSMenuItem) {
        if let val = sender.representedObject as? CGFloat {
            frogSize = val
            frogView.frogWidth = frogSize
            frogView.frogHeight = frogSize * spriteAspect
            savePrefs()
            refreshMenus()
            frogView.updateVisuals()
        }
    }

    @objc private func setDetectRadiusAction(_ sender: NSMenuItem) {
        if let val = sender.representedObject as? CGFloat {
            detectRadius = val
            savePrefs()
            refreshMenus()
        }
    }

    @objc private func setStyle3D() {
        use3DMode = true
        frogView.use3DMode = true
        savePrefs()
        refreshMenus()
    }

    @objc private func setStyle2D() {
        use3DMode = false
        frogView.use3DMode = false
        savePrefs()
        refreshMenus()
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }

    private func startWink(fullBlink: Bool, duration: Double, littleHop: Bool) {
        winkTimer = duration
        winkDuration = duration
        isDoubleBlink = fullBlink
        if littleHop && !isFalling && tapHopY <= 0.5 {
            tapHopVelocity = 155.0
        }
    }

    private func setupWindow() {
        let frame = NSRect(x: 400, y: 200, width: windowBoxSize, height: windowBoxSize)
        window = FrogWindow(
            contentRect: frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        window.isMovable = false
        window.ignoresMouseEvents = true

        frogView = FrogView(frame: NSRect(origin: .zero, size: frame.size))
        frogView.frogWidth = frogSize
        frogView.frogHeight = frogSize * spriteAspect
        frogView.use3DMode = use3DMode
        frogView.selectedAccessory = selectedAccessory
        if let imgURL = Bundle.main.url(forResource: "frog", withExtension: "png"),
           let img = NSImage(contentsOf: imgURL) {
            frogView.setFrogImage(img)
        }

        frogView.contextMenuProvider = { [weak self] in
            self?.buildMenu() ?? NSMenu()
        }

        frogView.onTap = { [weak self] in
            guard let self else { return }
            let tapTricks: [FrogTrick] = [.waveHello, .happySpin, .tippyTaps, .curiousTilt, .stretch]
            let trick = tapTricks[self.tapCycleIndex % tapTricks.count]
            self.tapCycleIndex += 1
            self.startTrick(trick)
        }

        frogView.onDragStart = { [weak self] mouse in
            guard let self else { return }
            self.activeTrick = nil
            self.cancelPortalIfNeeded()
            self.dragStartMouse = mouse
            self.dragStartFrog = NSPoint(x: self.frogWorldX, y: self.frogWorldY)
            self.velocityX = 0
            self.isFalling = false
            self.frogView.isFalling = false
            self.fallVelY = 0
            self.remainingBounces = 0
            // Trigger background full ledge refresh right as drag begins so new bubbles are ready
            self.scheduleAXScan(forceFull: true)
        }

        frogView.onDragMove = { [weak self] mouse in
            guard let self else { return }
            let dx = mouse.x - self.dragStartMouse.x
            let dy = mouse.y - self.dragStartMouse.y
            self.frogWorldX = self.dragStartFrog.x + dx
            self.frogWorldY = self.dragStartFrog.y + dy
            self.applyWindowOrigin()
        }

        frogView.onDragEnd = { [weak self] _ in
            guard let self else { return }
            // Drop immediately with zero main-thread stutter onto the live detected floor!
            self.beginFall(preferredLedge: nil)
            self.scheduleAXScan(forceFull: false)
        }

        window.contentView = frogView
        window.orderFrontRegardless()
    }

    // MARK: - Gravity Drop Target Resolution (Text Bubbles & Text Box — Never Fall Through a Bubble!)

    private func pickDropTargetLedge(fromX x: CGFloat, fromY y: CGFloat, ledges: [Ledge]) -> Ledge? {
        guard !ledges.isEmpty else { return nil }
        // Prioritize primary text box & user message bubbles first, falling back to general Antigravity UI nodes!
        let primary = ledges.filter { $0.kind == .textBox || $0.kind == .textBubble }
        let searchPools: [[Ledge]] = primary.isEmpty ? [ledges] : [primary, ledges]

        for pool in searchPools {
            // 1. Dropped DIRECTLY ON / OVERLAPPING a bubble, text box, or UI node -> land on its top floor!
            let overlapping = pool.filter { l in
                x >= l.rect.minX - 28.0 && x <= l.rect.maxX + 28.0 &&
                y >= l.rect.minY - 12.0 && y <= l.topY + 34.0
            }
            if let onTopOf = overlapping.max(by: { $0.topY < $1.topY }) {
                return onTopOf
            }

            // 2. Dropped ABOVE a floor -> land on the HIGHEST floor directly underneath!
            let directlyBelow = pool.filter { l in
                l.topY <= y + 34.0 && x >= l.rect.minX - 36.0 && x <= l.rect.maxX + 36.0
            }
            if let highestBelow = directlyBelow.max(by: { $0.topY < $1.topY }) {
                return highestBelow
            }
        }

        // 3. Dropped off to the side above empty space -> pick nearest floor vertically below frog
        let anyBelow = ledges.filter { $0.topY <= y + 34.0 }
        if !anyBelow.isEmpty {
            return anyBelow.min(by: { a, b in
                let dxA = (x < a.rect.minX) ? (a.rect.minX - x) : ((x > a.rect.maxX) ? (x - a.rect.maxX) : 0)
                let dxB = (x < b.rect.minX) ? (b.rect.minX - x) : ((x > b.rect.maxX) ? (x - b.rect.maxX) : 0)
                let dyA = max(0, y - a.topY)
                let dyB = max(0, y - b.topY)
                return (dxA * 1.1 + dyA * 0.6) < (dxB * 1.1 + dyB * 0.6)
            })
        }

        // 4. Dropped below the text box -> pop cleanly back onto the text box
        return ledges.first(where: { $0.kind == .textBox }) ?? ledges.min(by: { $0.topY < $1.topY })
    }

    private func beginFall(preferredLedge: Ledge?) {
        let ledges = cachedSnapshot?.ledges ?? []
        let target = preferredLedge ?? pickDropTargetLedge(fromX: frogWorldX, fromY: frogWorldY, ledges: ledges)
        guard let dest = target else { return }

        fallTargetLedge = dest
        isFalling = true
        frogView.isFalling = true
        hasBouncedYet = false
        bounceContactTimer = 0
        pendingLaunchVelY = 0
        contactSquashPeak = 0

        let destY = dest.topY + footSinkOffset
        let dropHeight = frogWorldY - destY
        frogView.fallHeightAboveFloor = max(0, dropHeight)

        if dropHeight < 0 {
            // Dropped below the ledge (e.g., under the text box): soft upward hop onto it with 1 gentle bounce
            hasBouncedYet = true
            fallVelY = 285.0
            remainingBounces = 1
            nextBounceVelY = 145.0
        } else if dropHeight >= 180.0 {
            // High drop -> crisp original fall speed, then silky plush 2-bounce mochi animation!
            fallVelY = -40.0
            remainingBounces = 2
            nextBounceVelY = min(335.0, max(255.0, sqrt(dropHeight) * 15.8))
        } else if dropHeight >= 20.0 {
            // Low drop -> crisp original fall speed, then gentle single mochi bounce!
            fallVelY = -30.0
            remainingBounces = 1
            nextBounceVelY = min(225.0, max(155.0, sqrt(dropHeight) * 15.2))
        } else {
            // Set gently right onto the floor -> 1 soft mini pillow-bounce
            fallVelY = -20.0
            remainingBounces = 1
            nextBounceVelY = 115.0
        }
    }

    /// Re-matches the frog's current ledge across live AX refreshes (handles scrolling bubbles, expanding text box, side panels!)
    private func resolveActiveLedge(in snapshot: WindowGeometrySnapshot) {
        let ledges = snapshot.ledges
        guard !ledges.isEmpty else {
            activeLedge = nil
            return
        }

        // First initialization: land right on the text box!
        guard let current = activeLedge else {
            let startLedge = ledges.first(where: { $0.kind == .textBox }) ?? ledges[0]
            activeLedge = startLedge
            smoothMinX = startLedge.walkableMinX
            smoothMaxX = startLedge.walkableMaxX
            smoothTopY = startLedge.topY + footSinkOffset
            hasSmoothRail = true
            if !hasInitializedPos {
                frogWorldX = startLedge.walkableMinX + (startLedge.walkableMaxX - startLedge.walkableMinX) * 0.80
                frogWorldY = smoothTopY
                hasInitializedPos = true
            }
            return
        }

        if current.kind == .textBox {
            if let tb = ledges.first(where: { $0.kind == .textBox }) {
                activeLedge = tb
            } else {
                // Text box temporarily absent — drop onto nearest available ledge
                beginFall(preferredLedge: ledges.first)
            }
            return
        }

        // Currently perched on a text bubble or Antigravity UI node: track it smoothly across refreshes/scrolls!
        let matchingNode = ledges
            .filter { $0.kind == current.kind }
            .filter { abs($0.topY - current.topY) < 180.0 && abs($0.rect.minX - current.rect.minX) < 64.0 && abs($0.rect.width - current.rect.width) < 64.0 }
            .min(by: { abs($0.topY - current.topY) < abs($1.topY - current.topY) })

        if let b = matchingNode {
            activeLedge = b
        } else {
            // The bubble/node scrolled off-screen! Fall gracefully with gravity onto the next ledge below!
            activeLedge = nil
            beginFall(preferredLedge: nil)
        }
    }

    // MARK: - Antigravity Window & AX Polling

    private func scheduleAXScan(forceFull: Bool) {
        guard !axScanInFlight,
              let pid = cachedAgPid,
              let winRect = cachedWindowRect else { return }
        axScanInFlight = true
        let halfW = frogSize * 0.5
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 1080
        let sc = scanner
        let writeDebugDiag = (ProcessInfo.processInfo.environment["FROGBUDDY_DEBUG"] == "1")
        axQueue.async { [weak self] in
            let snap = sc.scan(agPid: pid, agWindowRect: winRect, primaryHeight: primaryHeight, frogHalfWidth: halfW, forceFullScan: forceFull)
            let trusted = sc.hasAccessibilityPermission()
            DispatchQueue.main.async {
                guard let self else { return }
                self.axScanInFlight = false
                self.cachedSnapshot = snap
                if !self.frogView.isDragging && !self.isFalling && !self.isPortalTraveling {
                    self.resolveActiveLedge(in: snap)
                }
                let s = self.statusSummary()
                if s != self.lastMenuStatus {
                    self.lastMenuStatus = s
                    self.refreshMenus()
                    if writeDebugDiag {
                        let diag = "AX=\(trusted) | \(s) | ledges=\(snap.ledges.map { "\($0.label)(\(Int($0.rect.minX))..\(Int($0.rect.maxX)),y=\(Int($0.topY)))" }.joined(separator: "; "))\n"
                        let diagPath = (NSTemporaryDirectory() as NSString).appendingPathComponent("frogbuddy_status.txt")
                        try? diag.write(toFile: diagPath, atomically: true, encoding: .utf8)
                    }
                }
            }
        }
    }

    private func pollAntigravityState(now: TimeInterval) {
        if now - lastWindowPoll >= 0.20 {
            lastWindowPoll = now

            let frontApp = NSWorkspace.shared.frontmostApplication
            let frontBid = frontApp?.bundleIdentifier ?? ""
            let frontName = frontApp?.localizedName ?? ""
            let selfPid = ProcessInfo.processInfo.processIdentifier

            let frontIsAntigravity = (frontBid == "com.google.antigravity") || (frontName.lowercased() == "antigravity")
            let frontIsSelf = (frontApp?.processIdentifier == selfPid)
            isTargetFrontmost = frontIsAntigravity || frontIsSelf

            let agApps = NSWorkspace.shared.runningApplications.filter {
                $0.bundleIdentifier == "com.google.antigravity" || ($0.localizedName?.lowercased() == "antigravity")
            }
            let agPids = Set(agApps.map { $0.processIdentifier })

            if !agPids.isEmpty,
               let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] {
                let primaryHeight = NSScreen.screens.first?.frame.height ?? 1080
                var bestRect: NSRect?
                var bestPid: pid_t?
                var bestArea: CGFloat = 0

                for info in list {
                    guard let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                          agPids.contains(pid),
                          let layer = info[kCGWindowLayer as String] as? Int, layer == 0,
                          let boundsDict = info[kCGWindowBounds as String] as? [String: Any],
                          let qRect = CGRect(dictionaryRepresentation: boundsDict as CFDictionary),
                          qRect.width >= 300, qRect.height >= 240 else {
                        continue
                    }
                    let area = qRect.width * qRect.height
                    if area > bestArea {
                        bestArea = area
                        bestPid = pid
                        let appKitY = primaryHeight - (qRect.origin.y + qRect.size.height)
                        bestRect = NSRect(x: qRect.origin.x, y: appKitY, width: qRect.size.width, height: qRect.size.height)
                    }
                }
                cachedWindowRect = bestRect
                cachedAgPid = bestPid
            } else {
                cachedWindowRect = nil
                cachedAgPid = nil
            }
        }

        // Background O(1) AX fast-refresh at 5 Hz (full tree discovery runs off-thread only every 2s!)
        if now - lastAXPoll >= 0.20 {
            lastAXPoll = now
            if isTargetFrontmost {
                scheduleAXScan(forceFull: false)
            }
        }
    }

    // MARK: - 60 FPS Simulation Loop

    private func startLoop() {
        lastTick = ProcessInfo.processInfo.systemUptime
        let t = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick() {
        let now = ProcessInfo.processInfo.systemUptime
        let dt = min(0.05, max(0.001, now - lastTick))
        lastTick = now
        timeAccum += dt

        pollAntigravityState(now: now)

        // Visibility check
        let shouldShow: Bool
        if frogView.isDragging {
            shouldShow = true
        } else if onlyOverAntigravity {
            shouldShow = isTargetFrontmost && (cachedWindowRect != nil)
        } else {
            shouldShow = true
        }

        if shouldShow {
            if !window.isVisible { window.orderFrontRegardless() }
        } else {
            window.ignoresMouseEvents = true
            cancelPortalIfNeeded()
            portalFX.hideAll()
            if window.isVisible { window.orderOut(nil) }
            return
        }

        // Dynamic 60 Hz WindowServer click-passthrough:
        // ONLY accept clicks when the pointer is directly over the frog's visible green body (or actively dragging)!
        // Everywhere else — transparent padding, text box underneath, buttons, message bubbles — 100% passes through to Antigravity!
        let liveMouse = NSEvent.mouseLocation
        let fHeight = frogSize * spriteAspect
        let bodyCenterX = frogWorldX
        let bodyCenterY = frogWorldY + frogView.hopOffsetY + fHeight * 0.48
        let hitRX = max(12.0, frogSize * 0.44)
        let hitRY = max(12.0, fHeight * 0.48)
        let hitNX = (liveMouse.x - bodyCenterX) / hitRX
        let hitNY = (liveMouse.y - bodyCenterY) / hitRY
        let pointerOnFrogBody = !isFalling && !isPortalTraveling && (liveMouse.y >= frogWorldY + 2.0) && (hitNX * hitNX + hitNY * hitNY <= 1.0)
        let shouldIgnoreClicks = !(frogView.isDragging || pointerOnFrogBody)
        if window.ignoresMouseEvents != shouldIgnoreClicks {
            window.ignoresMouseEvents = shouldIgnoreClicks
        }

        // Update wink / blink timer
        if timeAccum >= nextAutoWinkAt && winkTimer <= 0 && !frogView.isDragging && !isFalling {
            let doWink = (Int(timeAccum * 13) % 3 != 0)
            startWink(fullBlink: !doWink, duration: doWink ? 0.36 : 0.20, littleHop: false)
            nextAutoWinkAt = timeAccum + Double.random(in: 3.8...7.2)
        }

        if winkTimer > 0 {
            winkTimer = max(0, winkTimer - dt)
            let p = 1.0 - (winkTimer / max(0.01, winkDuration))
            let lid: CGFloat
            if p < 0.28 {
                lid = CGFloat(p / 0.28)
            } else if p < 0.62 {
                lid = 1.0
            } else {
                lid = CGFloat(1.0 - (p - 0.62) / 0.38)
            }
            frogView.winkAmount = max(0, min(1, lid))
            frogView.farEyeBlink = isDoubleBlink ? frogView.winkAmount : 0.0
        } else {
            frogView.winkAmount = 0
            frogView.farEyeBlink = 0
        }

        // Decay landing squash smoothly
        landingSquash = max(0, landingSquash - CGFloat(dt) * 4.2)

        // Tap happy-hop vertical physics
        if tapHopY > 0 || tapHopVelocity > 0 {
            tapHopY += tapHopVelocity * CGFloat(dt)
            tapHopVelocity -= 740.0 * CGFloat(dt)
            if tapHopY <= 0 {
                tapHopY = 0
                tapHopVelocity = 0
                landingSquash = max(landingSquash, 0.35)
                squashSpringVel = max(squashSpringVel, 2.2)
            }
        }

        // Secondary spring for matching head accessory (Ribbon / Sprout / Lily-Pad Hat / Crown)
        let accAcc = (0.0 - accBouncePos) * 180.0 - accBounceVel * 11.0
        accBounceVel += accAcc * CGFloat(dt)
        accBouncePos = max(-0.04, min(0.08, accBouncePos + accBounceVel * CGFloat(dt)))

        // 1. User is actively holding & dragging the frog (cute dangling kicking limbs!)
        if frogView.isDragging {
            bounceContactTimer = 0
            squashSpringPos += (0.04 - squashSpringPos) * min(1.0, CGFloat(dt) * 14.0)
            squashSpringVel = 0
            smoothTilt += (CGFloat(sin(timeAccum * 6.5) * 0.05) - smoothTilt) * min(1.0, CGFloat(dt) * 10.0)

            let k1 = CGFloat(sin(timeAccum * 11.5))
            let k2 = CGFloat(sin(timeAccum * 11.5 + .pi))
            let limbRate = min(1.0, CGFloat(dt) * 16.0)
            blendPose(&curArmL, toward: LimbPose(rotX: 0.16 + k1 * 0.24, rotY: 0, rotZ: 0.32 + max(0, k1) * 0.12), rate: limbRate)
            blendPose(&curArmR, toward: LimbPose(rotX: 0.16 + k2 * 0.24, rotY: 0, rotZ: -0.32 - max(0, k2) * 0.12), rate: limbRate)

            frogView.armLPose = curArmL; frogView.armRPose = curArmR
            frogView.accessoryBounceY = accBouncePos
            frogView.accessoryRoll = -smoothTilt * 1.4
            frogView.accessoryPitch = 0.06
            frogView.hopOffsetY = 0
            frogView.subpixelY = 0
            frogView.scaleX = 1.0 + squashSpringPos
            frogView.scaleY = 1.0 - squashSpringPos * 1.1
            frogView.tiltRadians = smoothTilt
            frogView.updateVisuals()
            return
        }

        // 2. Silky plush gravity drop & mochi bounce onto the target text bubble or text box!
        if isFalling {
            guard let target = fallTargetLedge else {
                isFalling = false
                frogView.isFalling = false
                frogView.subpixelY = 0
                frogView.fallHeightAboveFloor = 0
                return
            }

            let destY = target.topY + footSinkOffset
            let clampedTargetX = min(target.walkableMaxX, max(target.walkableMinX, frogWorldX))
            let horizDelta = clampedTargetX - frogWorldX

            // Smooth horizontal glide toward the target ledge if dropped over empty side space
            if abs(horizDelta) > 0.5 {
                if abs(horizDelta) > 6.0 {
                    frogView.facingRight = (horizDelta > 0)
                }
                frogWorldX += horizDelta * min(1.0, CGFloat(dt) * 6.5)
            }

            var targetSquash: CGFloat = 0.0
            var targetPitch: CGFloat = 0.0
            let targetTilt = max(-0.085, min(0.085, -horizDelta * 0.0018))
            var tArmL = LimbPose(); var tArmR = LimbPose()

            if bounceContactTimer > 0 {
                // Soft floor-cushion dwell (~60ms): feet plant softly outward while body compresses & rebounds!
                bounceContactTimer = max(0, bounceContactTimer - dt)
                frogWorldY = destY
                frogView.fallHeightAboveFloor = 0
                let p = 1.0 - (bounceContactTimer / max(0.001, bounceContactDuration))
                let s = CGFloat(sin(p * .pi))
                targetSquash = contactSquashPeak * s
                targetPitch = 0.04 * s
                tArmL = LimbPose(rotX: -0.10 * s, rotZ: 0.24 * s)
                tArmR = LimbPose(rotX: -0.10 * s, rotZ: -0.24 * s)

                if bounceContactTimer <= 0 {
                    // Spring smoothly upward into the bounce arc!
                    fallVelY = pendingLaunchVelY
                    squashSpringVel = -3.6
                    accBounceVel = 0.65
                }
            } else {
                // Keep crisp original drop speed (1900 pt/s²) on initial fall; switch to plush mochi gravity (1120 pt/s²) during bounce arcs!
                if !hasBouncedYet {
                    fallVelY -= 1900.0 * CGFloat(dt)
                } else {
                    fallVelY -= 1120.0 * CGFloat(dt)
                    fallVelY *= max(0.0, 1.0 - 0.65 * CGFloat(dt))
                }
                let nextY = frogWorldY + fallVelY * CGFloat(dt)

                if fallVelY <= 0 && nextY <= destY {
                    frogWorldY = destY
                    frogWorldX = min(target.walkableMaxX, max(target.walkableMinX, frogWorldX))
                    frogView.fallHeightAboveFloor = 0

                    if remainingBounces > 0 {
                        // Enter smooth contact-squash dwell before elastic launch (high drop: 2 bounces, low drop: 1 bounce)
                        let wasFirstOfTwo = (remainingBounces == 2)
                        hasBouncedYet = true
                        remainingBounces -= 1
                        pendingLaunchVelY = nextBounceVelY
                        nextBounceVelY *= 0.56
                        bounceContactDuration = wasFirstOfTwo ? 0.068 : 0.056
                        bounceContactTimer = bounceContactDuration
                        contactSquashPeak = wasFirstOfTwo ? 0.165 : 0.115
                        fallVelY = 0
                        squashSpringVel += wasFirstOfTwo ? 3.8 : 2.8
                        accBounceVel -= wasFirstOfTwo ? 0.55 : 0.35
                        targetSquash = contactSquashPeak * 0.45
                    } else {
                        // Final cozy touchdown -> hand off cleanly to damped jelly-settle spring!
                        isFalling = false
                        frogView.isFalling = false
                        frogView.subpixelY = 0
                        frogView.fallHeightAboveFloor = 0
                        fallVelY = 0
                        activeLedge = target
                        smoothMinX = target.walkableMinX
                        smoothMaxX = target.walkableMaxX
                        smoothTopY = destY
                        hasSmoothRail = true
                        landingSquash = 0.55
                        squashSpringVel += 3.1
                        accBounceVel -= 0.40
                        frogView.hopOffsetY = 0
                        startWink(fullBlink: false, duration: 0.30, littleHop: false)
                    }
                } else {
                    frogWorldY = nextY
                    frogView.fallHeightAboveFloor = max(0, frogWorldY - destY)
                    // Gentle airborne stretch proportional to speed, rounding smoothly back to 1.0 at the bounce apex!
                    let airStretch = min(0.085, abs(fallVelY) / 4600.0)
                    targetSquash = -airStretch
                    // Subtle expressive 3D pitch: slight nose-up on bounce launch, gentle nose-down when descending
                    targetPitch = max(-0.12, min(0.12, -fallVelY / 2600.0))
                    // Cute surprised floating arm/leg pose while airborne!
                    let airAmt = min(1.0, abs(fallVelY) / 420.0)
                    let paddle = CGFloat(sin(timeAccum * 13.0) * 0.18) * airAmt
                    tArmL = LimbPose(rotX: -0.25 * airAmt + paddle, rotZ: 0.46 * airAmt)
                    tArmR = LimbPose(rotX: -0.25 * airAmt - paddle, rotZ: -0.46 * airAmt)
                }
            }

            // Continuous damped jelly spring for scaleX/scaleY (zero 1-frame snaps!)
            let springAcc = (targetSquash - squashSpringPos) * 215.0 - squashSpringVel * 16.5
            squashSpringVel += springAcc * CGFloat(dt)
            squashSpringPos = max(-0.11, min(0.19, squashSpringPos + squashSpringVel * CGFloat(dt)))

            let smoothLerp = min(1.0, CGFloat(dt) * 14.0)
            smoothTilt += (targetTilt - smoothTilt) * smoothLerp
            smoothPitch += (targetPitch - smoothPitch) * smoothLerp
            let fallTargetYaw: CGFloat = frogView.facingRight ? 0.66 : -0.66
            smoothYaw += (fallTargetYaw - smoothYaw) * min(1.0, CGFloat(dt) * 8.0)

            blendPose(&curArmL, toward: tArmL, rate: smoothLerp)
            blendPose(&curArmR, toward: tArmR, rate: smoothLerp)

            frogView.armLPose = curArmL; frogView.armRPose = curArmR
            frogView.accessoryBounceY = accBouncePos + max(-0.02, min(0.04, -fallVelY / 18000.0))
            frogView.accessoryRoll = -smoothTilt * 1.4
            frogView.accessoryPitch = -smoothPitch * 0.8
            frogView.hopOffsetY = 0
            frogView.subpixelY = frogWorldY - round(frogWorldY)
            frogView.scaleX = 1.0 + squashSpringPos
            frogView.scaleY = 1.0 - squashSpringPos * 0.92
            frogView.tiltRadians = smoothTilt
            frogView.lookPitchRadians = smoothPitch
            frogView.yawRadians = smoothYaw

            applyWindowOrigin()
            frogView.updateVisuals()
            return
        }

        // 2.5 Traveling Frog Pure-3D Silver-White Door Choreography (Door swings open -> Frog walks inside -> Emerges from Exit Door!)
        if isPortalTraveling {
            portalElapsed += dt
            let t = portalElapsed
            let tAnim = CGFloat(timeAccum)
            let dScale = frogSize / 62.0

            // Door inward unit vector for doorAngleYaw (+0.26 rad): door front faces (+sin, 0, +cos), inward is (-sin, 0, -cos)
            let sinA = sin(doorAngleYaw)
            let cosA = cos(doorAngleYaw)
            let doorWorldX = doorOffsetPos.x * dScale
            let doorWorldZ = doorOffsetPos.z * dScale
            let insideX = doorWorldX - sinA * 0.92 * dScale
            let insideZ = doorWorldZ - cosA * 0.92 * dScale
            let walkInYaw = atan2(insideX, insideZ)       // Faces away into the open 3D silver-white doorway!
            let walkOutYaw = atan2(-insideX, -insideZ)    // Faces forward out of the open 3D silver-white doorway!

            var localAppear: CGFloat = 0.0
            var localSwing: CGFloat = 0.0
            var localGlow: CGFloat = 0.0

            var remotePos: NSPoint? = nil
            var remoteAppear: CGFloat = 0.0
            var remoteSwing: CGFloat = 0.0
            var remoteGlow: CGFloat = 0.0

            var frogOff = SCNVector3Zero
            var pAlpha: CGFloat = 1.0
            var hopY: CGFloat = 0.0
            var sx: CGFloat = 1.0
            var sy: CGFloat = 1.0
            var yaw: CGFloat = smoothYaw
            var pitch: CGFloat = 0.0
            let tilt: CGFloat = 0.0
            var tArmL = LimbPose()
            var tArmR = LimbPose()

            func smoothstep(_ a: CGFloat, _ b: CGFloat, _ x: CGFloat) -> CGFloat {
                let u = max(0.0, min(1.0, (x - a) / max(0.0001, b - a)))
                return u * u * (3.0 - 2.0 * u)
            }

            if t < 0.65 {
                // Phase 1 (0.00..0.65s): Real 3D Silver-White Door rises smoothly behind frog & swings wide open on its hinges!
                let pAppear = smoothstep(0.0, 0.30, CGFloat(t))
                let pSwing  = smoothstep(0.24, 0.65, CGFloat(t))
                localAppear = pAppear
                localSwing  = pSwing
                localGlow   = pSwing

                // Frog turns curiously toward the opening silver-white door
                let turnP = smoothstep(0.18, 0.65, CGFloat(t))
                var dYaw = walkInYaw - portalStartYaw
                while dYaw > .pi { dYaw -= 2 * .pi }
                while dYaw < -.pi { dYaw += 2 * .pi }
                yaw = portalStartYaw + dYaw * turnP
                let excited = sin(turnP * .pi)
                sx = 1.0 + 0.04 * excited
                sy = 1.0 - 0.04 * excited
                tArmL = LimbPose(rotX: -0.22 * excited, rotZ: 0.22 * excited)
                tArmR = LimbPose(rotX: -0.22 * excited, rotZ: -0.22 * excited)
            } else if t < 1.38 {
                // Phase 2 (0.65..1.38s): Frog ACTUALLY walks & hops into the open 3D silver-white door (true 3D depth occlusion!)
                let p = CGFloat((t - 0.65) / 0.73)
                let moveP = smoothstep(0.0, 1.0, p)
                localAppear = 1.0
                localSwing  = 1.0
                localGlow   = 1.0

                // 2 cute paw-stepping mini-hops right across the 3D silver threshold into the glowing chamber!
                frogOff = SCNVector3(insideX * moveP, 0, insideZ * moveP)
                hopY = abs(sin(p * .pi * 2.0)) * 9.5
                yaw = walkInYaw
                pitch = 0.08 * sin(p * .pi)
                let step = sin(p * .pi * 6.0)
                tArmL = LimbPose(rotX: -0.52 * step, rotZ: 0.14 * max(0, step), offsetY: 0.016 * max(0, step))
                tArmR = LimbPose(rotX: 0.52 * step, rotZ: -0.14 * max(0, -step), offsetY: 0.016 * max(0, -step))
                // Gently dissolve into radiant silver-white light once deep inside the doorway (p > 0.72)
                pAlpha = 1.0 - smoothstep(0.72, 0.98, p)

                // Simultaneously, open the remote Exit 3D Silver-White Door at the destination Antigravity node!
                if t >= 0.85 {
                    let rt = CGFloat(t - 0.85)
                    remotePos    = portalExitFloorPos
                    remoteAppear = smoothstep(0.0, 0.28, rt)
                    remoteSwing  = smoothstep(0.18, 0.53, rt)
                    remoteGlow   = remoteSwing
                }
            } else {
                // Seamless 1-frame midpoint handoff to destination Antigravity node!
                if !portalHasWarped {
                    portalHasWarped = true
                    if let dest = portalDestLedge {
                        activeLedge = dest
                        let destY = dest.topY + footSinkOffset
                        frogWorldX = portalDestX
                        frogWorldY = destY
                        smoothMinX = dest.walkableMinX
                        smoothMaxX = dest.walkableMaxX
                        smoothTopY = destY
                        hasSmoothRail = true
                        let mid = (dest.walkableMinX + dest.walkableMaxX) * 0.5
                        frogView.facingRight = (portalDestX < mid)
                        smoothYaw = walkOutYaw
                        applyWindowOrigin()
                        refreshMenus()
                    }
                }

                // Remote window now holds the departing Entry 3D Silver-White Door so it swings shut & vanishes smoothly!
                if t < 1.98 {
                    let et = CGFloat(t - 1.38)
                    remotePos    = portalEntryFloorPos
                    remoteSwing  = 1.0 - smoothstep(0.0, 0.36, et)
                    remoteGlow   = remoteSwing
                    remoteAppear = 1.0 - smoothstep(0.32, 0.60, et)
                }

                if t < 2.05 {
                    // Phase 3 (1.38..2.05s): Frog emerges & hops OUT of the open Exit 3D Silver-White Door onto her new node!
                    let p = CGFloat((t - 1.38) / 0.67)
                    let moveP = smoothstep(0.0, 1.0, p)
                    localAppear = 1.0
                    localSwing  = 1.0
                    localGlow   = 1.0

                    frogOff = SCNVector3(insideX * (1.0 - moveP), 0, insideZ * (1.0 - moveP))
                    pAlpha = smoothstep(0.02, 0.28, p)
                    hopY = abs(sin(p * .pi * 2.0)) * 11.0
                    let targetFacing: CGFloat = frogView.facingRight ? 0.66 : -0.66
                    let faceBlend = smoothstep(0.68, 1.0, p)
                    yaw = walkOutYaw + (targetFacing - walkOutYaw) * faceBlend
                    pitch = -0.08 * sin(p * .pi)
                    let step = sin(p * .pi * 6.0)
                    tArmL = LimbPose(rotX: -0.50 * step, rotZ: 0.22 * (1.0 - faceBlend), offsetY: 0.018 * max(0, step))
                    tArmR = LimbPose(rotX: 0.50 * step, rotZ: -0.22 * (1.0 - faceBlend), offsetY: 0.018 * max(0, -step))

                    if p > 0.82 && !portalArrivalWinked {
                        portalArrivalWinked = true
                        accBounceVel = 0.65
                        squashSpringVel = 3.0
                        startWink(fullBlink: false, duration: 0.36, littleHop: false)
                    }
                } else {
                    // Phase 4 (2.05..2.65s): Exit 3D Silver-White Door swings smoothly shut & dissolves behind her!
                    let p = CGFloat(min(1.0, (t - 2.05) / max(0.01, portalDuration - 2.05)))
                    localSwing  = 1.0 - smoothstep(0.0, 0.58, p)
                    localGlow   = localSwing
                    localAppear = 1.0 - smoothstep(0.55, 1.0, p)

                    frogOff = SCNVector3Zero
                    pAlpha = 1.0
                    let settle = sin(p * .pi) * (1.0 - p)
                    sx = 1.0 + 0.055 * settle
                    sy = 1.0 - 0.055 * settle
                    yaw = frogView.facingRight ? 0.66 : -0.66
                }
            }

            let limbLerp = min(1.0, CGFloat(dt) * 16.0)
            blendPose(&curArmL, toward: tArmL, rate: limbLerp)
            blendPose(&curArmR, toward: tArmR, rate: limbLerp)
            frogView.armLPose = curArmL; frogView.armRPose = curArmR
            frogView.portalScale = 1.0
            frogView.portalAlpha = pAlpha
            frogView.portalFrogOffset = frogOff
            frogView.localDoorVisible = (localAppear > 0.01)
            frogView.localDoorPos = SCNVector3(doorOffsetPos.x * dScale, doorOffsetPos.y, doorOffsetPos.z * dScale)
            frogView.localDoorYaw = doorAngleYaw
            frogView.localDoorAppear = localAppear
            frogView.localDoorSwing = localSwing
            frogView.localDoorGlow = localGlow
            frogView.localDoorTime = tAnim
            frogView.hopOffsetY = hopY
            frogView.subpixelY = 0
            frogView.scaleX = sx
            frogView.scaleY = sy
            frogView.yawRadians = yaw
            frogView.lookPitchRadians = pitch
            frogView.tiltRadians = tilt
            frogView.accessoryBounceY = accBouncePos
            frogView.accessoryRoll = -tilt * 1.4
            frogView.accessoryPitch = -pitch * 0.8

            portalFX.updateRemoteDoor(
                worldFloorPos: remotePos,
                frogScaleFactor: dScale,
                doorLocalPos: SCNVector3(doorOffsetPos.x * dScale, doorOffsetPos.y, doorOffsetPos.z * dScale),
                doorYaw: doorAngleYaw,
                appear: remoteAppear,
                swing: remoteSwing,
                glow: remoteGlow,
                time: tAnim,
                frogWindow: window
            )

            applyWindowOrigin()
            frogView.updateVisuals()

            if t >= portalDuration {
                isPortalTraveling = false
                frogView.localDoorVisible = false
                frogView.portalFrogOffset = SCNVector3Zero
                frogView.portalScale = 1.0
                frogView.portalAlpha = 1.0
                portalFX.hideAll()
                smoothYaw = frogView.facingRight ? 0.66 : -0.66
                frogView.updateVisuals()
                refreshMenus()
            }
            return
        }

        // 3. Standing & walking along the active horizontal bar (strictly bounded by its vertical limits!)
        guard let ledge = activeLedge else {
            if let snap = cachedSnapshot {
                resolveActiveLedge(in: snap)
            }
            return
        }

        let targetMinX = ledge.walkableMinX
        let targetMaxX = max(ledge.walkableMinX, ledge.walkableMaxX)
        let targetTopY = ledge.topY + footSinkOffset

        if !hasSmoothRail {
            smoothMinX = targetMinX
            smoothMaxX = targetMaxX
            smoothTopY = targetTopY
            hasSmoothRail = true
        } else {
            let follow = min(1.0, CGFloat(dt) * 20.0)
            smoothMinX += (targetMinX - smoothMinX) * follow
            smoothMaxX += (targetMaxX - smoothMaxX) * follow
            smoothTopY += (targetTopY - smoothTopY) * follow
            if abs(targetTopY - smoothTopY) < 0.3 { smoothTopY = targetTopY }
        }

        let railMinX = smoothMinX
        let railMaxX = max(smoothMinX, smoothMaxX)
        frogWorldY = smoothTopY

        // Clamp strictly inside the horizontal bar's left/right vertical boundaries
        if frogWorldX < railMinX { frogWorldX = railMinX; velocityX = 0 }
        if frogWorldX > railMaxX { frogWorldX = railMaxX; velocityX = 0 }

        // Localized cursor detection zone around the frog (yields back to autonomous roaming if mouse is parked still > 2.5s!)
        let mouse = NSEvent.mouseLocation
        if hypot(mouse.x - lastMousePos.x, mouse.y - lastMousePos.y) > 2.5 {
            lastMousePos = mouse
            lastMouseMoveAt = timeAccum
        }
        let mouseRecentlyMoved = (timeAccum - lastMouseMoveAt) < 2.5
        let frogCenterY = frogWorldY + frogSize * 0.35
        let dxFromFrog = abs(mouse.x - frogWorldX)
        let dyAboveFrog = mouse.y - frogCenterY
        let maxXDist = wasCursorTracking ? (detectRadius * 1.35) : detectRadius
        let maxUpY = wasCursorTracking ? (detectRadius * 0.80) : (detectRadius * 0.65)
        let maxDownY = wasCursorTracking ? (detectRadius * 0.65) : (detectRadius * 0.50)

        let inDetectionZone = (dxFromFrog <= maxXDist) && (dyAboveFrog <= maxUpY) && (dyAboveFrog >= -maxDownY)
        let cursorNearby = !isPaused && inDetectionZone && mouseRecentlyMoved

        // Greeting wink when cursor approaches
        if cursorNearby && !wasCursorTracking && winkTimer <= 0 {
            startWink(fullBlink: false, duration: 0.32, littleHop: false)
        }
        wasCursorTracking = cursorNearby

        var isWalking = false
        var isAtBoundary = false
        var isNearCursor = false

        if cursorNearby {
            // Cursor takes immediate priority over autonomous roaming
            autoWalkTargetX = nil
            autoWalkHopMode = false
            nextAutoActionAt = timeAccum + Double.random(in: 5.0...10.0)

            // If cursor is in the frog's own vertical strip, stop politely beside the pointer (~0.62 * frogSize away)
            // so the frog NEVER walks underneath your cursor and steals clicks meant for Antigravity!
            let cursorAtFrogHeight = (mouse.y >= frogWorldY - 4.0) && (mouse.y <= frogWorldY + fHeight + 10.0)
            let politeGap: CGFloat = cursorAtFrogHeight ? (frogSize * 0.62) : 0.0
            let desiredRawX: CGFloat
            if politeGap > 0 {
                if frogWorldX <= mouse.x {
                    desiredRawX = mouse.x - politeGap
                } else {
                    desiredRawX = mouse.x + politeGap
                }
            } else {
                desiredRawX = mouse.x
            }
            let targetX = min(railMaxX, max(railMinX, desiredRawX))
            let deltaX = targetX - frogWorldX

            if abs(mouse.x - frogWorldX) > 4.0 {
                frogView.facingRight = (mouse.x > frogWorldX)
            }

            // Tiny 4px deadzone so he walks smoothly all the way to your cursor (without stepping under it!)
            if abs(deltaX) > 4.0 && !(cursorAtFrogHeight && abs(mouse.x - frogWorldX) < politeGap + 4.0) {
                isWalking = true
                let dir: CGFloat = deltaX >= 0 ? 1.0 : -1.0
                let desiredSpeed = min(230.0, max(65.0, abs(deltaX) * 3.0))
                let targetVel = dir * desiredSpeed
                velocityX += (targetVel - velocityX) * min(1.0, CGFloat(dt) * 16.0)
                let nextX = frogWorldX + velocityX * CGFloat(dt)

                // Stop cleanly right at the vertical boundary line!
                if nextX <= railMinX {
                    frogWorldX = railMinX
                    velocityX = 0
                    isAtBoundary = true
                } else if nextX >= railMaxX {
                    frogWorldX = railMaxX
                    velocityX = 0
                    isAtBoundary = true
                } else {
                    frogWorldX = nextX
                }
            } else {
                velocityX = 0
                if mouse.x < railMinX - 8 || mouse.x > railMaxX + 8 {
                    isAtBoundary = true
                } else if abs(dyAboveFrog) < 80 {
                    isNearCursor = true
                }
            }
        } else if autoRoamEnabled && !isPaused && activeTrick == nil {
            // Autonomous living-pet roaming: strolls, hops, and explores along the ledge on her own!
            let railSpan = railMaxX - railMinX
            if let rawAutoTarget = autoWalkTargetX {
                let targetX = min(railMaxX, max(railMinX, rawAutoTarget))
                let deltaX = targetX - frogWorldX
                if abs(deltaX) > 5.0 {
                    isWalking = true
                    frogView.facingRight = (deltaX > 0)
                    let dir: CGFloat = deltaX >= 0 ? 1.0 : -1.0
                    let desiredSpeed = min(autoWalkSpeed, max(48.0, abs(deltaX) * 2.2))
                    let targetVel = dir * desiredSpeed
                    velocityX += (targetVel - velocityX) * min(1.0, CGFloat(dt) * 10.0)
                    let nextX = frogWorldX + velocityX * CGFloat(dt)

                    // Playful mini-hop patrol mode!
                    if autoWalkHopMode && tapHopY <= 0.5 && timeAccum >= nextAutoHopAt {
                        tapHopVelocity = 128.0
                        accBounceVel = 0.30
                        nextAutoHopAt = timeAccum + Double.random(in: 0.42...0.56)
                    }

                    if nextX <= railMinX {
                        frogWorldX = railMinX; velocityX = 0
                        autoWalkTargetX = nil; autoWalkHopMode = false
                        nextAutoActionAt = timeAccum + Double.random(in: 4.0...9.0)
                    } else if nextX >= railMaxX {
                        frogWorldX = railMaxX; velocityX = 0
                        autoWalkTargetX = nil; autoWalkHopMode = false
                        nextAutoActionAt = timeAccum + Double.random(in: 4.0...9.0)
                    } else {
                        frogWorldX = nextX
                    }
                } else {
                    // Cozy arrival pause!
                    velocityX *= max(0.0, 1.0 - CGFloat(dt) * 14.0)
                    autoWalkTargetX = nil
                    autoWalkHopMode = false
                    accBounceVel = 0.18
                    if Int.random(in: 0..<3) == 0 && winkTimer <= 0 {
                        startWink(fullBlink: false, duration: 0.34, littleHop: false)
                    }
                    nextAutoActionAt = timeAccum + Double.random(in: 4.2...9.8)
                }
            } else {
                velocityX *= max(0.0, 1.0 - CGFloat(dt) * 16.0)
                if abs(velocityX) > 2.0 {
                    frogWorldX = min(railMaxX, max(railMinX, frogWorldX + velocityX * CGFloat(dt)))
                } else {
                    velocityX = 0
                }

                // Decide next autonomous action!
                if timeAccum >= nextAutoActionAt {
                    let roll = Double.random(in: 0.0...1.0)
                    if autoPortalEnabled && roll < 0.24 {
                        // Traveling Frog! Open a cosmic spatial portal to visit another Antigravity node!
                        beginSpatialPortal()
                    } else if roll < 0.76 && railSpan > 64.0 {
                        // Pick a fresh destination at least 55pt away along the current text box / bubble / node
                        let minJump = min(75.0, railSpan * 0.35)
                        var candidate = CGFloat.random(in: railMinX...railMaxX)
                        for _ in 0..<6 {
                            let c = CGFloat.random(in: railMinX...railMaxX)
                            if abs(c - frogWorldX) >= minJump {
                                candidate = c
                                break
                            }
                        }
                        autoWalkTargetX = candidate
                        autoWalkHopMode = (roll >= 0.56) // Playful mini-hop patrol vs relaxed paw stroll!
                        autoWalkSpeed = autoWalkHopMode ? CGFloat.random(in: 95.0...122.0) : CGFloat.random(in: 76.0...108.0)
                        nextAutoHopAt = timeAccum + 0.12
                    } else if autoTricksEnabled {
                        let idlePool: [FrogTrick] = [.curiousTilt, .waveHello, .stretch, .tippyTaps, .happySpin, .sleepyNap]
                        if let chosen = idlePool.randomElement() {
                            startTrick(chosen)
                        }
                    } else {
                        // Just turn curiously to look the other way
                        frogView.facingRight.toggle()
                        nextAutoActionAt = timeAccum + Double.random(in: 4.0...8.0)
                    }
                }
            }
        } else {
            autoWalkTargetX = nil
            autoWalkHopMode = false
            velocityX *= max(0.0, 1.0 - CGFloat(dt) * 16.0)
            if abs(velocityX) > 2.0 {
                frogWorldX = min(railMaxX, max(railMinX, frogWorldX + velocityX * CGFloat(dt)))
            } else {
                velocityX = 0
            }
        }

        // Cancel idle trick immediately if she starts walking to follow your cursor
        if isWalking && !isAtBoundary {
            activeTrick = nil
        }

        // Autonomous playful idle trick every 16-26 seconds when quietly perched!
        if autoTricksEnabled && activeTrick == nil && !isWalking && !isNearCursor && !isPaused && timeAccum >= nextIdleTrickAt {
            let idlePool: [FrogTrick] = [.curiousTilt, .waveHello, .stretch, .tippyTaps, .sleepyNap]
            if let chosen = idlePool.randomElement() {
                startTrick(chosen)
            }
        }

        // Articulated limb walking / tricks / squash-stretch / eyeball rolling / idle animation
        frogView.subpixelY = 0
        frogView.fallHeightAboveFloor = 0
        let springActive = abs(squashSpringPos) > 0.002 || abs(squashSpringVel) > 0.015
        if springActive {
            let settleAcc = (0.0 - squashSpringPos) * 195.0 - squashSpringVel * 14.5
            squashSpringVel += settleAcc * CGFloat(dt)
            squashSpringPos = max(-0.10, min(0.18, squashSpringPos + squashSpringVel * CGFloat(dt)))
            if abs(squashSpringPos) <= 0.002 && abs(squashSpringVel) <= 0.015 {
                squashSpringPos = 0
                squashSpringVel = 0
            }
        }

        var tArmL = LimbPose(); var tArmR = LimbPose()
        var targetYaw: CGFloat = frogView.facingRight ? 0.66 : -0.66
        var targetPitch: CGFloat = 0.0
        var targetTilt: CGFloat = 0.0
        var accExtraRoll: CGFloat = 0.0
        var accExtraPitch: CGFloat = 0.0
        var trickRunning = false

        if isWalking && !isAtBoundary {
            // Compact front-paw stepping walk gait (implanted hind legs stay cleanly fused!)
            let speedFactor = Double(min(1.45, max(0.75, abs(velocityX) / 135.0)))
            hopPhase += dt * 11.5 * speedFactor
            let sA = CGFloat(sin(hopPhase))
            let sB = CGFloat(sin(hopPhase + .pi))

            tArmL = LimbPose(rotX: -0.46 * sA, rotY: 0.06 * sA, rotZ: 0.12 * max(0, sA), offsetY: 0.015 * max(0, sA), offsetZ: 0.016 * sA)
            tArmR = LimbPose(rotX: -0.46 * sB, rotY: -0.06 * sB, rotZ: -0.12 * max(0, sB), offsetY: 0.015 * max(0, sB), offsetZ: 0.016 * sB)

            // Subtle natural organic waddle step (~2.6 pt) instead of pogo-bouncing!
            let stepLift = abs(CGFloat(sin(hopPhase)))
            frogView.hopOffsetY = stepLift * 2.6 + tapHopY
            frogView.scaleX = 1.0 + (1.0 - stepLift) * 0.025 + squashSpringPos * 0.5
            frogView.scaleY = 1.0 - (1.0 - stepLift) * 0.025 - squashSpringPos * 0.45

            let dirSign: CGFloat = frogView.facingRight ? -1.0 : 1.0
            targetTilt = dirSign * CGFloat(cos(hopPhase) * 0.055)
            targetYaw = frogView.facingRight ? 0.78 : -0.78
            targetPitch = 0.045
            accExtraRoll = -targetTilt * 1.6
            accExtraPitch = 0.06 * stepLift
        } else if let trick = activeTrick {
            trickRunning = true
            trickElapsed += dt
            let dur = trick.duration
            let p = min(1.0, trickElapsed / max(0.01, dur))
            let env = CGFloat(sin(min(1.0, p / 0.15) * .pi * 0.5) * sin(min(1.0, (1.0 - p) / 0.18) * .pi * 0.5))

            frogView.hopOffsetY = max(tapHopY, 0)
            let b = CGFloat(sin(timeAccum * 2.4) * 0.022)
            frogView.scaleX = 1.0 + squashSpringPos + b
            frogView.scaleY = 1.0 - squashSpringPos * 0.92 - b

            switch trick {
            case .waveHello:
                // Face front, lift left paw high beside cheek, wave side-to-side 3 times!
                let wave = CGFloat(sin(trickElapsed * 15.0))
                targetYaw = 0.08 * env + (frogView.facingRight ? 0.66 : -0.66) * (1.0 - env)
                targetPitch = -0.06 * env
                targetTilt = (-0.07 + 0.04 * wave) * env
                tArmL = LimbPose(
                    rotX: -0.35 * env,
                    rotY: 0.15 * env,
                    rotZ: (1.58 + 0.34 * wave) * env,
                    offsetX: 0.055 * env,
                    offsetY: 0.095 * env,
                    offsetZ: 0.040 * env
                )
                tArmR = LimbPose(rotX: 0.10 * env, rotZ: -0.14 * env)
                accExtraRoll = -0.12 * wave * env

            case .happySpin:
                // Joyful hop + full smooth 360° 3D spin with cute tucked paws!
                let baseY: CGFloat = frogView.facingRight ? 0.66 : -0.66
                let easedSpin = CGFloat(p < 0.5 ? 2 * p * p : 1 - pow(-2 * p + 2, 2) / 2)
                smoothYaw = baseY + easedSpin * CGFloat(2.0 * .pi)
                targetYaw = smoothYaw
                targetPitch = -0.08 * env
                tArmL = LimbPose(rotX: -0.20 * env, rotZ: 0.72 * env, offsetY: 0.02 * env)
                tArmR = LimbPose(rotX: -0.20 * env, rotZ: -0.72 * env, offsetY: 0.02 * env)
                accExtraRoll = 0.24 * env
                if p > 0.72 && winkTimer <= 0 {
                    startWink(fullBlink: true, duration: 0.28, littleHop: false)
                }

            case .tippyTaps:
                // Super cute rapid alternating front-paw tippy-taps patting the floor!
                let tapA = max(0, CGFloat(sin(trickElapsed * 22.0)))
                let tapB = max(0, CGFloat(sin(trickElapsed * 22.0 + .pi)))
                targetYaw = 0.0 * env + (frogView.facingRight ? 0.66 : -0.66) * (1.0 - env)
                targetTilt = CGFloat(sin(trickElapsed * 11.0) * 0.05) * env
                tArmL = LimbPose(rotX: -0.58 * tapA * env, rotZ: 0.16 * tapA * env, offsetY: 0.028 * tapA * env, offsetZ: 0.018 * tapA * env)
                tArmR = LimbPose(rotX: -0.58 * tapB * env, rotZ: -0.16 * tapB * env, offsetY: 0.028 * tapB * env, offsetZ: 0.018 * tapB * env)
                frogView.hopOffsetY = (tapA + tapB) * 1.6 * env
                accExtraPitch = 0.10 * (tapA + tapB) * env

            case .stretch:
                // Cozy cute wiggle & plush squish (no leg extension!)
                let wig = CGFloat(sin(trickElapsed * 9.0))
                targetYaw = (frogView.facingRight ? 0.56 : -0.56)
                targetPitch = 0.08 * env
                targetTilt = 0.08 * wig * env
                frogView.scaleX = 1.0 + 0.08 * env
                frogView.scaleY = 1.0 - 0.08 * env
                tArmL = LimbPose(rotX: -0.35 * env, rotZ: (0.16 + 0.10 * wig) * env)
                tArmR = LimbPose(rotX: -0.35 * env, rotZ: (-0.16 + 0.10 * wig) * env)
                frogView.winkAmount = max(frogView.winkAmount, 0.85 * env)
                frogView.farEyeBlink = max(frogView.farEyeBlink, 0.85 * env)

            case .curiousTilt:
                // Curious head-tilt left then right with tiny paw fidgets (no eyeball rolling!)
                let side: CGFloat = p < 0.5 ? 1.0 : -1.0
                let subP = p < 0.5 ? (p * 2.0) : ((p - 0.5) * 2.0)
                let subEnv = CGFloat(sin(subP * .pi))
                targetYaw = 0.0 * env + (frogView.facingRight ? 0.66 : -0.66) * (1.0 - env)
                targetTilt = side * 0.22 * subEnv
                tArmL = LimbPose(rotX: -0.22 * subEnv, rotZ: 0.18 * subEnv)
                tArmR = LimbPose(rotX: -0.22 * subEnv, rotZ: -0.18 * subEnv)
                accExtraRoll = -targetTilt * 1.4

            case .sleepyNap:
                // Peaceful cozy nap with closed ⌒ ⌒ eyes, deep slow breathing, tucked limbs!
                let breath = CGFloat(sin(trickElapsed * 2.2))
                targetYaw = (frogView.facingRight ? 0.45 : -0.45)
                targetPitch = (0.11 + 0.025 * breath) * env
                frogView.scaleX = 1.0 + (0.055 + 0.035 * breath) * env
                frogView.scaleY = 1.0 - (0.060 + 0.035 * breath) * env
                tArmL = LimbPose(rotX: 0.18 * env, rotZ: -0.10 * env)
                tArmR = LimbPose(rotX: 0.18 * env, rotZ: 0.10 * env)
                frogView.winkAmount = max(frogView.winkAmount, 1.0 * env)
                frogView.farEyeBlink = max(frogView.farEyeBlink, 1.0 * env)
            }

            if trickElapsed >= dur {
                activeTrick = nil
                if trick == .happySpin {
                    // Normalize smoothYaw cleanly back to [-pi, pi]
                    smoothYaw = frogView.facingRight ? 0.66 : -0.66
                    squashSpringVel = 2.4
                } else if trick == .sleepyNap {
                    tapHopVelocity = 115.0 // Cute perk-up wake hop!
                    accBounceVel = 0.45
                }
            }
        } else {
            hopPhase = 0
            frogView.hopOffsetY = max(0, frogView.hopOffsetY * max(0.0, 1.0 - CGFloat(dt) * 16.0))
            frogView.hopOffsetY = max(frogView.hopOffsetY, tapHopY)

            if springActive {
                // Silky jelly-settle right after landing (merges smoothly into idle breathing!)
                let b = CGFloat(sin(timeAccum * 2.1) * 0.022)
                frogView.scaleX = 1.0 + squashSpringPos + b
                frogView.scaleY = 1.0 - squashSpringPos * 0.92 - b
            } else if isNearCursor {
                // Excited near-cursor posture: live eyeball tracking + subtle happy paw patting!
                let w = sin(timeAccum * 7.0)
                frogView.scaleX = 1.0 + CGFloat(w * 0.03)
                frogView.scaleY = 1.0 - CGFloat(w * 0.03)
                targetTilt = CGFloat(sin(timeAccum * 4.5) * 0.04)

                let relX = max(-1.0, min(1.0, (mouse.x - frogWorldX) / 75.0))
                let relY = max(-1.0, min(1.0, (mouse.y - (frogWorldY + frogSize * 0.45)) / 90.0))
                targetYaw = relX * 0.62
                targetPitch = -relY * 0.13

                let tap = max(0, CGFloat(sin(timeAccum * 11.0)))
                tArmL = LimbPose(rotX: -0.28 * tap, rotZ: 0.10 * tap, offsetY: 0.015 * tap)
                tArmR = LimbPose(rotX: -0.28 * (1.0 - tap), rotZ: -0.10 * (1.0 - tap), offsetY: 0.015 * (1.0 - tap))
            } else {
                let b = sin(timeAccum * 2.1)
                frogView.scaleX = 1.0 + CGFloat(b * 0.022)
                frogView.scaleY = 1.0 - CGFloat(b * 0.022)
            }
        }

        // Smooth interpolation for body orientation, articulated front paws, & accessory flutter
        let turnLerp = min(1.0, CGFloat(dt) * 10.5)
        let limbLerp = min(1.0, CGFloat(dt) * 14.0)
        let yawDelta = abs(targetYaw - smoothYaw)

        if activeTrick != .happySpin {
            smoothYaw += (targetYaw - smoothYaw) * turnLerp
        }
        smoothPitch += (targetPitch - smoothPitch) * turnLerp
        smoothTilt += (targetTilt - smoothTilt) * turnLerp

        blendPose(&curArmL, toward: tArmL, rate: limbLerp)
        blendPose(&curArmR, toward: tArmR, rate: limbLerp)

        frogView.yawRadians = smoothYaw
        frogView.lookPitchRadians = smoothPitch
        frogView.tiltRadians = smoothTilt
        frogView.armLPose = curArmL; frogView.armRPose = curArmR
        frogView.accessoryBounceY = accBouncePos
        frogView.accessoryRoll = accExtraRoll - smoothTilt * 0.8
        frogView.accessoryPitch = accExtraPitch - smoothPitch * 0.5

        applyWindowOrigin()
        let accActive = abs(accBouncePos) > 0.001 || abs(accBounceVel) > 0.01
        let isActiveMotion = isWalking || isNearCursor || trickRunning || winkTimer > 0 || tapHopY > 0.1 || landingSquash > 0.01 || springActive || accActive || yawDelta > 0.01
        if isActiveMotion {
            idleFrameCounter = 0
            frogView.updateVisuals()
        } else {
            idleFrameCounter += 1
            if idleFrameCounter % 4 == 0 {
                frogView.updateVisuals()
            }
        }
    }

    private func applyWindowOrigin() {
        let origin = NSPoint(
            x: round(frogWorldX - windowBoxSize / 2.0),
            y: round(frogWorldY - PortalEffectController.groundY)
        )
        if window.frame.origin != origin {
            window.setFrameOrigin(origin)
        }
    }
}

// MARK: - Entry Point

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = FrogBuddyApp()
app.delegate = delegate
app.run()
