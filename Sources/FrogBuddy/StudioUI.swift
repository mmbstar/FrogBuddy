import AppKit
import Combine
import ModelIO
import SceneKit
import SceneKit.ModelIO
import SwiftUI

// MARK: - Observable State Bridge (Synced Live with FrogBuddyApp)

final class FrogSettingsModel: ObservableObject {
    @Published var frogSize: Double = 62.0
    @Published var detectRadius: Double = 150.0
    @Published var use3DMode: Bool = true
    @Published var selectedAccessory: FrogAccessory = .ribbon
    @Published var walkingEnabled: Bool = true
    @Published var onlyOverAntigravity: Bool = true
    @Published var autoRoamEnabled: Bool = true
    @Published var autoTricksEnabled: Bool = true
    @Published var autoPortalEnabled: Bool = true
    @Published var statusText: String = "Perched on Text Box"
    @Published var hasAccessibility: Bool = true
    @Published var previewPulseNonce: Int = 0
    @Published var previewTrick: FrogTrick? = nil
    @Published var selectedSection: StudioSection? = .appearance
    @Published var hoveredAcc: FrogAccessory? = nil
    @Published var hoveredTrick: String? = nil

    var onApplySettings: (() -> Void)?
    var onPlayTrick: ((FrogTrick) -> Void)?
    var onWink: (() -> Void)?
    var onSpatialPortal: (() -> Void)?
    var onDropToTextBox: (() -> Void)?
    var onOpenAccessibility: (() -> Void)?
    var onQuit: (() -> Void)?
}

// MARK: - Live Interactive 3D Turntable Preview inside FrogBuddy Settings

final class StudioPreviewSCNView: SCNView {
    var onDragDeltaX: ((CGFloat) -> Void)?
    private var lastDragX: CGFloat = 0

    override func mouseDown(with event: NSEvent) {
        lastDragX = event.locationInWindow.x
    }

    override func mouseDragged(with event: NSEvent) {
        let cur = event.locationInWindow.x
        let dx = cur - lastDragX
        lastDragX = cur
        onDragDeltaX?(dx)
    }
}

struct StudioFrogPreviewView: NSViewRepresentable {
    var selectedAccessory: FrogAccessory
    var use3DMode: Bool
    var pulseNonce: Int
    var previewTrick: FrogTrick?

    final class Coordinator {
        var pivot: SCNNode?
        var root: SCNNode?
        var armL: SCNNode?
        var armR: SCNNode?
        var accessoryNodes: [FrogAccessory: SCNNode] = [:]
        var eyeLeftMat: SCNMaterial?
        var eyeRightMat: SCNMaterial?
        var openEyeTex: NSImage?
        var winkEyeTex: NSImage?
        var userYaw: CGFloat = -0.46
        var animTimer: Timer?
        var tAccum: Double = 0
        var lastPulse: Int = -1
        var activeAnim: FrogTrick? = nil
        var animElapsed: Double = 0
        let armLOrigin = SCNVector3(0.270, 0.098, 0.258)
        let armROrigin = SCNVector3(-0.270, 0.098, 0.258)

