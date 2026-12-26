import SwiftUI

extension View {
    /// Preserve native Form and List behavior, including swipe actions and grouped corners.
    func paperList() -> some View {
        scrollContentBackground(.hidden)
            .background(Palette.paper)
            .tint(Palette.pine)
            .navigationBarTitleDisplayMode(.inline)
    }

    func paperRows() -> some View {
        listRowBackground(Palette.card)
            .listRowSeparatorTint(Palette.line)
    }
}

struct PaperSectionTitle: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .textCase(nil)
            .scaledFont(size: 21, design: .serif)
            .foregroundStyle(Palette.pine)
            .fixedSize(horizontal: false, vertical: true)
    }
}

struct PaperNotice: View {
    let symbol: String
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: symbol).font(.title2).foregroundStyle(Palette.clay)
                .accessibilityHidden(true)
            Text(title).scaledFont(size: 25, design: .serif).foregroundStyle(Palette.pine)
                .accessibilityAddTraits(.isHeader)
            Text(detail).font(.subheadline).foregroundStyle(Palette.muted)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 8)
    }
}
