import LiftKit
import LiftSync
import SwiftUI

/// The phone's shopping list, grouped by aisle as the phone sent it, one row
/// per line: the name, its amounts under it, its note under those, and a
/// tick. Read-mostly: a tick goes to the phone; nothing here adds, renames or
/// removes a line.
struct ShoppingListView: View {
    @EnvironmentObject private var session: WorkoutSessionModel
    @EnvironmentObject private var store: ShoppingListStore

    var body: some View {
        Group {
            switch store.state {
            case .noList:
                message(ShoppingWatchWords.noList)
            case .empty:
                message(ShoppingWatchWords.empty)
            case .list(let snapshot):
                List {
                    ForEach(snapshot.sections, id: \.aisle) { section in
                        Section {
                            ForEach(section.lines, id: \.key) { line in
                                row(line)
                            }
                        } header: {
                            Text(section.heading)
                        }
                    }
                }
            }
        }
        .navigationTitle(ShoppingWatchWords.title)
    }

    private func message(_ text: String) -> some View {
        ScrollView {
            Text(text)
                .font(.footnote)
                .foregroundStyle(DclTheme.muted)
                .multilineTextAlignment(.center)
                .padding()
        }
    }

    private func row(_ line: ShoppingListSnapshot.Line) -> some View {
        Button {
            session.toggleShoppingLine(line.key)
        } label: {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: line.ticked ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(line.ticked ? DclTheme.accentText : DclTheme.muted)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(line.name)
                        .strikethrough(line.ticked)
                        .foregroundStyle(line.ticked ? DclTheme.muted : DclTheme.text)
                    if !line.amounts.isEmpty {
                        Text(line.amounts)
                            .font(.footnote)
                            .foregroundStyle(DclTheme.muted)
                    }
                    if let note = line.note {
                        Text(note)
                            .font(.footnote)
                            .italic()
                            .foregroundStyle(DclTheme.muted)
                    }
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(line.ticked ? String(localized: "Checked") : String(localized: "Not checked"))
        .accessibilityAddTraits(.isToggle)
    }
}