        deinit {
            animTimer?.invalidate()
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    private func makeStudioEyeTex(closed: Bool) -> NSImage {
        let sz = 256
        let img = NSImage(size: NSSize(width: sz, height: sz))
        img.lockFocus()
        defer { img.unlockFocus() }
        guard let ctx = NSGraphicsContext.current?.cgContext else { return img }
        ctx.setAllowsAntialiasing(true)
        let w = CGFloat(sz), h = CGFloat(sz)
        let cs = CGColorSpaceCreateDeviceRGB()
        let colors = [
            NSColor(calibratedRed: 0.145, green: 0.165, blue: 0.045, alpha: 1.0).cgColor,
            NSColor(calibratedRed: 0.095, green: 0.110, blue: 0.024, alpha: 1.0).cgColor,
            NSColor(calibratedRed: 0.062, green: 0.072, blue: 0.014, alpha: 1.0).cgColor,
        ] as CFArray
        if let g = CGGradient(colorsSpace: cs, colors: colors, locations: [0.0, 0.55, 1.0]) {
            ctx.drawRadialGradient(g, startCenter: CGPoint(x: w * 0.45, y: h * 0.36), startRadius: 0,
                                   endCenter: CGPoint(x: w * 0.5, y: h * 0.5), endRadius: w * 0.54, options: [.drawsAfterEndLocation])
        }
        if closed {
            ctx.setFillColor(NSColor(calibratedRed: 0.67, green: 0.78, blue: 0.38, alpha: 1.0).cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            let arc = CGMutablePath()
            let cy = h * 0.48
            arc.move(to: CGPoint(x: w * 0.20, y: cy - h * 0.05))
            arc.addQuadCurve(to: CGPoint(x: w * 0.80, y: cy - h * 0.05), control: CGPoint(x: w * 0.50, y: cy + h * 0.16))
            ctx.addPath(arc)
            ctx.setStrokeColor(NSColor(calibratedRed: 0.22, green: 0.28, blue: 0.09, alpha: 0.92).cgColor)
            ctx.setLineWidth(w * 0.075)
            ctx.setLineCap(.round)
            ctx.strokePath()
        }
        return img
    }

    private func loadPart(_ name: String, texName: String?, isEye: Bool, openTex: NSImage) -> (SCNNode, SCNMaterial?)? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "obj", subdirectory: "frog_parts") else { return nil }
        let asset = MDLAsset(url: url)
        let sc = SCNScene(mdlAsset: asset)
        let tex: NSImage? = texName.flatMap { fn in
            let stem = (fn as NSString).deletingPathExtension
            let ext = (fn as NSString).pathExtension
            guard let turl = Bundle.main.url(forResource: stem, withExtension: ext, subdirectory: "frog_parts") else { return nil }
            return NSImage(contentsOf: turl)
        }
        let container = SCNNode()
        var matRef: SCNMaterial? = nil

        func walk(_ node: SCNNode) {
            for c in node.childNodes { walk(c) }
            guard let geom = node.geometry else { return }
            if geom.materials.count > 1,
               let outIdx = geom.materials.firstIndex(where: { ($0.name ?? "").lowercased().contains("outline") }) {
                let outGeom = SCNGeometry(sources: geom.sources, elements: [geom.elements[outIdx]])
                let outMat = SCNMaterial()
                outMat.lightingModel = .constant
                outMat.diffuse.contents = NSColor(calibratedWhite: 1.0, alpha: 1.0)
                outMat.isDoubleSided = true
                outMat.readsFromDepthBuffer = false
                outMat.writesToDepthBuffer = false
                outGeom.materials = [outMat]
                let outNode = SCNNode(geometry: outGeom)
                outNode.renderingOrder = -10

                var keptE: [SCNGeometryElement] = []
                var keptM: [SCNMaterial] = []
                for i in 0..<geom.elements.count where i != outIdx {
                    keptE.append(geom.elements[i])
                    keptM.append(geom.materials[i])
                }
                let mainGeom = SCNGeometry(sources: geom.sources, elements: keptE)
                mainGeom.materials = keptM
                node.geometry = mainGeom
                node.renderingOrder = 0
                node.addChildNode(outNode)
            }
            for mat in (node.geometry?.materials ?? []) {
                if (mat.name ?? "").lowercased().contains("outline") { continue }
                node.renderingOrder = 0
                mat.writesToDepthBuffer = true
                mat.readsFromDepthBuffer = true
                mat.lightingModel = .lambert
                if isEye {
                    mat.diffuse.contents = openTex
                    mat.emission.contents = openTex
                    mat.emission.intensity = 0.42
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
                matRef = mat
            }
        }
        walk(sc.rootNode)
        for c in sc.rootNode.childNodes { container.addChildNode(c) }
        return (container, matRef)
    }

    func makeNSView(context: Context) -> StudioPreviewSCNView {
        let sv = StudioPreviewSCNView(frame: NSRect(x: 0, y: 0, width: 340, height: 156), options: [
            SCNView.Option.preferredRenderingAPI.rawValue: SCNRenderingAPI.metal.rawValue
        ])
        sv.wantsLayer = true
        sv.backgroundColor = .clear
        sv.layer?.backgroundColor = NSColor.clear.cgColor
        sv.antialiasingMode = .multisampling4X
        sv.rendersContinuously = false
        sv.autoenablesDefaultLighting = false

        let scene = SCNScene()
        scene.background.contents = NSColor.clear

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

        let openTex = makeStudioEyeTex(closed: false)
        let winkTex = makeStudioEyeTex(closed: true)
        context.coordinator.openEyeTex = openTex
        context.coordinator.winkEyeTex = winkTex

        let root = SCNNode()
        let pivot = SCNNode()

        if let (torso, _) = loadPart("torso", texName: "torso_albedo.png", isEye: false, openTex: openTex),
           let (el, elMat) = loadPart("eye_l", texName: nil, isEye: true, openTex: openTex),
           let (er, erMat) = loadPart("eye_r", texName: nil, isEye: true, openTex: openTex),
           let (al, _) = loadPart("arm_l", texName: "arm_l_albedo.png", isEye: false, openTex: openTex),
           let (ar, _) = loadPart("arm_r", texName: "arm_r_albedo.png", isEye: false, openTex: openTex) {
            pivot.addChildNode(torso)
            let elB = SCNNode(); elB.position = SCNVector3(0.362, 0.616, 0.482); elB.eulerAngles = SCNVector3(0, CGFloat(30.0 * .pi / 180.0), 0); elB.addChildNode(el); pivot.addChildNode(elB)
            let erB = SCNNode(); erB.position = SCNVector3(-0.362, 0.616, 0.482); erB.eulerAngles = SCNVector3(0, CGFloat(-30.0 * .pi / 180.0), 0); erB.addChildNode(er); pivot.addChildNode(erB)
            al.position = context.coordinator.armLOrigin; pivot.addChildNode(al)
            ar.position = context.coordinator.armROrigin; pivot.addChildNode(ar)
            context.coordinator.armL = al
            context.coordinator.armR = ar
            context.coordinator.eyeLeftMat = elMat
            context.coordinator.eyeRightMat = erMat

            let accSpec: [(FrogAccessory, String, String, SCNVector3)] = [
                (.ribbon,  "acc_ribbon",  "acc_ribbon_albedo.png",  SCNVector3(0.140, 0.942, 0.115)),
                (.sprout,  "acc_sprout",  "acc_sprout_albedo.png",  SCNVector3(0.000, 0.955, 0.030)),
                (.leafHat, "acc_leafhat", "acc_leafhat_albedo.png", SCNVector3(0.000, 0.958, 0.015)),
                (.crown,   "acc_crown",   "acc_crown_albedo.png",   SCNVector3(0.000, 0.952, 0.040)),
            ]
            for (acc, pn, tn, pos) in accSpec {
                if let (node, _) = loadPart(pn, texName: tn, isEye: false, openTex: openTex) {
                    node.position = pos
                    node.isHidden = (acc != selectedAccessory)
                    pivot.addChildNode(node)
                    context.coordinator.accessoryNodes[acc] = node
                }
            }
        }

        root.addChildNode(pivot)
        scene.rootNode.addChildNode(root)
        context.coordinator.root = root
        context.coordinator.pivot = pivot

        let cam = SCNNode()
        cam.camera = SCNCamera()
        cam.camera?.fieldOfView = 30
        cam.position = SCNVector3(0, 0.88, 3.05)
        cam.look(at: SCNVector3(0, 0.50, 0.0))
        scene.rootNode.addChildNode(cam)

        sv.scene = scene
        sv.pointOfView = cam

        let coord = context.coordinator
        sv.onDragDeltaX = { dx in
            coord.userYaw += dx * 0.014
        }

        coord.animTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak sv] _ in
            guard let sv = sv, sv.window?.isVisible == true else { return }
            coord.tAccum += 1.0 / 30.0
            let b = CGFloat(sin(coord.tAccum * 2.4) * 0.022)
            var sx: CGFloat = 1.0 + b
            var sy: CGFloat = 1.0 - b
            var yaw: CGFloat = coord.userYaw + CGFloat(sin(coord.tAccum * 0.8) * 0.08)
            var pitch: CGFloat = 0
            var roll: CGFloat = 0
            var alRot = SCNVector3Zero
            var arRot = SCNVector3Zero
            var alOff = SCNVector3Zero
            var closeL = false
            var closeR = false

            if let trick = coord.activeAnim {
                coord.animElapsed += 1.0 / 30.0
                let p = min(1.0, coord.animElapsed / max(0.2, trick.duration))
                let env = CGFloat(sin(min(1.0, p / 0.16) * .pi * 0.5) * sin(min(1.0, (1.0 - p) / 0.18) * .pi * 0.5))
                switch trick {
                case .waveHello:
                    let w = CGFloat(sin(coord.animElapsed * 15.0))
                    yaw = 0.06 * env + coord.userYaw * (1.0 - env)
                    roll = (-0.06 + 0.04 * w) * env
                    alRot = SCNVector3(-0.35 * env, 0.15 * env, (1.58 + 0.34 * w) * env)
                    alOff = SCNVector3(0.055 * env, 0.095 * env, 0.040 * env)
                    closeL = p > 0.12 && p < 0.65
                case .happySpin:
                    let e = CGFloat(p < 0.5 ? 2 * p * p : 1 - pow(-2 * p + 2, 2) / 2)
                    yaw = coord.userYaw + e * CGFloat(2.0 * .pi)
                    alRot = SCNVector3(-0.20 * env, 0, 0.72 * env)
                    arRot = SCNVector3(-0.20 * env, 0, -0.72 * env)
                    closeL = p > 0.72; closeR = p > 0.72
                case .tippyTaps:
                    let tA = max(0, CGFloat(sin(coord.animElapsed * 22.0)))
                    let tB = max(0, CGFloat(sin(coord.animElapsed * 22.0 + .pi)))
                    yaw = 0.0 * env + coord.userYaw * (1.0 - env)
                    alRot = SCNVector3(-0.55 * tA * env, 0, 0.16 * tA * env)
                    arRot = SCNVector3(-0.55 * tB * env, 0, -0.16 * tB * env)
                case .stretch:
                    let w = CGFloat(sin(coord.animElapsed * 9.0))
                    pitch = 0.08 * env; roll = 0.08 * w * env
                    sx = 1.0 + 0.08 * env; sy = 1.0 - 0.08 * env
                    closeL = env > 0.4; closeR = env > 0.4
                case .curiousTilt:
                    let side: CGFloat = p < 0.5 ? 1.0 : -1.0
                    let sp = p < 0.5 ? p * 2.0 : (p - 0.5) * 2.0
                    roll = side * 0.22 * CGFloat(sin(sp * .pi))
                    yaw = 0.0 * env + coord.userYaw * (1.0 - env)
                case .sleepyNap:
                    pitch = 0.10 * env
                    sx = 1.0 + 0.06 * env; sy = 1.0 - 0.06 * env
                    closeL = env > 0.2; closeR = env > 0.2
                }
                if coord.animElapsed >= trick.duration {
                    coord.activeAnim = nil
                }
            }

            coord.root?.scale = SCNVector3(sx, sy, sx)
            coord.pivot?.eulerAngles = SCNVector3(pitch, yaw, roll)
            coord.armL?.eulerAngles = alRot
            coord.armR?.eulerAngles = arRot
            coord.armL?.position = SCNVector3(coord.armLOrigin.x + alOff.x, coord.armLOrigin.y + alOff.y, coord.armLOrigin.z + alOff.z)
            let lTex = closeL ? coord.winkEyeTex : coord.openEyeTex
            let rTex = closeR ? coord.winkEyeTex : coord.openEyeTex
            coord.eyeLeftMat?.diffuse.contents = lTex; coord.eyeLeftMat?.emission.contents = lTex
            coord.eyeRightMat?.diffuse.contents = rTex; coord.eyeRightMat?.emission.contents = rTex
            sv.setNeedsDisplay(sv.bounds)
        }
        return sv
    }

