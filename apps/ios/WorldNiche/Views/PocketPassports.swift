import SwiftUI

/// The parent supplies a nonempty directory. Keep only the selection, never a
/// snapshot of a friend's profile or grants, as the directory refreshes.
struct PocketPassports: View {
    let friends: [ExplorerFriend]
    let directory: FriendPassports
    let open: (ExplorerFriend) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.layoutDirection) private var direction
    @State private var selection: UUID?
    @State private var page = 0
    @State private var drag: CGFloat = 0

    private var index: Int { friends.firstIndex { $0.id == selection } ?? 0 }
    private var motion: Animation? { reduceMotion ? nil : .snappy(duration: 0.38, extraBounce: 0.03) }

    var body: some View {
        let current = index
        let single = friends.count == 1
        VStack(spacing: 4) {
            PocketFan(friends: friends, directory: directory, index: current, page: page,
                      position: CGFloat(page) + drag, select: choose, open: open)
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                .gesture(CarouselPan { translation, velocity in
                    guard !single else { return }
                    let sign: CGFloat = direction == .rightToLeft ? 1 : -1
                    if let velocity {
                        let distance = (translation + velocity * 0.12) * sign
                        move(abs(distance) > 46 ? (distance > 0 ? 1 : -1) : 0)
                    } else if !reduceMotion {
                        let progress = min(1, max(-1, translation * sign / 175))
                        drag = friends.count == 2 ? (current == 0 ? abs(progress) : -abs(progress)) : progress
                    }
                })
                .padding(.horizontal, -23)
            if !single {
                HStack(spacing: 12) {
                    arrow(previous: true)
                    Text("\(current + 1) of \(friends.count)")
                        .font(.subheadline.weight(.medium)).monospacedDigit()
                        .foregroundStyle(Palette.muted)
                        .frame(minWidth: 64)
                        .accessibilityIdentifier("pocketPosition")
                    arrow(previous: false)
                }
                portraits(active: friends[current].id)
            }
        }
        .foregroundStyle(Palette.pine)
        .onChange(of: friends.map(\.id), initial: true) { _, ids in
            if !ids.contains(where: { $0 == selection }) { selection = ids.first }
            drag = 0
        }
    }

    private func arrow(previous: Bool) -> some View {
        Button.haptic { move(previous ? -1 : 1) } label: {
            Image(systemName: previous ? "chevron.backward" : "chevron.forward")
                .font(.body.weight(.semibold))
                .frame(width: 44, height: 44)
                .background(Palette.card, in: Circle())
                .overlay(Circle().strokeBorder(Palette.line))
                .shadow(color: .black.opacity(0.06), radius: 2, y: 2)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(previous ? "Previous passport" : "Next passport")
        .accessibilityIdentifier(previous ? "pocketPrevious" : "pocketNext")
    }

    private func portraits(active: UUID) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 3) {
                    ForEach(friends) { friend in
                        let selected = friend.id == active
                        Button.haptic { choose(friend.id) } label: {
                            PocketPortrait(friend: friend, size: 36)
                                .overlay(Circle().strokeBorder(Palette.pine, lineWidth: 2.5)
                                    .padding(-4).opacity(selected ? 1 : 0))
                                .offset(y: selected ? -3 : 0)
                                .frame(width: 44, height: 54)
                                .contentShape(Rectangle())
                        }
                        .id(friend.id)
                        .buttonStyle(.plain)
                        .accessibilityLabel("Show \(ProfileIdentity.displayName(for: friend.displayName))’s passport")
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .accessibilityIdentifier("pocketPick-\(friend.id.uuidString)")
                    }
                }
                .padding(.horizontal, 1)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .defaultScrollAnchor(.center, for: .alignment)
            .onChange(of: active, initial: true) { old, id in
                withAnimation(old == id ? nil : motion) { proxy.scrollTo(id, anchor: .center) }
            }
        }
    }

    private func choose(_ id: UUID) {
        guard let target = friends.firstIndex(where: { $0.id == id }) else { return }
        let delta = target - index
        // Cross the seam in one step. Distant portrait jumps skip intermediate books.
        move(abs(delta) == friends.count - 1 ? -delta.signum() : delta)
    }

    private func move(_ step: Int) {
        withAnimation(abs(step) > 1 ? nil : motion) {
            let target = (index + step + friends.count) % friends.count
            page += friends.count == 2 ? target - index : step
            selection = friends[target].id
            drag = 0
        }
    }
}

