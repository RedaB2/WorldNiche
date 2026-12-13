import SwiftUI

/// Select a range of the immutable visit memory. Neither opening the picker
/// nor changing the selection puts its contents on the postcard.
struct JournalExcerptPicker: View {
    @Environment(\.dismiss) private var dismiss
    let memory: String
    let limit: Int
    let accept: (String) -> Void
    @State private var selection = ""

    private var valid: Bool {
        !selection.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && selection.count <= limit
    }

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("Press and hold a word, then drag the handles. Only the text you select can go on this postcard.")
                            .font(.subheadline).foregroundStyle(Palette.muted)
                        MemorySelection(memory: memory, selection: $selection)
                            .frame(height: max(145, proxy.size.height * 0.5))
                            .background(Palette.card, in: RoundedRectangle(cornerRadius: 18))
                            .accessibilityIdentifier("journalSelection")
                        Text("\(selection.count) of \(limit) characters selected")
                            .font(.footnote.monospacedDigit())
                            .foregroundStyle(selection.count > limit ? Palette.clay : Palette.muted)
                        if valid {
                            Text(verbatim: selection).frame(maxWidth: .infinity, alignment: .leading)
                                .accessibilityIdentifier("selectedExcerpt")
                        }
                    }
                    .padding(20).frame(maxWidth: 620).frame(maxWidth: .infinity)
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button.haptic {
                    guard valid else { return }
                    accept(selection)
                    dismiss()
                } label: {
                    Label("Add to postcard", systemImage: "text.quote")
                        .frame(maxWidth: .infinity)
                }
                .controlSize(.large).buttonStyle(.borderedProminent)
                .tint(Palette.forest).foregroundStyle(.white).disabled(!valid)
                .accessibilityIdentifier("addExcerpt")
                .frame(maxWidth: 580).padding()
                .frame(maxWidth: .infinity).background(Palette.paper)
            }
            .background(Palette.paper).foregroundStyle(Palette.pine)
            .navigationTitle("Choose an excerpt").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}

private struct MemorySelection: UIViewRepresentable {
    let memory: String
    @Binding var selection: String

    func makeCoordinator() -> Coordinator { Coordinator(selection: $selection) }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        view.isSelectable = true
        view.writingToolsBehavior = .none
        view.dataDetectorTypes = []
        view.font = .preferredFont(forTextStyle: .body)
        view.adjustsFontForContentSizeCategory = true
        view.textColor = .label
        view.backgroundColor = .clear
        view.textContainerInset = UIEdgeInsets(top: 16, left: 12, bottom: 16, right: 12)
        view.text = memory
        view.delegate = context.coordinator
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {}

    final class Coordinator: NSObject, UITextViewDelegate {
        @Binding var selection: String
        init(selection: Binding<String>) { _selection = selection }

        func textViewDidChangeSelection(_ textView: UITextView) {
            let text = textView.text ?? ""
            guard let range = Range(textView.selectedRange, in: text), !range.isEmpty,
                  text.indices.contains(range.lowerBound),
                  range.upperBound == text.endIndex || text.indices.contains(range.upperBound) else {
                selection = ""
                return
            }
            selection = String(text[range])
        }
    }
}