    func updateNSView(_ nsView: StudioPreviewSCNView, context: Context) {
        let coord = context.coordinator
        for (acc, node) in coord.accessoryNodes {
            node.isHidden = (acc != selectedAccessory)
        }
        if pulseNonce != coord.lastPulse {
            coord.lastPulse = pulseNonce
            coord.activeAnim = previewTrick
            coord.animElapsed = 0
        }
        nsView.setNeedsDisplay(nsView.bounds)
    }

    static func dismantleNSView(_ nsView: StudioPreviewSCNView, coordinator: Coordinator) {
        coordinator.animTimer?.invalidate()
        coordinator.animTimer = nil
    }
}

// MARK: - Apple macOS HIG Settings Interface (System Settings Two-Column Sidebar + Grouped Form)

enum StudioSection: String, CaseIterable, Identifiable {
    case appearance = "Appearance"
    case animations = "Animations"
    case behavior   = "Behavior"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .appearance: return "sparkles"
        case .animations: return "hand.wave.fill"
        case .behavior:   return "slider.horizontal.3"
        }
    }

    var badgeColor: Color {
        switch self {
        case .appearance: return Color(red: 0.56, green: 0.72, blue: 0.28) // Frog Pistachio
        case .animations: return Color(red: 0.90, green: 0.48, blue: 0.60) // Pastel Ribbon Pink
        case .behavior:   return Color(red: 0.25, green: 0.56, blue: 0.94) // Apple System Blue
        }
    }
}

