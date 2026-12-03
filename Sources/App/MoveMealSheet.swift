import SwiftUI
import CoreTransferable
import UniformTypeIdentifiers
import LiftCore

/// "Move Turkey chili": a day and a meal, starting on the meal's own, and Move
/// once one of them changes. The way to move a meal without dragging, so a
/// move is never a drag only: touch, keyboard, Switch Control and VoiceOver
/// all reach it (spec section 20). `PlanMove` does the move.
struct MoveMealSheet: View {
    let recipeName: String
    /// The plan's shown days.
    let days: [Date]
    let onMove: (Date, MealType) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var choice: PlanMoveChoice

    init(recipeName: String, dayKey: String, mealType: MealType, days: [Date],
         onMove: @escaping (Date, MealType) -> Void) {
        self.recipeName = recipeName
        self.days = days
        self.onMove = onMove
        _choice = State(initialValue: PlanMoveChoice(dayKey: dayKey, mealType: mealType))
    }

    var body: some View {
        NavigationStack {
            Form {
                Picker("Day", selection: $choice.dayKey) {
                    ForEach(days, id: \.self) { day in
                        Text(CookFormat.dayLabel(day)).tag(DayKey.make(from: day))
                    }
                }
                Picker("Meal", selection: $choice.mealType) {
                    ForEach(MealType.allCases) { type in
                        Text(type.displayName).tag(type)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .readableListMargins()
            .navigationTitle(PlanMoveChoice.title(recipeName))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Move") {
                        guard let day = days.first(where: { DayKey.make(from: $0) == choice.dayKey }) else { return }
                        onMove(day, choice.mealType)
                        dismiss()
                    }
                    .disabled(!choice.canMove)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// The glyph beside a planned meal's remove glyph: the row is too narrow for
/// the word, as it is for Remove. A 44pt target, spoken "Move Turkey chili".
struct MoveGlyphButton: View {
    let recipeName: String
    let action: () -> Void

    @ScaledMetric(relativeTo: .body) private var glyph: CGFloat = 14

    var body: some View {
        Button(action: action) {
            Image(systemName: "arrow.up.and.down.and.arrow.left.and.right")
                .font(.system(size: glyph, weight: .bold))
                .foregroundStyle(Theme.accentText)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Move \(recipeName)")
    }
}

extension UTType {
    /// A planned meal being dragged inside LIFT: its id and nothing else.
    /// Declared in project.yml (`UTExportedTypeDeclarations`), and read by no
    /// other app.
    static let liftPlannedMeal = UTType(exportedAs: "com.dugcanlift.lift.planned-meal")
}

/// What a drag of a planned meal carries: only its id.
struct PlannedMealDrag: Codable, Transferable {
    let id: UUID

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .liftPlannedMeal)
    }
}

/// A planned meal that is not logged can be dragged; a logged one cannot.
struct MealDragSource: ViewModifier {
    let meal: PlannedMeal

    func body(content: Content) -> some View {
        if PlanMove.canMove(meal) {
            content
                .contentShape(.dragPreview, RoundedRectangle(cornerRadius: 8))
                .draggable(PlannedMealDrag(id: meal.id)) {
                    Text(meal.recipeName)
                        .font(Theme.body)
                        .padding(8)
                        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 8))
                }
        } else {
            content
        }
    }
}

/// One meal slot as a drop target: outlined in the accent while a meal is
/// over it, no words.
struct DropSlot: ViewModifier {
    let id: String
    @Binding var target: String?
    let onDrop: ([UUID]) -> Bool

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .overlay {
                if target == id {
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(Theme.accent, lineWidth: 2)
                        .padding(-4)
                        .accessibilityHidden(true)
                }
            }
            .dropDestination(for: PlannedMealDrag.self) { items, _ in
                target = nil
                return onDrop(items.map(\.id))
            } isTargeted: { over in
                if over {
                    target = id
                } else if target == id {
                    target = nil
                }
            }
    }
}
