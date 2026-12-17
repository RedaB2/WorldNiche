import SwiftUI

enum ProfileStampSide: Int, Identifiable, CaseIterable {
    case left, right

    var id: Int { rawValue }
    var title: String { self == .left ? "Left stamp" : "Right stamp" }
}

struct ProfileStampShelf<Portrait: View>: View {
    let countries: [Country]
    let stamps: [Country]
    var preview = false
    var onSelect: ((ProfileStampSide) -> Void)?
    var onEdit: (() -> Void)?
    @ViewBuilder let portrait: (CGFloat) -> Portrait
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false

    var body: some View {
        GeometryReader { bounds in
            let scale = bounds.size.width / (preview ? 340 : 402)
            let middle = bounds.size.width / 2
            let height = (preview ? 60 : 85) * scale
            ZStack(alignment: .topLeading) {
                if !preview {
                    Image("ProfileTrail").resizable()
                        .frame(width: bounds.size.width, height: 180 * scale)
                        .accessibilityHidden(true)
                }
                ForEach(ProfileStampSide.allCases) { side in
                    let isLeft = side == .left
                    let spread = (preview ? 98 : 130) * scale
                    stamp(side: side, width: (preview ? 80 : 100) * scale)
                        .rotationEffect(.degrees(isLeft ? -10 : 11))
                        .scaleEffect(appeared || reduceMotion ? 1 : 1.25)
                        .opacity(appeared || reduceMotion ? 1 : 0)
                        .animation(reduceMotion ? nil : .bouncy(duration: 0.44).delay(isLeft ? 0.12 : 0.25), value: appeared)
                        .position(x: middle + (isLeft ? -spread : spread),
                                  y: height - (preview ? 0 : isLeft ? 10 : 3) * scale)
                }
                face(size: (preview ? 76 : 125) * scale)
                    .scaleEffect(appeared || reduceMotion ? 1 : 0.84)
                    .animation(reduceMotion ? nil : .snappy(duration: 0.4), value: appeared)
                    .position(x: middle, y: height)
            }
        }
        .aspectRatio(preview ? 340.0 / 120 : 402.0 / 170, contentMode: .fit)
        .frame(maxWidth: preview ? 350 : 458)
        .onAppear { appeared = true }
    }

