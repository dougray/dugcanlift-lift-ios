import SwiftUI
import LiftCore

/// A recipe's tags in the editor: each as a chip with a remove control, an
/// "Add tag" field, and the tags already used on other recipes as
/// suggestions under it. Edits a binding the editor holds, so nothing is
/// written until Save.
struct TagsField: View {
    @Binding var tags: [String]
    /// Every tag in use, in chip order, for the suggestions.
    let known: [String]

    @State private var typed = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !tags.isEmpty {
                FlowLayout(spacing: 8) {
                    ForEach(tags, id: \.self) { tag in
                        Button {
                            tags.removeAll { $0 == tag }
                        } label: {
                            HStack(spacing: 4) {
                                Text(tag)
                                Image(systemName: "xmark")
                                    .scaledFont(size: 11, weight: .semibold)
                            }
                            .font(Theme.detail.weight(.semibold))
                            .foregroundStyle(Theme.onAccent)
                            .padding(.horizontal, 10)
                            .frame(minHeight: 32)
                            .background(Theme.accent, in: Capsule())
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Remove tag \(tag)")
                    }
                }
            }

            HStack(spacing: 8) {
                TextField(TagWords.addTag, text: Binding(
                    get: { typed },
                    // The field stops at 40 characters; the rule never cuts.
                    set: { typed = String($0.prefix(RecipeTagStore.maxTypedLength)) }))
                    .textInputAutocapitalization(.never)
                    .submitLabel(.done)
                    .onSubmit { add(typed) }
                    .padding(8)
                    .background(Theme.background, in: .rect(cornerRadius: Theme.chipRadius))
                Button(TagWords.addTag) { add(typed) }
                    .font(Theme.detail.weight(.semibold))
                    .foregroundStyle(Theme.accentText)
                    .disabled(typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .frame(minHeight: 44)
            }

            let suggestions = RecipeTags.suggestions(typed: typed, existing: tags, chips: known)
            if !suggestions.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(suggestions.prefix(12), id: \.self) { tag in
                            Button { add(tag) } label: {
                                Text(tag)
                                    .font(Theme.detail)
                                    .foregroundStyle(Theme.accentText)
                                    .padding(.horizontal, 10)
                                    .frame(minHeight: 32)
                                    .overlay(Capsule().stroke(Theme.hairline))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    private func add(_ text: String) {
        tags = RecipeTags.normalize(tags + [text])
        typed = ""
    }
}

/// Lays chips out left to right, wrapping onto the next line.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews, width: proposal.width ?? .infinity)
        let height = rows.last.map { $0.y + $0.height } ?? 0
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for row in arrange(subviews, width: bounds.width) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: bounds.minY + row.y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
        }
    }

    private struct Row { var indices: [Int] = []; var y: CGFloat = 0; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [Row] {
        var rows: [Row] = []
        var current = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            if !current.indices.isEmpty, current.width + spacing + size.width > width {
                rows.append(current)
                current = Row(y: current.y + current.height + spacing)
            }
            current.width += (current.indices.isEmpty ? 0 : spacing) + size.width
            current.height = max(current.height, size.height)
            current.indices.append(index)
        }
        if !current.indices.isEmpty { rows.append(current) }
        return rows
    }
}
