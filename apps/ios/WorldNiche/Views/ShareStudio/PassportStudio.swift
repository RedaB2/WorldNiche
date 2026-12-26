import SwiftUI

struct PassportStudio: View {
    let summary: PassportSummary
    @Environment(SocialStore.self) private var social
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityReduceMotion) private var reduce
    @AppStorage("studio.palette") private var palette = StudioPalette.pine
    @AppStorage("studio.format") private var format = StudioFormat.portrait
    @AppStorage("studio.design") private var design = PassportDesign.atlas
    @State private var showPeriod = false
    @State private var showVisits = true
    @State private var showCountries = true
    @State private var excluded = Set<String>()
    @State private var details = false
    @State private var links = false
    @State private var prints: [PassportDesign: UIImage] = [:]
    @State private var prepared: PassportPrint?

    private var selected: [PassportSummary.Stamp] {
        summary.stamps.filter { !excluded.contains($0.id) }.sorted { $0.id < $1.id }
    }
    private var proof: PassportPrint {
        let items = selected
        return PassportPrint(countries: showCountries ? items.map(\.country) : [], count: items.count,
                             visits: showVisits ? items.reduce(0) { $0 + $1.visits.count } : nil,
                             period: showPeriod ? summary.period : nil, design: design, palette: palette, format: format)
    }
    private var collection: PassportPrint {
        var key = proof
        key.design = .atlas
        return key
    }
    private var motion: Animation? { reduce ? nil : .snappy(duration: 0.32) }

    var body: some View {
        GeometryReader { proxy in
            let wide = proxy.size.width >= 730 && !type.isAccessibilitySize
            VStack(spacing: 0) {
                header
                if wide {
                    HStack(spacing: 0) {
                        gallery
                        ScrollView {
                            VStack(spacing: 20) { settings; actions }.padding(.vertical, 24)
                        }.scrollBounceBehavior(.basedOnSize)
                            .defaultScrollAnchor(.center, for: .alignment)
                            .frame(width: min(420, proxy.size.width * 0.48))
                    }
                } else if type.isAccessibilitySize || proxy.size.height < 585 {
                    ScrollView {
                        gallery.frame(height: max(290, proxy.size.height * 0.53))
                        settings
                        actions
                    }
                } else {
                    gallery
                    settings
                    actions.padding(.top, 10)
                }
            }
        }
        .background {
            RadialGradient(colors: [palette.muted, palette.ground], center: UnitPoint(x: 0.5, y: 0.34),
                           startRadius: 0, endRadius: 550).ignoresSafeArea()
        }
        .preferredColorScheme(palette == .paper ? .light : .dark)
        .animation(motion, value: palette)
        .animation(reduce ? nil : .easeOut(duration: 0.22), value: format)
        .sensoryFeedback(.selection, trigger: design)
        .onChange(of: collection, initial: true) { _, key in
            var batch = [PassportDesign: UIImage]()
            for item in PassportDesign.allCases {
                var print = key
                print.design = item
                batch[item] = print.image()
            }
            prints = batch
            prepared = key
        }
        .sheet(isPresented: $details) { options }
        .sheet(isPresented: $links) {
            PassportLinkReview(choices: selected.filter { $0.visits.contains(where: social.travel.isSynced) }.map(\.country), design: design, palette: palette, format: format)
                .preferredColorScheme(.light)
        }
    }

    private var header: some View {
        HStack {
            Button("Close", systemImage: "xmark") { dismiss() }
                .labelStyle(.iconOnly).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .frame(width: 44, height: 44).background(.thinMaterial, in: Circle())
                .accessibilityIdentifier("closeStudio")
            Spacer()
            Text("Share Passport").font(.headline).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
            Spacer()
            Button("Image details", systemImage: "slider.horizontal.3") { details = true }
                .labelStyle(.iconOnly).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .frame(width: 44, height: 44).background(.thinMaterial, in: Circle())
                .accessibilityIdentifier("studioDetails")
        }
        .buttonStyle(.plain).padding(.horizontal, 20).padding(.vertical, 6)
    }

    private var gallery: some View {
        PrintCarousel(design: $design, images: prints, ratio: format.ratio, label: proof.description)
    }

    private var settings: some View {
        VStack(spacing: 7) {
            ViewThatFits {
                HStack(spacing: 4) { designs }.fixedSize()
                VStack { designs }
            }
            Text(proof.summary).font(.subheadline.weight(.medium)).accessibilityIdentifier("printSummary")
            StudioStyleControls(palette: $palette, format: $format)
            // Public links require separate server activation. Exercise the full flow in isolated tests.
            #if DEBUG && targetEnvironment(simulator)
            Button { links = true } label: {
                Label("Create a link", systemImage: "link").font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 18).frame(minHeight: 44).background(.thinMaterial, in: Capsule())
            }.buttonStyle(.plain).accessibilityIdentifier("reviewPassportLink")
                .accessibilityHint("Choose countries and review who can see your Passport before publishing.")
            #endif
        }.multilineTextAlignment(.center)
    }

    @ViewBuilder private var designs: some View {
        ForEach(PassportDesign.allCases, id: \.self) { item in
            Button {
                withAnimation(motion) { design = item }
            } label: {
                Text(item.title).font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 14).frame(minHeight: 44)
                    .background(.primary.opacity(design == item ? 0.16 : 0), in: Capsule())
            }
            .buttonStyle(.plain).accessibilityIdentifier("design_\(item.rawValue)")
            .accessibilityAddTraits(design == item ? .isSelected : [])
        }
    }

    private var actions: some View {
        ShareImageActions(title: "My Passport", image: prepared == collection ? prints[design] : nil, identifier: "sharePassportImage")
            .padding(.vertical, 6)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 32))
            .padding(.horizontal, 12).padding(.bottom, 4)
    }

    private var options: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Show countries on the card", isOn: $showCountries).accessibilityIdentifier("printCountries")
                    Toggle("Visit count", isOn: $showVisits).accessibilityIdentifier("printVisits")
                    Toggle("Show period (\(summary.period))", isOn: $showPeriod)
                } header: {
                    PaperSectionTitle("On your card")
                } footer: {
                    Text("Only the image is shared. Copies saved or sent outside WorldNiche can’t be revoked.")
                }
                .foregroundStyle(Palette.pine)
                .paperRows()
                Section {
                    ForEach(summary.stamps) { stamp in
                        let included = !excluded.contains(stamp.id)
                        Button {
                            if included { excluded.insert(stamp.id) } else { excluded.remove(stamp.id) }
                        } label: {
                            HStack {
                                Text(stamp.country.flag).accessibilityHidden(true)
                                Text(stamp.country.name)
                                Spacer()
                                Image(systemName: included ? "checkmark.circle.fill" : "circle")
                            }.contentShape(Rectangle())
                        }
                        .disabled(included && selected.count == 1)
                        .accessibilityAddTraits(included ? .isSelected : [])
                        .accessibilityIdentifier("print_\(stamp.id)")
                    }
                } header: {
                    PaperSectionTitle("Count these countries · \(summary.period)")
                } footer: {
                    Text("The stamp book shows up to 12 stamps. Totals include every selected country.")
                }
                .paperRows()
                Section {
                    let totals = "WorldNiche · " + proof.summary
                    ShareLink(item: totals) { Label("Share totals as text", systemImage: "text.alignleft") }
                    Text(totals).font(.footnote).foregroundStyle(Palette.muted)
                } header: { PaperSectionTitle("Text only") }
                .paperRows()
            }
            .paperList()
            .navigationTitle("Image details")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { details = false } } }
        }
    }
}