    @ViewBuilder private func face(size: CGFloat) -> some View {
        let image = portrait(size)
            .padding(preview ? 3 : 4)
            .background(Palette.card, in: Circle())
            .overlay(Circle().stroke(Color(red: 0.72, green: 0.59, blue: 0.31), lineWidth: 1.5))
            .shadow(color: Color.brown.opacity(0.18), radius: 9, y: 6)
        if let onEdit {
            Button.haptic(action: onEdit) {
                image.overlay(alignment: .bottomTrailing) {
                    Image(systemName: "pencil")
                        .font(.system(size: 17, weight: .medium)).foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(Palette.forest, in: Circle())
                        .overlay(Circle().stroke(Palette.paper, lineWidth: 2))
                        .padding(4)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Edit portrait")
            .accessibilityIdentifier("editProfilePortrait")
        } else {
            image
        }
    }

    @ViewBuilder private func stamp(side: ProfileStampSide, width: CGFloat) -> some View {
        if stamps.indices.contains(side.id) {
            let country = stamps[side.id]
            let index = countries.count { $0.id < country.id }
            let art = StampBookArtwork(country: country, index: index)
                .frame(width: width)
                .id(country.id)
                .transition(reduceMotion ? .identity : .scale(scale: 1.16).combined(with: .opacity))
            if let onSelect {
                Button.haptic { onSelect(side) } label: { art }
                    .buttonStyle(.plain)
                    .accessibilityLabel(side.title)
                    .accessibilityValue(country.name)
                    .accessibilityIdentifier("\(preview ? "preview" : "profile")Stamp_\(side)")
            } else {
                art.accessibilityElement(children: .ignore)
                    .accessibilityLabel(side.title)
                    .accessibilityValue(country.name)
            }
        } else {
            Image(systemName: "mappin.and.ellipse")
                .font(.system(size: width * 0.26))
                .frame(width: width * 0.78, height: width * 0.92)
                .background(Palette.paper, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(style: StrokeStyle(lineWidth: 1.5, dash: [4, 4])))
                .foregroundStyle(Palette.muted.opacity(0.46))
                .accessibilityHidden(true)
        }
    }
}

struct ProfileStampPicker<Portrait: View>: View {
    let countries: [Country]
    let stamps: [Country]
    @Binding var side: ProfileStampSide
    @Binding var draft: [Country]?
    @ViewBuilder let portrait: (CGFloat) -> Portrait
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var showAll = false

    var body: some View {
        VStack(spacing: 12) {
            VStack(spacing: 0) {
                Text("Profile preview").font(.footnote.weight(.medium)).foregroundStyle(Palette.muted)
                ProfileStampShelf(countries: countries, stamps: stamps, preview: true,
                                  onSelect: stamps.count > 1 ? { side = $0 } : nil, portrait: portrait)
            }
            if stamps.count > 1 {
                Picker("Stamp position", selection: $side) {
                    ForEach(ProfileStampSide.allCases) { slot in
                        Text(slot.title).tag(slot)
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("profileStampPosition")
                grid(Array(countries.prefix(10))).padding(.horizontal, 2)
                if countries.count > 10 {
                    Button.haptic("See all stamps", systemImage: "square.grid.3x3") { showAll = true }
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("allProfileStamps")
                }
            } else {
                Text(stamps.isEmpty ? "Log visits in Passport to add country stamps here."
                     : "Log another country in Passport to choose your two favorite stamps.")
                    .font(.footnote).multilineTextAlignment(.center).foregroundStyle(Palette.muted)
                    .accessibilityIdentifier("profileStampHint")
            }
        }
        .frame(maxWidth: .infinity)
        .foregroundStyle(Palette.pine)
        .sheet(isPresented: $showAll) {
            NavigationStack {
                ScrollView { grid(countries).padding(20) }
                    .background(Palette.paper)
                    .navigationTitle(side.title)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button.haptic("Cancel") { showAll = false }
                        }
                    }
            }
        }
    }

    private func grid(_ items: [Country]) -> some View {
        let columns = Array(repeating: GridItem(.flexible(minimum: 44, maximum: 116), spacing: 7),
                            count: typeSize.isAccessibilitySize ? 2 : 5)
        let codes = countries.map(\.id).sorted()
        let positions = Dictionary(uniqueKeysWithValues: zip(codes, codes.indices))
        return LazyVGrid(columns: columns, spacing: 8) {
            ForEach(items) { country in
                let selected = stamps.indices.contains(side.id) && stamps[side.id].id == country.id
                Button.haptic {
                    guard stamps.count == 2 else { return }
                    var next = stamps
                    if let previous = stamps.firstIndex(where: { $0.id == country.id }) {
                        next.swapAt(previous, side.id)
                    } else {
                        next[side.id] = country
                    }
                    withAnimation(reduceMotion ? nil : .bouncy(duration: 0.35)) { draft = next }
                    showAll = false
                } label: {
                    VStack(spacing: 0) {
                        StampBookArtwork(country: country, index: positions[country.id] ?? 0)
                        if typeSize.isAccessibilitySize {
                            Text(country.name).font(.caption).multilineTextAlignment(.center)
                        }
                    }
                    .background(selected ? Palette.card : Color.clear, in: RoundedRectangle(cornerRadius: 12))
                    .overlay {
                        if selected {
                            RoundedRectangle(cornerRadius: 12).stroke(Palette.pine, lineWidth: 2)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(country.name)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("chooseStamp_\(country.id)")
            }
        }
    }
}

enum ProfilePortrait: String, CaseIterable {
    case sam = "IntroAvatarB", fox = "ProfileFox", penguin = "ProfilePenguin", bear = "ProfileBear", ari = "IntroAvatarA"

    var name: String { String(describing: self).capitalized }

    var background: UIColor {
        self == .sam ? UIColor(red: 0.96, green: 0.84, blue: 0.71, alpha: 1)
                     : UIColor(red: 0.86, green: 0.90, blue: 0.82, alpha: 1)
    }

    // Bundled portraits use the same private upload and moderation flow as camera roll photos.
    func jpeg() -> Data? {
        guard let image = UIImage(named: rawValue) else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let bounds = CGRect(x: 0, y: 0, width: 512, height: 512)
        let photo = UIGraphicsImageRenderer(bounds: bounds, format: format).image { context in
            background.setFill()
            context.fill(bounds)
            image.draw(in: bounds)
        }
        guard let data = photo.jpegData(compressionQuality: 0.85),
              AvatarPhotoReference.isValidJPEG(data) else { return nil }
        return data
    }
}

struct ProfilePortraitPicker: View {
    let name: String
    let selection: ProfilePortrait?
    let hasPhoto: Bool
    let choose: (ProfilePortrait?) -> Void

    var body: some View {
        HStack(spacing: 4) {
            ForEach(ProfilePortrait.allCases, id: \.self) { item in
                option(item) {
                    Image(item.rawValue).resizable().scaledToFill()
                        .background(Color(uiColor: item.background))
                }
            }
            option(nil) {
                Circle().fill(Palette.pine.opacity(0.09))
                    .overlay {
                        Text(ProfileIdentity.initials(for: name))
                            .font(.system(size: 21, weight: .medium, design: .serif))
                            .foregroundStyle(Palette.pine)
                    }
            }
        }
        .frame(maxWidth: 360)
    }

    private func option<Content: View>(_ item: ProfilePortrait?, @ViewBuilder image: () -> Content) -> some View {
        let selected = item == selection && (item != nil || !hasPhoto)
        return Button.haptic { choose(item) } label: {
            image().aspectRatio(1, contentMode: .fit)
                .clipShape(Circle())
                .padding(3)
                .overlay {
                    if selected { Circle().stroke(Palette.pine, lineWidth: 2) }
                }
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item?.name ?? "Use my initials")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(item.map { "portrait_\($0.name)" } ?? (hasPhoto ? "removeProfilePhoto" : "portrait_initials"))
    }
}