struct FrogStudioView: View {
    @ObservedObject var model: FrogSettingsModel

    private let frogAccent = Color(red: 0.62, green: 0.75, blue: 0.34)
    private let ribbonPink = Color(red: 0.94, green: 0.57, blue: 0.68)

    private var appIconImage: NSImage? {
        if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns") {
            return NSImage(contentsOf: url)
        }
        return NSApp.applicationIconImage
    }

    var body: some View {
        NavigationSplitView(columnVisibility: .constant(.all)) {
            sidebarContent
                .navigationSplitViewColumnWidth(min: 176, ideal: 184, max: 196)
        } detail: {
            detailContent
                .frame(minWidth: 388, idealWidth: 400)
                .navigationTitle(model.selectedSection?.rawValue ?? "Appearance")
                .toolbar {
                    ToolbarItemGroup(placement: .primaryAction) {
                        Button(action: { model.onSpatialPortal?() }) {
                            Label("Spatial Portal", systemImage: "hurricane")
                        }
                        .help("Open a cosmic spatial portal to teleport to another Antigravity node")

                        Button(action: { model.onDropToTextBox?() }) {
                            Label("Drop to Text Box", systemImage: "arrow.down.to.line")
                        }
                        .help("Drop FrogBuddy back onto Antigravity's text box")
                    }
                }
        }
        .navigationSplitViewStyle(.balanced)
        .frame(width: 590, height: 486)
        .tint(frogAccent)
    }

    // MARK: Native macOS Translucent Sidebar (System Settings Style)
    private var sidebarContent: some View {
        VStack(spacing: 0) {
            // App Identity Header (Apple HIG Settings Profile Card)
            HStack(spacing: 10) {
                if let icon = appIconImage {
                    Image(nsImage: icon)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 38, height: 38)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("FrogBuddy")
                        .font(.system(.headline, design: .default))
                        .foregroundStyle(.primary)
                    HStack(spacing: 5) {
                        Circle()
                            .fill(model.hasAccessibility ? Color.green : Color.orange)
                            .frame(width: 6, height: 6)
                        Text(model.hasAccessibility ? "Live Tracking" : "Setup Needed")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.top, 8)
            .padding(.bottom, 12)

            List(StudioSection.allCases, selection: $model.selectedSection) { section in
                Label {
                    Text(section.rawValue)
                        .font(.system(.body))
                } icon: {
                    ZStack {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(section.badgeColor.gradient)
                            .frame(width: 22, height: 22)
                        Image(systemName: section.symbol)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                }
                .tag(section)
            }
            .listStyle(.sidebar)

            Divider()

            HStack {
                Button(role: .destructive, action: { model.onQuit?() }) {
                    Label("Quit FrogBuddy", systemImage: "power")
                        .font(.callout)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
    }

    // MARK: Detail Pane Router
    @ViewBuilder
    private var detailContent: some View {
        switch model.selectedSection ?? .appearance {
        case .appearance:
            appearancePane
        case .animations:
            animationsPane
        case .behavior:
            behaviorPane
        }
    }

    // MARK: Shared Live 3D Stage Header (Apple Materials + Soft Radial Glow)
    private var livePreviewStage: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(.quaternary.opacity(0.45))
                .overlay(
                    RadialGradient(
                        colors: [frogAccent.opacity(0.20), Color.accentColor.opacity(0.05), .clear],
                        center: .center,
                        startRadius: 6,
                        endRadius: 115
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                )

            if model.use3DMode {
                StudioFrogPreviewView(
                    selectedAccessory: model.selectedAccessory,
                    use3DMode: model.use3DMode,
                    pulseNonce: model.previewPulseNonce,
                    previewTrick: model.previewTrick
                )
                .frame(height: 146)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else {
                VStack(spacing: 6) {
                    if let url = Bundle.main.url(forResource: "frog", withExtension: "png"),
                       let img = NSImage(contentsOf: url) {
                        Image(nsImage: img)
                            .resizable()
                            .scaledToFit()
                            .frame(height: 92)
                    }
                    Text("2D Classic Sprite")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            VStack {
                Spacer()
                HStack {
                    Text(model.statusText)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(.ultraThinMaterial, in: Capsule())
                    Spacer()
                    if model.use3DMode {
                        Label("Drag to Spin", systemImage: "rotate.3d")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(.ultraThinMaterial, in: Capsule())
                    }
                }
                .padding(8)
            }
        }
        .frame(height: 150)
    }

    // MARK: 1. Appearance & Wardrobe Pane (Apple HIG Grouped Form)
    private var appearancePane: some View {
        Form {
            Section {
                livePreviewStage
                    .listRowInsets(EdgeInsets(top: 6, leading: 6, bottom: 6, trailing: 6))
            }

            Section("Rendering Style") {
                Picker("Model Style", selection: $model.use3DMode) {
                    Text("2.5D 3D Frog").tag(true)
                    Text("2D Classic").tag(false)
                }
                .pickerStyle(.segmented)
                .onChange(of: model.use3DMode) { model.onApplySettings?() }

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Frog Size")
                        Spacer()
                        Text("\(Int(round(model.frogSize))) pt")
                            .font(.callout.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Slider(value: $model.frogSize, in: 42...96, step: 2)
                        .onChange(of: model.frogSize) { model.onApplySettings?() }
                }
            }

            Section("Wardrobe Accessory") {
                HStack(spacing: 8) {
                    accessoryButton(.ribbon,  symbol: "gift.fill",         label: "Ribbon",   tint: ribbonPink)
                    accessoryButton(.sprout,  symbol: "leaf.fill",         label: "Sprout",   tint: frogAccent)
                    accessoryButton(.leafHat, symbol: "drop.fill",         label: "Lily Hat", tint: Color(red: 0.34, green: 0.68, blue: 0.42))
                    accessoryButton(.crown,   symbol: "crown.fill",        label: "Crown",    tint: Color(red: 0.92, green: 0.72, blue: 0.22))
                    accessoryButton(.none,    symbol: "circle.slash",      label: "None",     tint: .secondary)
                }
                .padding(.vertical, 2)
                .disabled(!model.use3DMode)
                .opacity(model.use3DMode ? 1.0 : 0.45)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

    private func accessoryButton(_ acc: FrogAccessory, symbol: String, label: String, tint: Color) -> some View {
        let selected = (model.selectedAccessory == acc)
        let hovered = (model.hoveredAcc == acc)
        return Button(action: {
            withAnimation(.snappy(duration: 0.2)) {
                model.selectedAccessory = acc
            }
            model.onApplySettings?()
        }) {
            VStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(selected ? tint : .secondary)
                Text(label)
                    .font(.caption2.weight(selected ? .semibold : .regular))
                    .foregroundStyle(selected ? .primary : .secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(selected ? tint.opacity(0.16) : (hovered ? Color.primary.opacity(0.06) : Color.primary.opacity(0.03)))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(selected ? tint.opacity(0.75) : Color.primary.opacity(0.07), lineWidth: selected ? 1.5 : 1)
                    )
            )
        }
        .buttonStyle(.plain)
        .onHover { isHov in model.hoveredAcc = isHov ? acc : nil }
    }

    // MARK: 2. Animations Pane (Apple HIG Grouped Form)
    private var animationsPane: some View {
        let cols = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]
        return Form {
            Section {
                livePreviewStage
                    .listRowInsets(EdgeInsets(top: 6, leading: 6, bottom: 6, trailing: 6))
            }

            Section("Traveling Frog") {
                Button(action: {
                    model.previewTrick = .happySpin
                    model.previewPulseNonce += 1
                    model.onSpatialPortal?()
                }) {
                    HStack(spacing: 11) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [Color(red: 0.14, green: 0.28, blue: 0.58), Color(red: 0.34, green: 0.72, blue: 0.96)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                                .frame(width: 30, height: 30)
                            Image(systemName: "hurricane")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(.white)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Open 3D Spatial Door")
                                .font(.callout.weight(.semibold))
                                .foregroundStyle(.primary)
                            Text("Open a 3D silver-white door and walk to another Antigravity node")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.vertical, 3)
                }
                .buttonStyle(.plain)
            }

            Section("Play Animation") {
                LazyVGrid(columns: cols, spacing: 8) {
                    actionTile(id: "wink", symbol: "eye.fill", title: "Quick Wink", subtitle: "Cute wink & mini hop") {
                        model.previewTrick = .waveHello
                        model.previewPulseNonce += 1
                        model.onWink?()
                    }
                    actionTile(id: "wave", symbol: "hand.wave.fill", title: "Wave Hello", subtitle: "Lift paw & greet") {
                        trigger(.waveHello)
                    }
                    actionTile(id: "spin", symbol: "arrow.triangle.2.circlepath", title: "Happy 360° Spin", subtitle: "Joyful twirl & blink") {
                        trigger(.happySpin)
                    }
                    actionTile(id: "taps", symbol: "pawprint.fill", title: "Tippy-Taps", subtitle: "Alternating paw pats") {
                        trigger(.tippyTaps)
                    }
                    actionTile(id: "wiggle", symbol: "sparkles", title: "Cozy Wiggle", subtitle: "Happy plush squish") {
                        trigger(.stretch)
                    }
                    actionTile(id: "tilt", symbol: "questionmark.circle.fill", title: "Curious Tilt", subtitle: "Playful head tilt") {
                        trigger(.curiousTilt)
                    }
                    actionTile(id: "nap", symbol: "moon.zzz.fill", title: "Cozy Nap", subtitle: "Peaceful closed eyes") {
                        trigger(.sleepyNap)
                    }
                }
                .padding(.vertical, 2)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

    private func trigger(_ trick: FrogTrick) {
        model.previewTrick = trick
        model.previewPulseNonce += 1
        model.onPlayTrick?(trick)
    }

    private func actionTile(id: String, symbol: String, title: String, subtitle: String, action: @escaping () -> Void) -> some View {
        let hovered = (model.hoveredTrick == id)
        return Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(frogAccent)
                    .frame(width: 24, height: 24)
                    .background(frogAccent.opacity(0.14), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(hovered ? Color.primary.opacity(0.08) : Color.primary.opacity(0.035))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(Color.primary.opacity(hovered ? 0.14 : 0.07), lineWidth: 1)
                    )
            )
        }
        .buttonStyle(.plain)
        .onHover { isHov in model.hoveredTrick = isHov ? id : nil }
    }

    // MARK: 3. Behavior & Permissions Pane (Apple HIG Grouped Form)
    private var behaviorPane: some View {
        Form {
            if !model.hasAccessibility {
                Section("Auto-Fit Permission") {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.title3)
                            .foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Accessibility Permission Required")
                                .font(.callout.weight(.semibold))
                            Text("Enable FrogBuddy in System & App Protection Override to adapt live to text box & bubbles.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Open Settings…") {
                            model.onOpenAccessibility?()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                    .padding(.vertical, 2)
                }
            }

            Section("Interaction") {
                Toggle(isOn: $model.walkingEnabled) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Follow Cursor")
                        Text("Walk along the text box or message bubble toward nearby pointer.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .onChange(of: model.walkingEnabled) { model.onApplySettings?() }

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Cursor Wake Radius")
                        Spacer()
                        Text("\(Int(round(model.detectRadius))) px")
                            .font(.callout.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Slider(value: $model.detectRadius, in: 80...280, step: 10)
                        .onChange(of: model.detectRadius) { model.onApplySettings?() }
                }
                .disabled(!model.walkingEnabled)
                .opacity(model.walkingEnabled ? 1.0 : 0.5)
            }

            Section("Window & Autonomy") {
                Toggle(isOn: $model.onlyOverAntigravity) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Show Only Over Antigravity")
                        Text("Automatically hide FrogBuddy when switching to other apps.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .onChange(of: model.onlyOverAntigravity) { model.onApplySettings?() }

                Toggle(isOn: $model.autoRoamEnabled) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Autonomous Roaming")
                        Text("Automatically stroll, hop, and explore along the text box or bubble.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .onChange(of: model.autoRoamEnabled) { model.onApplySettings?() }

                Toggle(isOn: $model.autoPortalEnabled) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Spatial Portal Travel")
                        Text("Occasionally open a cosmic portal to teleport across Antigravity nodes.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .onChange(of: model.autoPortalEnabled) { model.onApplySettings?() }

                Toggle(isOn: $model.autoTricksEnabled) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Autonomous Idle Animations")
                        Text("Occasionally wave, wiggle, head-tilt, or nap while perched.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .onChange(of: model.autoTricksEnabled) { model.onApplySettings?() }
            }

            Section("Tips") {
                LabeledContent("Play a Trick", value: "Click Frog")
                LabeledContent("Move to Bubble", value: "Drag & Drop")
                LabeledContent("Bounce Physics", value: "Low: 1× · High: 2×")
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }
}

// MARK: - Native macOS Unified-Toolbar Settings Window Controller

final class FrogStudioWindowController {
    private var panel: NSWindow?
    let model: FrogSettingsModel

    init(model: FrogSettingsModel) {
        self.model = model
    }

    func show() {
        if let existing = panel {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        // Ensure NSApp uses our custom squircle AppIcon.icns cleanly
        if let iconURL = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let iconImg = NSImage(contentsOf: iconURL) {
            NSApp.applicationIconImage = iconImg
        }

        let host = NSHostingController(rootView: FrogStudioView(model: model))
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 590, height: 486),
            styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.title = "FrogBuddy"
        win.toolbarStyle = .unified
        win.titlebarAppearsTransparent = false
        win.isMovableByWindowBackground = true
        win.isReleasedWhenClosed = false
        win.contentViewController = host
        win.center()
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        panel = win
    }
}