/// Continuous page coordinates let the two covers pass edge to edge before
/// their stacking order changes. Only draw the books visible in the fan.
private struct PocketFan: View, Animatable {
    let friends: [ExplorerFriend]
    let directory: FriendPassports
    let index: Int
    let page: Int
    var position: CGFloat
    let select: (UUID) -> Void
    let open: (ExplorerFriend) -> Void
    @Environment(SocialStore.self) private var social
    @Environment(\.layoutDirection) private var direction

    private var radius: Int { min(2, (friends.count - 1) / 2) }

    nonisolated var animatableData: CGFloat {
        get { position }
        set { position = newValue }
    }

    var body: some View {
        let middle = Int(position.rounded())
        let slots = friends.count == 2 ? (page - index)...(page - index + 1) : (middle - radius)...(middle + radius)
        ZStack {
            ForEach(slots, id: \.self) { slot in
                let n = ((index + slot - page) % friends.count + friends.count) % friends.count
                let distance = CGFloat(slot) - position
                book(n, distance: distance)
            }
        }
        .padding(.top, 3)
        .padding(.bottom, 16)
    }

    private func book(_ n: Int, distance: CGFloat) -> some View {
        let friend = friends[n]
        let current = n == index
        let ink = PocketBinding.color(n)
        let totals = directory.passport(friend.id, in: social)?.pocketTotals
        let name = ProfileIdentity.displayName(for: friend.displayName)
        let depth = abs(distance)
        let sign: CGFloat = direction == .rightToLeft ? -1 : 1
        let separation: CGFloat = depth < 1 ? sin(.pi * depth) * 80 : 0
        let opacity = friends.count == 2 ? 1 : max(0, min(1, (CGFloat(radius) + 0.5 - depth) * 2))
        let x = distance * 30 + (distance < 0 ? -separation : separation)
        return Button.haptic {
            if current { open(friend) } else { select(friend.id) }
        } label: {
            PocketCover(friend: friend, name: name, totals: totals, color: ink)
                .opacity(max(0, min(1, (1 - depth) * 3)))
                .background(PocketBinding(color: ink))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel([name, totals?.replacingOccurrences(of: " · ", with: ", ")].compactMap { $0 }.joined(separator: ", "))
        .accessibilityHint("Open passport")
        .accessibilityIdentifier("friend-\(friend.id.uuidString)")
        .accessibilityHidden(!current)
        .scaleEffect(1 - depth * 0.05)
        .rotationEffect(.degrees(sign * distance * 10), anchor: UnitPoint(x: 0.5, y: 0.92))
        .offset(x: sign * x, y: depth * 6)
        .opacity(opacity)
        .zIndex(-depth)
    }
}

private struct PocketPortrait: View {
    let friend: ExplorerFriend
    let size: CGFloat

    var body: some View {
        ProfilePhotoAvatar(symbol: friend.avatar, displayName: friend.displayName, path: friend.avatarPath, size: size)
            .background(Palette.card, in: Circle())
    }
}

private struct PocketCover: View {
    let friend: ExplorerFriend
    let name: String
    let totals: String?
    let color: Color
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        VStack(spacing: 0) {
            Text("PASSPORT")
                .font(.system(size: 12, weight: .semibold, design: .monospaced)).tracking(3.8)
            PocketPortrait(friend: friend, size: 58)
                .overlay(Circle().stroke(PocketBinding.gold, lineWidth: 1.5).padding(-3))
                .frame(width: 116, height: 90)
                .background(PocketSeal())
            Text(name)
                .scaledFont(size: 24, weight: .semibold, design: .serif)
                .foregroundStyle(Color(red: 1, green: 0.95, blue: 0.82))
                .lineLimit(2).minimumScaleFactor(0.58)
            Text(totals ?? " ")
                .font(.caption).monospacedDigit()
                .foregroundStyle(.white.opacity(0.94))
                .minimumScaleFactor(0.9)
                .padding(.top, 3)
            ZStack {
                RoundedRectangle(cornerRadius: 2)
                Rectangle().fill(color).frame(height: 1.5)
                Circle().fill(PocketBinding.gold).stroke(color, lineWidth: 1.6).frame(width: 8, height: 8)
            }
            .frame(width: 23, height: 15)
            .padding(.top, 7)
        }
        .multilineTextAlignment(.center)
        .foregroundStyle(PocketBinding.gold)
        .padding(.horizontal, 15)
        .padding(.vertical, 15)
        .frame(width: type.isAccessibilitySize ? 254 : 170)
        .frame(minHeight: 206)
    }
}

