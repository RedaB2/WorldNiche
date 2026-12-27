import SwiftUI
import SceneKit
import Metal
import UIKit
import UIKit.UIGestureRecognizerSubclass
import simd

/// An offline, tactile world. The texture and hit tests use the same country polygons.
struct WorldGlobeView: UIViewRepresentable {
    enum Mode {
        case explore, location, opening, quiz
        var night: Bool { self == .explore || self == .quiz }
    }

    let countries: [Country]
    let selectedCountry: Country?
    let spinToken: Int
    var resetToken = 0
    var awaitingPick = false
    var allowsCountrySelection = true
    var mode: Mode = .explore
    var interactiveHeight: CGFloat? = nil
    var onInteraction: () -> Void = {}
    var firstFrame: (() -> Void)? = nil
    var onSpinFinished: () -> Void = {}
    var onSelect: (Country) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onSelect: onSelect) }

    func makeUIView(context: Context) -> GlobeSceneView {
        let view = GlobeSceneView(frame: .zero)
        view.backgroundColor = .clear
        view.isOpaque = false
        view.isMultipleTouchEnabled = true
        view.antialiasingMode = .multisampling4X
        view.preferredFramesPerSecond = 60
        view.rendersContinuously = false
        view.autoenablesDefaultLighting = false
        view.isAccessibilityElement = true
        view.accessibilityLabel = "Interactive world globe"
        updateAccessibility(view)
        view.accessibilityTraits = [.image]
        context.coordinator.allowsCountrySelection = allowsCountrySelection
        context.coordinator.mode = mode
        context.coordinator.onInteraction = onInteraction
        if let firstFrame {
            context.coordinator.firstFrame = firstFrame
            view.delegate = context.coordinator
        }
        context.coordinator.configure(view: view, countries: countries)
        return view
    }

    func updateUIView(_ uiView: GlobeSceneView, context: Context) {
        context.coordinator.countries = countries
        context.coordinator.onSpinFinished = onSpinFinished
        context.coordinator.onSelect = onSelect
        context.coordinator.allowsCountrySelection = allowsCountrySelection
        context.coordinator.mode = mode
        context.coordinator.onInteraction = onInteraction
        uiView.interactiveHeight = interactiveHeight
        context.coordinator.reduceMotion = context.environment.accessibilityReduceMotion
        updateAccessibility(uiView)
        context.coordinator.updateSelection(selectedCountry, spinToken: spinToken, awaitingPick: awaitingPick)
        context.coordinator.resetIfNeeded(token: resetToken, country: selectedCountry)
    }

    private func updateAccessibility(_ view: SCNView) {
        if mode == .location, let selectedCountry {
            view.accessibilityLabel = "\(selectedCountry.name) on the globe"
            view.accessibilityHint = "Drag to turn. The pin marks the approximate country center. Use Recenter to return to \(selectedCountry.name)."
            return
        }
        view.accessibilityHint = allowsCountrySelection
            ? "Drag with one finger to turn. Use two fingers to move and pinch to zoom. Tap a country to show its name, then tap the name to explore. Use Search countries or capitals to browse the full list."
            : "Drag with one finger to turn. Use two fingers to move and pinch to zoom. This practice globe does not open countries."
    }

    static func dismantleUIView(_ uiView: GlobeSceneView, coordinator: Coordinator) {
        coordinator.stopAnimation()
        uiView.onLayout = nil
        uiView.delegate = nil
        uiView.scene?.rootNode.enumerateChildNodes { node, _ in node.removeAllActions() }
        uiView.scene = nil
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate, SCNSceneRendererDelegate {
        var firstFrame: (() -> Void)?

        nonisolated func renderer(_ renderer: SCNSceneRenderer, didRenderScene scene: SCNScene, atTime time: TimeInterval) {
            Task { @MainActor [weak self] in
                guard let self, let ready = self.firstFrame else { return }
                self.firstFrame = nil
                self.view?.delegate = nil
                ready()
            }
        }

        var countries: [Country] = []
        var onSelect: (Country) -> Void
        var allowsCountrySelection = true
        var mode: Mode = .explore
        var onSpinFinished: () -> Void = {}
        var onInteraction: () -> Void = {}
        private var hasInteracted = false
        private weak var view: GlobeSceneView?
        var reduceMotion = false
        private var motionDisabled: Bool { UIAccessibility.isReduceMotionEnabled || (mode.night && reduceMotion) }
        private let worldNode = SCNNode()
        private let surfaceNode = SCNNode()
        private let markerNode = SCNNode()
        private let cameraNode = SCNNode()
        private let rim = SCNNode()
        private var restingViewport: GlobeViewport { GlobeViewport(horizon: mode == .explore) }
        private var selectedID: String?
        private var lastSpinToken: Int?
        private var lastResetToken: Int?
        private var viewport = GlobeViewport()
        private var orientation = GlobeOrientation(latitude: 22, longitude: 18)
        private var gestureGeneration = -1
        private var gestureViewport = GlobeViewport()
        private var gesturePoint = CGPoint.zero
        private var displayLink: CADisplayLink?
        private var momentum: GlobeMomentum?
        private var borderGeometry: SCNGeometry?

        /// Animation time, not wall time. See `animate`.
        private var clock: TimeInterval?
        private var turn: (start: GlobeOrientation, destination: GlobeOrientation, elapsed: TimeInterval)?
        private var framing: (start: GlobeViewport, duration: TimeInterval, elapsed: TimeInterval)?
        /// Kept after landing so the parked plane follows layout changes.
        private var flight: GlobeFlight?
        private var flightTime: TimeInterval = 0
        private var isFlying = false
        /// An arriving plane can also cross a globe that is already in place.
        private var flightTurnsGlobe = false
        private var reportsLanding = false
        private var pendingCountry: Country?
        private var planeFadesIn = false
        private lazy var flightView = CrossingFlightView()
        private let markerCore = SCNNode()
        private let atlas = GlobeAtlas.shared

        init(onSelect: @escaping (Country) -> Void) { self.onSelect = onSelect }

        func configure(view: GlobeSceneView, countries: [Country]) {
            self.view = view
            self.countries = countries
            viewport = restingViewport
            let scene = SCNScene()
            scene.background.contents = UIColor.clear
            view.scene = scene

            cameraNode.camera = SCNCamera()
            cameraNode.camera?.usesOrthographicProjection = true
            cameraNode.camera?.projectionDirection = .vertical
            cameraNode.camera?.zNear = 0.1
            cameraNode.camera?.zFar = 30
            cameraNode.position = SCNVector3(0, 0, 4.5)
            scene.rootNode.addChildNode(cameraNode)
            view.pointOfView = cameraNode

            let ambient = SCNNode()
            ambient.light = SCNLight()
            ambient.light?.type = .ambient
            ambient.light?.color = UIColor(red: 0.94, green: 0.96, blue: 0.90, alpha: 1)
            ambient.light?.intensity = mode.night ? 690 : 780
            scene.rootNode.addChildNode(ambient)

            let sunlight = SCNNode()
            sunlight.light = SCNLight()
            sunlight.light?.type = .omni
            sunlight.light?.intensity = mode.night ? 620 : 440
            sunlight.light?.color = UIColor(red: 1, green: 0.97, blue: 0.90, alpha: 1)
            sunlight.position = SCNVector3(-3, 4, 6)
            scene.rootNode.addChildNode(sunlight)

            surfaceNode.name = "world-surface"
            surfaceNode.geometry = Self.makeSphere()
            let material = SCNMaterial()
            material.diffuse.contents = mode.night ? atlas.nightMap : atlas.texture
            material.lightingModel = .blinn
            material.specular.contents = mode.night ? UIColor(red: 0.085, green: 0.21, blue: 0.19, alpha: 1)
                : UIColor(white: 0.12, alpha: 1)
            if mode == .explore, let device = view.device {
                atlas.configureHighlight(on: material, device: device)
            }
            material.shininess = mode.night ? 0.09 : 0.2
            material.isDoubleSided = false
            surfaceNode.geometry?.materials = [material]
            worldNode.addChildNode(surfaceNode)
            if mode == .explore {
                // The far face extends a point past the limb, even while panning.
                let edge = SCNMaterial()
                edge.lightingModel = .constant
                edge.diffuse.contents = UIColor(red: 0.62, green: 0.78, blue: 0.65, alpha: 1)
                edge.cullMode = .front
                rim.geometry = surfaceNode.geometry?.copy() as? SCNGeometry
                rim.geometry?.materials = [edge]
                worldNode.addChildNode(rim)
            }
            let borders = atlas.makeBorders(night: mode.night)
            borderGeometry = borders
            worldNode.addChildNode(SCNNode(geometry: borders))
            scene.rootNode.addChildNode(worldNode)
            worldNode.simdOrientation = orientation.quaternion
            buildMarker()
            worldNode.addChildNode(markerNode)
            if mode == .explore {
                flightView.frame = view.bounds
                flightView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                view.addSubview(flightView)
            }
            view.onLayout = { [weak self] in self?.updateViewport() }
            updateViewport()

            if mode == .opening {
                view.isUserInteractionEnabled = false
                if !UIAccessibility.isReduceMotionEnabled {
                    // The same sphere keeps turning as the mark settles into the welcome page.
                    let turn = SCNAction.rotateBy(x: 0, y: 2 * .pi, z: 0, duration: 28)
                    worldNode.runAction(.repeatForever(turn))
                }
                return
            }

            let navigation = GlobeNavigationGesture(target: self, action: #selector(explore(_:)))
            navigation.delegate = self
            navigation.canBegin = { [weak self, weak view] point in
                guard let self, let view else { return false }
                return self.viewport.surfacePoint(at: point, in: view.bounds.size) != nil
            }
            view.addGestureRecognizer(navigation)
            let tap = UITapGestureRecognizer(target: self, action: #selector(tap(_:)))
            tap.require(toFail: navigation)
            tap.delegate = self
            view.addGestureRecognizer(tap)
            // Nobody sees the rest of a flight that leaves the screen. Finish it
            // so the country and its name are both there on return.
            NotificationCenter.default.addObserver(self, selector: #selector(completeFlight),
                name: UIApplication.didEnterBackgroundNotification, object: nil)
        }

        func updateSelection(_ country: Country?, spinToken: Int, awaitingPick: Bool) {
            let isFirstUpdate = lastSpinToken == nil
            let shouldSpin = !isFirstUpdate && lastSpinToken != spinToken
            let isCruising = isFlying && flight?.isCruising == true
            let didChange = selectedID != country?.id
            lastSpinToken = spinToken
            if awaitingPick && !motionDisabled {
                if !isCruising { takeOff() }
                return
            }
            if mode.night && motionDisabled && momentum != nil { stopAnimation() }
            let settle = mode.night && motionDisabled && (isFlying || turn != nil)
            guard didChange || shouldSpin || isFirstUpdate || isCruising || settle else { return }
            selectedID = country?.id
            guard let country else {
                stopAnimation()
                show(nil)
                return
            }
            if (shouldSpin || isCruising) && !motionDisabled {
                // A canceled wait lands gently too, on the country already shown.
                if !isCruising { takeOff() }
                pendingCountry = country
                reportsLanding = shouldSpin
                flight?.land(on: Self.orientation(over: country), at: flightTime)
                return
            }
            let completingSpin = settle && reportsLanding
            pendingCountry = nil
            show(country)
            // Discovery browsing changes only the marker. Location previews follow their country.
            guard isFirstUpdate || shouldSpin || isCruising || settle || mode == .location || mode == .quiz else { return }
            navigate(to: country, animated: !isFirstUpdate)
            if shouldSpin || completingSpin { Task { @MainActor in onSpinFinished() } }
        }

        func resetIfNeeded(token: Int, country: Country?) {
            defer { lastResetToken = token }
            guard let previous = lastResetToken, previous != token else { return }
            navigate(to: country, animated: true)
        }

        private static func orientation(over country: Country?) -> GlobeOrientation {
            GlobeOrientation(latitude: country?.latitude ?? 22, longitude: country?.longitude ?? 18)
        }

        /// Moves the marker and highlight, without moving the globe.
        private func show(_ country: Country?) {
            if mode == .explore {
                surfaceNode.geometry?.firstMaterial?.setValue(atlas.regionNumber(country?.id), forKey: "selectedRegion")
            }
            markerNode.isHidden = country == nil
            guard let country else { return }
            let direction = Self.position(latitude: country.latitude, longitude: country.longitude)
            markerNode.simdPosition = direction * 1.014
            markerNode.simdOrientation = simd_quatf(from: SIMD3<Float>(0, 1, 0), to: direction)
        }

        /// Center a country the short way round. In Explore the plane flies in to meet it.
        private func navigate(to country: Country?, animated: Bool) {
            stopAnimation()
            hasInteracted = false
            reportsLanding = false
            let destination = Self.orientation(over: country)
            let moves = animated && !motionDisabled
            if moves {
                turn = (orientation, destination, 0)
                framing = (viewport, 0.55, 0)
            } else {
                orientation = destination
                viewport = restingViewport
            }
            if mode == .explore, country != nil {
                let approach = GlobeFlight.approach(to: destination)
                flight = approach
                flightTurnsGlobe = false
                flightTime = motionDisabled ? approach.duration ?? 0 : 0
                isFlying = !motionDisabled
                planeFadesIn = false
                flightView.resetHeading()
                revealPlane()
            }
            worldNode.simdOrientation = orientation.quaternion
            updateViewport()
            if moves || isFlying { startDisplayLink() }
        }

        /// Start turning from exactly what is on screen, whether the globe is at
        /// rest, was moved by hand or is still in the middle of another flight.
        private func takeOff() {
            let speed = isFlying && flightTurnsGlobe ? flight?.speed(at: flightTime) ?? 0 : 0
            var departure = GlobeFlight.Departure.entering
            planeFadesIn = true
            if mode == .explore, !hasInteracted, let flight {
                let place = orientation.quaternion.act(flight.groundPoint(at: flightTime))
                if place.z > 0.4 {
                    departure = .init(position: SIMD2(Double(place.x), Double(place.y)),
                                      lift: flight.lift(at: flightTime), trail: flight.trail(at: flightTime))
                    planeFadesIn = false
                }
            }
            stopAnimation()
            hasInteracted = false
            reportsLanding = false
            if mode == .explore && planeFadesIn { flightView.resetHeading() }
            flight = GlobeFlight(from: orientation, speed: speed, departure: departure)
            flightTime = 0
            flightTurnsGlobe = true
            isFlying = true
            framing = (viewport, 0.9, 0)
            revealPlane()
            startDisplayLink()
        }

        private func revealPlane() {
            guard mode == .explore else { return }
            flightView.layer.removeAllAnimations()
            flightView.alpha = 1
        }

        private func startDisplayLink() {
            displayLink?.invalidate()
            clock = nil
            let link = CADisplayLink(target: self, selector: #selector(animate(_:)))
            displayLink = link
            link.add(to: .main, forMode: .common)
        }

        @objc private func animate(_ link: CADisplayLink) {
            if let momentum {
                orientation = momentum.orientation(at: link.timestamp)
                worldNode.simdOrientation = orientation.quaternion
                if link.timestamp - momentum.started >= GlobeMomentum.duration { stopAnimation() }
                return
            }
            // Time starts with the first frame and a stall only pauses it. Reading
            // the wall clock made the globe leap over whatever it had missed.
            let step = clock.map { min(1.0 / 20, max(0, link.timestamp - $0)) } ?? 0
            clock = link.timestamp
            advance(by: step)
        }

        private func advance(by step: TimeInterval) {
            if var framing {
                framing.elapsed += step
                let t = framing.elapsed / framing.duration
                viewport = framing.start.interpolated(to: restingViewport, fraction: GlobeFlight.smooth(t))
                self.framing = t >= 1 ? nil : framing
            }
            if var turn {
                turn.elapsed += step
                let t = min(1, turn.elapsed / 0.55)
                orientation = turn.start.interpolated(to: turn.destination, fraction: t)
                self.turn = t >= 1 ? nil : turn
            }
            if isFlying, let flight {
                flightTime += step
                if flightTurnsGlobe { orientation = flight.orientation(at: flightTime) }
                if flight.isComplete(at: flightTime) { isFlying = false }
                if flightTurnsGlobe { changeMarkerOutOfSight(flight) }
            }
            worldNode.simdOrientation = orientation.quaternion
            updateViewport()
            guard !isFlying && turn == nil && framing == nil else { return }
            stopAnimation()
            if reportsLanding {
                reportsLanding = false
                onSpinFinished()
            }
        }

        /// The old marker leaves with its country and the new one is already in
        /// place when its country comes round.
        private func changeMarkerOutOfSight(_ flight: GlobeFlight) {
            let isBehind = markerNode.isHidden || orientation.quaternion.act(markerNode.simdPosition).z < -0.15
            if let pendingCountry {
                guard isBehind || flight.landingProgress(at: flightTime) > 0.35 else { return }
                guard flight.isOnFinalApproach(at: flightTime) else {
                    if !markerNode.isHidden { show(nil) }
                    return
                }
                self.pendingCountry = nil
                show(pendingCountry)
            } else if flight.isCruising && isBehind && !markerNode.isHidden {
                show(nil)
            }
        }

        @objc private func completeFlight() {
            guard isFlying, let duration = flight?.duration else { return }
            advance(by: max(1, duration - flightTime))
        }

        func stopAnimation() {
            displayLink?.invalidate()
            displayLink = nil
            clock = nil
            turn = nil
            framing = nil
            momentum = nil
            isFlying = false
            if let pendingCountry {
                self.pendingCountry = nil
                show(pendingCountry)
            }
        }

        /// Keep the plane and its route on the ground they cover, at the globe's current framing.
        private func drawFlight(in size: CGSize) {
            guard mode == .explore, let flight, !hasInteracted else {
                markerCore.opacity = 1
                return
            }
            let rotation = orientation.quaternion
            let points = flight.trail(at: flightTime).map(rotation.act)
            guard let plane = points.first else { return }
            let lift = flight.lift(at: flightTime)
            // The parked plane takes the place of the dot inside the ring.
            markerCore.opacity = CGFloat(lift)
            let radius = viewport.diameter(in: size) / (2 * viewport.scale)
            let parked = min(20, max(13, 0.075 * radius)), cruising = min(31, max(20, 0.115 * radius))
            let visible = GlobeFlight.visible(points).map { viewport.screenPoint(of: $0, in: size) }
            let emerging = GlobeFlight.smooth(Double(plane.z - 0.2) / 0.25)
            let entering = planeFadesIn ? GlobeFlight.smooth(flightTime / 0.4) : 1
            flightView.show(visible, width: parked + (cruising - parked) * lift, lift: lift,
                            opacity: emerging * entering)
        }

        private func buildMarker() {
            let accent = mode.night ? UIColor(red: 1.0, green: 0.87, blue: 0.58, alpha: 1)
                : UIColor(red: 0.13, green: 0.31, blue: 0.24, alpha: 1)
            let ring = SCNTorus(ringRadius: mode.night ? 0.055 : 0.038, pipeRadius: mode == .quiz ? 0.014 : 0.0045)
            ring.ringSegmentCount = 48
            ring.pipeSegmentCount = 8
            let ringMaterial = SCNMaterial()
            ringMaterial.diffuse.contents = accent
            ringMaterial.lightingModel = .constant
            ring.materials = [ringMaterial]
            let ringNode = SCNNode(geometry: ring)
            markerNode.addChildNode(ringNode)
            markerNode.addChildNode(markerCore)
            if mode.night {
                let edge = SCNTorus(ringRadius: 0.026, pipeRadius: 0.006)
                let ink = SCNMaterial()
                ink.diffuse.contents = mode == .quiz ? UIColor.systemRed : UIColor(red: 0.2, green: 0.15, blue: 0.1, alpha: 1)
                ink.lightingModel = .constant
                edge.materials = [ink]
                markerCore.addChildNode(SCNNode(geometry: edge))
            }
            let center = SCNSphere(radius: mode.night ? 0.023 : 0.013)
            center.segmentCount = 20
            center.materials = [ringMaterial]
            let centerNode = SCNNode(geometry: center)
            centerNode.position.y = 0.004
            markerCore.addChildNode(centerNode)
            if mode == .location, let symbol = UIImage(systemName: "mappin", withConfiguration:
                UIImage.SymbolConfiguration(pointSize: 64, weight: .semibold))?
                .withTintColor(accent, renderingMode: .alwaysOriginal) {
                let height: CGFloat = 0.24
                let pin = SCNPlane(width: height * symbol.size.width / symbol.size.height, height: height)
                let material = SCNMaterial()
                material.diffuse.contents = UIGraphicsImageRenderer(size: symbol.size).image { _ in
                    symbol.draw(at: .zero)
                }
                material.lightingModel = .constant
                material.isDoubleSided = true
                pin.materials = [material]
                let pinNode = SCNNode(geometry: pin)
                // Keep the native pin upright, with its tip attached to the country.
                pinNode.pivot = SCNMatrix4MakeTranslation(0, -Float(height / 2), 0)
                pinNode.constraints = [SCNBillboardConstraint()]
                markerNode.addChildNode(pinNode)
            }
            markerNode.isHidden = true
        }

        private func noteInteraction() {
            guard !hasInteracted else { return }
            hasInteracted = true
            // The route belongs to the framing it was flown in.
            if mode == .explore {
                UIView.animate(withDuration: motionDisabled ? 0 : 0.2) { self.flightView.alpha = 0 }
            }
            markerCore.opacity = 1
            onInteraction()
        }

        @objc private func explore(_ recognizer: GlobeNavigationGesture) {
            guard let view else { return }
            let ending = recognizer.state == .ended
            guard ending || recognizer.state == .began || recognizer.state == .changed else { return }
            let fingerCount = ending ? recognizer.releaseFingerCount : recognizer.fingerCount
            noteInteraction()
            if gestureGeneration != recognizer.generation {
                stopAnimation()
                gestureGeneration = recognizer.generation
                gestureViewport = viewport
                gesturePoint = recognizer.startCenter
            }
            if fingerCount == 2 && mode == .explore {
                viewport = gestureViewport
                viewport.transform(from: recognizer.startCenter, to: recognizer.center,
                    magnification: recognizer.span / max(1, recognizer.startSpan), in: view.bounds.size,
                    interactiveHeight: view.interactiveHeight)
            } else if fingerCount == 1 {
                orientation = orientation.dragging(from: gesturePoint, to: recognizer.center,
                    in: view.bounds.size, viewport: gestureViewport)
                worldNode.simdOrientation = orientation.quaternion
            }
            gesturePoint = recognizer.center
            updateViewport()
            if ending {
                momentum = GlobeMomentum(orientation: orientation, velocity: recognizer.releaseVelocity,
                    viewport: viewport, size: view.bounds.size, started: CACurrentMediaTime(),
                    reduceMotion: motionDisabled)
                if momentum != nil { startDisplayLink() }
            }
        }

        private func updateViewport() {
            guard let view else { return }
            let diameter = max(1, viewport.diameter(in: view.bounds.size))
            if mode == .explore {
                viewport.constrain(to: view.bounds.size, interactiveHeight: view.interactiveHeight)
                rim.simdScale = SIMD3(repeating: Float(1 + 2 * viewport.scale / diameter))
            }
            cameraNode.camera?.orthographicScale = viewport.scale * max(1, view.bounds.height) / diameter
            cameraNode.position.x = -Float(viewport.offset.x)
            cameraNode.position.y = -Float(viewport.offset.y)
            borderGeometry?.setValue(Float(viewport.scale * (mode.night ? 0.52 : 0.65) / diameter), forKey: "borderWidth")
            // A selection marker must not cover neighboring countries when zoomed in.
            markerNode.simdScale = SIMD3<Float>(repeating: Float(min(1, viewport.scale / GlobeViewport.initialScale)))
            view.accessibilityValue = "\(viewport.zoomPercent)% zoom"
            drawFlight(in: view.bounds.size)
        }

        @objc private func tap(_ recognizer: UITapGestureRecognizer) {
            guard mode == .explore, allowsCountrySelection, let view else { return }
            let location = recognizer.location(in: view)
            stopAnimation()
            let results = view.hitTest(location, options: [.searchMode: SCNHitTestSearchMode.all.rawValue])
            guard let hit = results.first(where: { $0.node === surfaceNode }) else { return }
            let point = hit.localCoordinates
            let latitude = asin(Double(point.y) / max(0.0001, Double(sqrt(point.x * point.x + point.y * point.y + point.z * point.z)))) * 180 / .pi
            let longitude = atan2(Double(point.x), Double(point.z)) * 180 / .pi
            let ids = atlas.countryIDs(latitude: latitude, longitude: longitude)
            var country = countries.first { ids.contains($0.id) }
            // Tiny islands and city-states may have no polygon at world scale. Never snap an ocean tap across a continent.
            if country == nil {
                country = countries.map { ($0, Self.angularDistance(latitude, longitude, $0.latitude, $0.longitude)) }
                    .filter { $0.1 < 1.7 }.min { $0.1 < $1.1 }?.0
            }
            guard let country else { return }
            UISelectionFeedbackGenerator().selectionChanged()
            onSelect(country)
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard let view else { return false }
            let point = touch.location(in: view)
            let onSurface = viewport.surfacePoint(at: point, in: view.bounds.size) != nil
            if gestureRecognizer is GlobeNavigationGesture {
                if onSurface {
                    stopAnimation()
                    noteInteraction()
                }
                // A pinch can straddle the silhouette. Decide using its midpoint once both fingers arrive.
                return true
            }
            return point.y > 12 && point.y < view.bounds.height - 12 && onSurface
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            false
        }

        private static func position(latitude: Double, longitude: Double) -> SIMD3<Float> {
            let lat = Float(latitude * .pi / 180)
            let lon = Float(longitude * .pi / 180)
            return SIMD3<Float>(cos(lat) * sin(lon), sin(lat), cos(lat) * cos(lon))
        }

        private static func angularDistance(_ lat1: Double, _ lon1: Double, _ lat2: Double, _ lon2: Double) -> Double {
            let radians = Double.pi / 180
            let dot = sin(lat1 * radians) * sin(lat2 * radians) + cos(lat1 * radians) * cos(lat2 * radians) * cos((lon1 - lon2) * radians)
            return acos(min(1, max(-1, dot))) / radians
        }

        private static func makeSphere() -> SCNGeometry {
            let columns = 160
            let rows = 80
            var vertices: [SCNVector3] = []
            var normals: [SCNVector3] = []
            var uv: [CGPoint] = []
            var indices: [Int32] = []
            for row in 0...rows {
                let v = Double(row) / Double(rows)
                for column in 0...columns {
                    let u = Double(column) / Double(columns)
                    let p = position(latitude: 90 - v * 180, longitude: u * 360 - 180)
                    let vertex = SCNVector3(p.x, p.y, p.z)
                    vertices.append(vertex)
                    normals.append(vertex)
                    uv.append(CGPoint(x: u, y: v))
                }
            }
            for row in 0..<rows {
                for column in 0..<columns {
                    let a = Int32(row * (columns + 1) + column)
                    let b = a + 1
                    let c = a + Int32(columns + 1)
                    let d = c + 1
                    indices.append(contentsOf: [a, c, b, b, c, d])
                }
            }
            return SCNGeometry(sources: [SCNGeometrySource(vertices: vertices), SCNGeometrySource(normals: normals), SCNGeometrySource(textureCoordinates: uv)], elements: [SCNGeometryElement(indices: indices, primitiveType: .triangles)])
        }
    }
}

/// The real sphere silhouette can leave the canvas. Its vertical edges blend into the page.
final class GlobeSceneView: SCNView {
    var onLayout: (() -> Void)?
    private let edgeMask = CAGradientLayer()
    var interactiveHeight: CGFloat? {
        didSet { if oldValue != interactiveHeight { onLayout?() } }
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        point.y < (interactiveHeight ?? bounds.height) && super.point(inside: point, with: event)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        edgeMask.frame = bounds
        let fade = min(0.12, 24 / max(1, bounds.height))
        edgeMask.colors = [UIColor.clear.cgColor, UIColor.black.cgColor, UIColor.black.cgColor, UIColor.clear.cgColor]
        edgeMask.locations = [0, NSNumber(value: fade), NSNumber(value: 1 - fade), 1]
        layer.mask = edgeMask
        CATransaction.commit()
        onLayout?()
    }
}

/// One touch stream owns rotation, scale and movement, so callback order cannot introduce drift.
private final class GlobeNavigationGesture: UIGestureRecognizer {
    var canBegin: ((CGPoint) -> Bool)?
    private var fingers = Set<UITouch>()
    private(set) var generation = 0
    private(set) var startCenter = CGPoint.zero
    private(set) var startSpan: CGFloat = 1
    private(set) var center = CGPoint.zero
    private(set) var span: CGFloat = 1
    var fingerCount: Int { fingers.count }
    private var velocity = GlobeDragVelocity()
    private(set) var releaseVelocity = CGPoint.zero
    private(set) var releaseFingerCount = 0

    private func sample() {
        let points = fingers.map { $0.location(in: view) }
        guard let first = points.first else { return }
        center = points.count == 2 ? CGPoint(x: (first.x + points[1].x) / 2, y: (first.y + points[1].y) / 2) : first
        span = points.count == 2 ? hypot(first.x - points[1].x, first.y - points[1].y) : 1
    }

    private func rebase(at time: TimeInterval) {
        sample()
        startCenter = center
        startSpan = span
        velocity = GlobeDragVelocity()
        releaseVelocity = .zero
        velocity.record(center, at: time)
        generation += 1
        if state == .began || state == .changed { state = .changed }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        fingers.formUnion(touches)
        guard fingers.count <= 2 else { state = state == .possible ? .failed : .cancelled; return }
        rebase(at: event.timestamp)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        sample()
        if fingerCount == 1 { velocity.record(center, at: event.timestamp) }
        if state == .possible {
            if hypot(center.x - startCenter.x, center.y - startCenter.y) > 3 || abs(span - startSpan) > 3 {
                let withinEdges = startCenter.y > 12 && startCenter.y < (view?.bounds.height ?? 0) - 12
                state = withinEdges && canBegin?(startCenter) == true ? .began : .failed
            }
        } else { state = .changed }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        sample()
        releaseFingerCount = fingerCount
        if fingerCount == 1 {
            velocity.record(center, at: event.timestamp)
            releaseVelocity = velocity.velocity(at: event.timestamp)
        } else { releaseVelocity = .zero }
        fingers.subtract(touches)
        if fingers.isEmpty { state = state == .possible ? .failed : .ended }
        else { rebase(at: event.timestamp) }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        state = state == .possible ? .failed : .cancelled
    }

    override func reset() {
        fingers.removeAll()
        super.reset()
    }
}

@MainActor
final class GlobeAtlas {
    static let shared = GlobeAtlas()
    let regions: [Region]
    private(set) lazy var texture = Self.makeTexture(regions: regions)
    private(set) lazy var nightMap = Self.makeTexture(regions: regions, night: true)
    private lazy var indices = Dictionary(uniqueKeysWithValues: zip(CountryRepository.countries.map(\.id), UInt8(1)...UInt8.max))
    private var regionMask: MTLTexture?

    struct Region {
        let iso: String
        let rings: [[[CGPoint]]]
        let bounds: CGRect
    }

    private init() {
        var parsed: [Region] = []
        if let url = Bundle.main.url(forResource: "GlobeCountries", withExtension: "geojson"),
           let data = try? Data(contentsOf: url),
           let collection = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let features = collection["features"] as? [[String: Any]] {
            for feature in features {
                guard let properties = feature["properties"] as? [String: Any],
                      let iso = properties["iso"] as? String,
                      let geometry = feature["geometry"] as? [String: Any],
                      let type = geometry["type"] as? String else { continue }
                let coordinates: [[[[Double]]]]
                if type == "Polygon", let polygon = geometry["coordinates"] as? [[[Double]]] { coordinates = [polygon] }
                else if let polygons = geometry["coordinates"] as? [[[[Double]]]] { coordinates = polygons }
                else { continue }
                let rings = coordinates.map { polygon in polygon.map { ring in ring.compactMap { pair -> CGPoint? in
                    guard pair.count >= 2 else { return nil }
                    return CGPoint(x: pair[0], y: pair[1])
                } } }
                let points = rings.flatMap { $0.flatMap { $0 } }
                guard let first = points.first else { continue }
                var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
                for point in points {
                    minX = min(minX, point.x); maxX = max(maxX, point.x)
                    minY = min(minY, point.y); maxY = max(maxY, point.y)
                }
                parsed.append(Region(iso: iso, rings: rings, bounds: CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)))
            }
        }
        regions = parsed
    }

    func countryIDs(latitude: Double, longitude: Double) -> Set<String> {
        let point = CGPoint(x: longitude, y: latitude)
        var ids = Set<String>()
        for region in regions where region.bounds.contains(point) && !region.iso.isEmpty {
            for polygon in region.rings {
                guard let outer = polygon.first, Self.contains(point, ring: outer) else { continue }
                if !polygon.dropFirst().contains(where: { Self.contains(point, ring: $0) }) { ids.insert(region.iso) }
            }
        }
        return ids
    }

    func makeBorders(night: Bool = false) -> SCNGeometry {
        var vertices: [SCNVector3] = []
        var sides: [SCNVector3] = []
        var indices: [Int32] = []
        func position(_ point: CGPoint) -> SIMD3<Float> {
            let lat = Float(point.y * .pi / 180), lon = Float(point.x * .pi / 180)
            return SIMD3(cos(lat) * sin(lon), sin(lat), cos(lat) * cos(lon))
        }
        for ring in regions.flatMap({ $0.rings.flatMap { $0 } }) {
            for (first, second) in zip(ring, ring.dropFirst()) {
                let a = position(first), b = position(second)
                let cross = simd_cross(a, b)
                guard simd_length(cross) > 0.000001 else { continue }
                let side = simd_normalize(cross)
                // Subdivision keeps long border segments on the sphere, including at the horizon.
                let steps = max(1, Int(ceil(acos(min(1, max(-1, simd_dot(a, b)))) / 0.005)))
                for step in 0..<steps {
                    let p = simd_normalize(simd_mix(a, b, SIMD3(repeating: Float(step) / Float(steps)))) * 1.001
                    let q = simd_normalize(simd_mix(a, b, SIMD3(repeating: Float(step + 1) / Float(steps)))) * 1.001
                    let base = Int32(vertices.count)
                    for (point, normal) in [(p, side), (p, -side), (q, side), (q, -side)] {
                        vertices.append(SCNVector3(point.x, point.y, point.z))
                        sides.append(SCNVector3(normal.x, normal.y, normal.z))
                    }
                    indices.append(contentsOf: [base, base + 1, base + 2, base + 2, base + 1, base + 3])
                }
            }
        }
        let geometry = SCNGeometry(sources: [SCNGeometrySource(vertices: vertices), SCNGeometrySource(normals: sides)],
                                   elements: [SCNGeometryElement(indices: indices, primitiveType: .triangles)])
        let material = SCNMaterial()
        material.diffuse.contents = night ? UIColor(red: 0.08, green: 0.21, blue: 0.19, alpha: 1)
            : UIColor(red: 0.46, green: 0.60, blue: 0.49, alpha: 1)
        material.lightingModel = .constant
        material.isDoubleSided = true
        geometry.materials = [material]
        // The normals carry ribbon sides. Width is in scene units and follows the camera scale.
        geometry.shaderModifiers = [.geometry: """
            #pragma arguments
            float borderWidth;
            #pragma body
            _geometry.position.xyz += _geometry.normal * borderWidth;
            """]
        geometry.setValue(Float(0.002), forKey: "borderWidth")
        return geometry
    }

    private static func contains(_ point: CGPoint, ring: [CGPoint]) -> Bool {
        guard ring.count > 2 else { return false }
        var inside = false
        var previous = ring[ring.count - 1]
        for current in ring {
            if (current.y > point.y) != (previous.y > point.y),
               point.x < (previous.x - current.x) * (point.y - current.y) / (previous.y - current.y) + current.x {
                inside.toggle()
            }
            previous = current
        }
        return inside
    }

    func regionNumber(_ iso: String?) -> Float {
        guard let iso, let index = indices[iso] else { return -1 }
        return Float(index)
    }

    // The multiply slot provides a second UV-aligned, nearest-sampled texture.
    // Read the index before lighting, then restore neutral multiplication.
    // Selecting a country now changes only a single shader argument.
    func configureHighlight(on material: SCNMaterial, device: MTLDevice) {
        if regionMask == nil { regionMask = makeRegionMask(device: device) }
        guard let regionMask else { return }
        material.multiply.contents = regionMask
        material.multiply.minificationFilter = .nearest
        material.multiply.magnificationFilter = .nearest
        material.multiply.mipFilter = .none
        material.shaderModifiers = [.surface: """
            #pragma arguments
            float selectedRegion;
            #pragma body
            float region = _surface.multiply.r * 255.0;
            _surface.multiply = float4(1.0);
            if (abs(region - selectedRegion) < 0.5) {
                _surface.diffuse = float4(1.0, 0.36, 0.10, 1.0);
                _surface.ambient = _surface.diffuse;
            }
            """]
        material.setValue(Float(-1), forKey: "selectedRegion")
    }

    private func makeRegionMask(device: MTLDevice) -> MTLTexture? {
        // One linear byte per texel. Zero is water or unselectable territory.
        // Antialiasing would blend two adjacent indices into a third country.
        let width = 4096, height = 2048
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: width,
                                                                 height: height, mipmapped: false)
        descriptor.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: descriptor),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let bytes = context.data else { return nil }
        let size = CGSize(width: width, height: height)
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)
        context.setShouldAntialias(false)
        context.setFillColor(gray: 0, alpha: 1)
        context.fill(CGRect(origin: .zero, size: size))
        for region in regions {
            context.setFillColor(gray: CGFloat(indices[region.iso] ?? 0) / 255, alpha: 1)
            Self.fill(region, in: context, size: size)
        }
        // A microstate can fall entirely between sample centers. Give its
        // geographic midpoint one texel after surrounding countries are drawn.
        let resolution = size.width / 360
        for region in regions where max(region.bounds.width, region.bounds.height) * resolution < 1.5 {
            guard let index = indices[region.iso] else { continue }
            context.setFillColor(gray: CGFloat(index) / 255, alpha: 1)
            context.fill(CGRect(x: floor((region.bounds.midX + 180) * resolution),
                                y: floor((90 - region.bounds.midY) * resolution), width: 1, height: 1))
        }
        texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: bytes, bytesPerRow: width)
        return texture
    }

    private static func fill(_ region: Region, in context: CGContext, size: CGSize) {
        func projected(_ point: CGPoint) -> CGPoint {
            CGPoint(x: (point.x + 180) / 360 * size.width, y: (90 - point.y) / 180 * size.height)
        }
        for polygon in region.rings {
            let path = CGMutablePath()
            for ring in polygon {
                guard let first = ring.first else { continue }
                path.move(to: projected(first))
                for point in ring.dropFirst() { path.addLine(to: projected(point)) }
                path.closeSubpath()
            }
            context.addPath(path)
            context.drawPath(using: .eoFill)
        }
    }

    private static func makeTexture(regions: [Region], night: Bool = false) -> UIImage {
        let size = night ? CGSize(width: 3072, height: 1536) : CGSize(width: 4096, height: 2048)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            let context = renderer.cgContext
            let water = night ? UIColor(red: 0.075, green: 0.23, blue: 0.225, alpha: 1)
                : UIColor(red: 0.69, green: 0.79, blue: 0.73, alpha: 1)
            water.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            context.setStrokeColor(UIColor(red: 0.48, green: 0.65, blue: 0.56, alpha: night ? 0.32 : 0.23).cgColor)
            context.setLineWidth(night ? 2.25 : 1)
            for longitude in stride(from: -180, through: 180, by: night ? 15 : 30) {
                let x = (CGFloat(longitude) + 180) / 360 * size.width
                context.move(to: CGPoint(x: x, y: 0)); context.addLine(to: CGPoint(x: x, y: size.height))
            }
            for latitude in stride(from: -60, through: 60, by: night ? 15 : 30) {
                let y = (90 - CGFloat(latitude)) / 180 * size.height
                context.move(to: CGPoint(x: 0, y: y)); context.addLine(to: CGPoint(x: size.width, y: y))
            }
            context.strokePath()
            for region in regions {
                let tone = CGFloat(region.iso.unicodeScalars.reduce(0) { $0 + Int($1.value) } % 5)
                let shade = tone * (night ? 0.03 : 0.008)
                if night {
                    context.setFillColor(red: 0.46 - shade, green: 0.61 - shade, blue: 0.53 - shade, alpha: 1)
                } else {
                    context.setFillColor(red: 0.92 - shade, green: 0.935 - shade, blue: 0.87 - shade, alpha: 1)
                }
                fill(region, in: context, size: size)
            }
        }
    }
}