/// Three physical sheets, one continuous carousel. Neighbors can also be tapped.
private struct PrintCarousel: View {
    @Binding var design: PassportDesign
    let images: [PassportDesign: UIImage]
    let ratio: CGFloat
    let label: String
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var drag: CGFloat = 0
    @State private var page = 0
    private let items = PassportDesign.allCases
    private var index: Int { items.firstIndex(of: design) ?? 0 }

    var body: some View {
        GeometryReader { geometry in
            let width = max(1, min(geometry.size.width * 0.75, (geometry.size.height - 30) * ratio))
            let stride = width + 18
            ZStack {
                ForEach((page - 2)...(page + 2), id: \.self) { slot in
                    let position = slot - page
                    let item = items[(index + position + 3) % 3]
                    let offset = CGFloat(position) * stride + drag
                    let fraction = min(abs(offset) / stride, 1)
                    if let image = images[item] {
                        Image(uiImage: image).resizable().interpolation(.high).scaledToFit()
                            .frame(width: width, height: width / ratio)
                            .clipShape(RoundedRectangle(cornerRadius: 16))
                            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.white.opacity(0.2)))
                            .shadow(color: .black.opacity(0.24), radius: 12, y: 8)
                            .scaleEffect(reduce ? 1 : 1 - 0.10 * fraction, anchor: position < 0 ? .trailing : .leading)
                            .opacity(1 - 0.22 * fraction)
                            .offset(x: offset)
                            .zIndex(1 - fraction)
                            .onTapGesture { move(position) }
                    }
                }
            }
            .frame(width: min(geometry.size.width, width * 2.65), height: geometry.size.height)
            .contentShape(Rectangle()).clipped()
            .gesture(CarouselPan { translation, release in
                if let release {
                    let distance = translation + release * 0.15
                    move(abs(distance) > width * 0.26 ? (distance < 0 ? 1 : -1) : 0)
                } else {
                    drag = max(-stride, min(stride, translation))
                }
            })
            .frame(maxWidth: .infinity)
            .id(ratio)
            .transition(.opacity)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("passportProof")
        .accessibilityLabel("Passport preview")
        .accessibilityValue("\(design.title), \(index + 1) of 3. \(label)")
        .accessibilityAdjustableAction { move($0 == .increment ? 1 : -1) }
    }

    private func move(_ delta: Int) {
        withAnimation(reduce ? nil : .snappy(duration: 0.32)) {
            page += delta
            design = items[(index + delta + 3) % 3]
            drag = 0
        }
    }
}

/// Decline vertical movement before recognition so the surrounding scroll view
/// can take a swipe that starts anywhere on a print at large text sizes.
private struct CarouselPan: UIGestureRecognizerRepresentable {
    let update: (CGFloat, CGFloat?) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            guard let pan = gesture as? UIPanGestureRecognizer else { return false }
            let v = pan.velocity(in: pan.view)
            return abs(v.x) > abs(v.y)
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let gesture = UIPanGestureRecognizer()
        gesture.delegate = context.coordinator
        return gesture
    }

    func handleUIGestureRecognizerAction(_ gesture: UIPanGestureRecognizer, context: Context) {
        let translation = gesture.translation(in: gesture.view).x
        switch gesture.state {
        case .began, .changed: update(translation, nil)
        case .ended: update(translation, gesture.velocity(in: gesture.view).x)
        default: update(0, 0)
        }
    }
}