private struct PocketBinding: View {
    let color: Color
    static let gold = Color(red: 0.97, green: 0.83, blue: 0.53)
    static func color(_ index: Int) -> Color {
        let inks = [0x1c4339, 0x7e3729, 0x334e69, 0x3e5d49, 0x75384c, 0x15626a, 0x924e24, 0x404e67]
        let ink = inks[index % inks.count]
        return Color(red: Double(ink >> 16) / 255, green: Double((ink >> 8) & 255) / 255, blue: Double(ink & 255) / 255)
    }

    var body: some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: 7, bottomLeadingRadius: 7,
                                           bottomTrailingRadius: 19, topTrailingRadius: 19)
        shape.fill(LinearGradient(colors: [color.mix(with: .white, by: 0.08), color, color.mix(with: .black, by: 0.12)],
                                  startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay(alignment: .leading) {
                LinearGradient(colors: [.black.opacity(0.22), .white.opacity(0.09), .black.opacity(0.17), .clear],
                               startPoint: .leading, endPoint: .trailing).frame(width: 18)
            }
            .clipShape(shape)
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(Self.gold.opacity(0.8), lineWidth: 0.9)
                    .padding(9).padding(.leading, 5)
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Self.gold.opacity(0.42), lineWidth: 0.55)
                    .padding(6).padding(.leading, 5)
            }
            .background(shape.fill(Color(red: 0.9, green: 0.84, blue: 0.69)).offset(y: 4))
            .background(shape.fill(color).offset(y: 7))
            .shadow(color: .black.opacity(0.24), radius: 7, y: 8)
    }
}

private struct PocketSeal: View {
    var body: some View {
        Canvas { context, size in
            context.translateBy(x: size.width / 2, y: size.height / 2)
            let oval = Path(ellipseIn: CGRect(x: -43, y: -27, width: 86, height: 54))
            for _ in 0..<14 {
                context.stroke(oval, with: .color(PocketBinding.gold.opacity(0.6)), lineWidth: 0.65)
                context.rotate(by: .degrees(180.0 / 14))
            }
        }
        .overlay {
            HStack {
                Image(systemName: "sparkle")
                Spacer()
                Image(systemName: "sparkle")
            }.font(.system(size: 10)).padding(.horizontal, 4)
        }
    }
}

struct EmptyPocketPassports: View {
    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                ForEach(-1...1, id: \.self) { i in
                    Image(systemName: i == 0 ? "person.badge.plus" : "globe")
                        .font(.title3).foregroundStyle(PocketBinding.gold)
                        .frame(width: 70, height: 90)
                        .background(PocketBinding(color: PocketBinding.color(i + 1)))
                        .rotationEffect(.degrees(Double(i) * 17), anchor: .bottom)
                        .offset(x: CGFloat(i) * 23, y: abs(CGFloat(i)) * 7)
                        .zIndex(i == 0 ? 1 : 0)
                }
            }
            .accessibilityHidden(true)
            .padding(.vertical, 24)
            Text("Travel together").scaledFont(size: 26, weight: .semibold, design: .serif)
                .foregroundStyle(Palette.pine)
            Text("Add a friend to compare your maps and see which countries you’ve both visited.")
                .font(.subheadline).foregroundStyle(Palette.muted)
                .frame(maxWidth: 300)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
    }
}
