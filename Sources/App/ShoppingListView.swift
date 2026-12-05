import SwiftUI
import SwiftData
import AVFoundation
import VisionKit
import LiftCore

// MARK: - Shopping

/// The week's shopping: the lines the plan makes, plus the lines the person
/// added themselves, in one list (`ShoppingRows`).
///
/// From the top: "Add an item" with Add (and Scan where the camera can read a
/// barcode), Share and Print, the lines, then Clear ticks. Derived lines come
/// and go with the plan; added lines and notes stay until the person removes
/// them. Nothing here reaches a plan, a total or a share to a coach.
struct ShoppingListView: View {
    @Environment(\.modelContext) private var context

    @Query private var planned: [PlannedMeal]
    @Query private var recipes: [Recipe]
    @Query private var checks: [ShoppingListCheck]
    @Query private var addedItems: [AddedShoppingItem]
    @Query private var notes: [ShoppingNote]
    @Environment(\.pageWidth) private var pageWidth
    /// "Group by aisle": on by default, kept per device, not in a backup.
    @AppStorage(ShoppingWords.groupByAisleKey) private var groupByAisle = true

    @State private var newItem = ""
    @FocusState private var addFieldFocused: Bool

    /// The line whose note is open, and what the field holds.
    @State private var editingNote: ShoppingRow?
    @State private var noteDraft = ""

    @State private var scanning = false
    @State private var scanOutcome: BarcodeLookup.Outcome?
    @State private var scannerLostCamera = false
    @State private var scanMessage: ScanMessage?

    private enum ScanMessage: Identifiable {
        case miss, didNotScanCleanly, cameraUnavailable

        var id: Self { self }

        var text: String {
            switch self {
            case .miss: return ShoppingWords.scanMiss
            case .didNotScanCleanly: return Barcode.didNotScanCleanlyMessage
            case .cameraUnavailable: return ScanAvailability.unavailableMessage
            }
        }
    }

    var body: some View {
        let rows = ShoppingListEdits.rows(planned: upcoming, recipes: recipes, checks: checks,
                                          items: addedItems, notes: notes)
        let anyTicked = rows.contains(where: \.checked)

        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                addRow
                    .frame(maxWidth: AdaptiveLayout.readableWidth, alignment: .leading)

                if rows.isEmpty {
                    Text("Nothing planned for the next week, so there is nothing to buy yet.")
                        .font(Theme.detail)
                        .foregroundStyle(Theme.textSecondary)
                } else {
                    shareAndPrint(ShoppingRows.text(rows, grouped: groupByAisle))
                        .frame(maxWidth: AdaptiveLayout.readableWidth, alignment: .leading)

                    Toggle(ShoppingWords.groupByAisle, isOn: $groupByAisle)
                        .font(Theme.body)
                        .foregroundStyle(Theme.textPrimary)
                        .tint(Theme.accent)
                        .frame(maxWidth: AdaptiveLayout.readableWidth, alignment: .leading)

                    if groupByAisle {
                        // A heading per aisle that has a line, then that
                        // aisle's lines in the list's own order.
                        ForEach(ShoppingRows.grouped(rows), id: \.aisle) { group in
                            Text(group.aisle.title)
                                .font(Theme.cardTitle)
                                .foregroundStyle(Theme.accentText)
                                .accessibilityAddTraits(.isHeader)
                                .padding(.top, 6)
                            grid(group.rows)
                        }
                    } else {
                        grid(rows)
                    }

                    if anyTicked {
                        VStack(alignment: .leading, spacing: 2) {
                            Button("Clear ticks") { clearTicks() }
                                .font(Theme.detail.weight(.semibold))
                                .foregroundStyle(Theme.accentText)
                                .buttonStyle(.plain)
                                .frame(minHeight: 44)
                            Text(ShoppingWords.clearTicksFootnote)
                                .font(Theme.detail)
                                .foregroundStyle(Theme.textSecondary)
                        }
                        .padding(.top, 4)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 40)
            .adaptivePageWidth()
        }
        .scrollDismissesKeyboard(.interactively)
        .alert(ShoppingWords.note, isPresented: Binding(
            get: { editingNote != nil },
            set: { if !$0 { editingNote = nil } }
        ), presenting: editingNote) { row in
            TextField(ShoppingWords.notePlaceholder, text: $noteDraft)
            Button("Save") { ShoppingListEdits.setNote(noteDraft, on: row, in: context) }
            Button("Cancel", role: .cancel) {}
        } message: { row in
            Text(row.name)
        }
        .fullScreenCover(isPresented: $scanning, onDismiss: scannerDismissed) {
            scannerScreen
        }
        .alert(scanMessage?.text ?? "", isPresented: Binding(
            get: { scanMessage != nil },
            set: { if !$0 { scanMessage = nil } }
        ), presenting: scanMessage) { message in
            switch message {
            case .didNotScanCleanly:
                Button("Try again") { scanning = true }
                Button("Cancel", role: .cancel) {}
            case .miss:
                Button("OK", role: .cancel) { addFieldFocused = true }
            case .cameraUnavailable:
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
                Button("Cancel", role: .cancel) {}
            }
        }
    }

    private func grid(_ rows: [ShoppingRow]) -> some View {
        AdaptiveGrid(columns: AdaptiveLayout.columns(
            for: AdaptiveLayout.contentWidth(forPage: pageWidth), maxColumns: 3), spacing: 10) {
            ForEach(rows) { row in
                card(row)
            }
        }
    }

    /// Only what is still ahead. A list that keeps yesterday's shopping on it
    /// stops being a list you trust.
    private var upcoming: [PlannedMeal] {
        let today = DayKey.today
        return planned.filter { $0.dayKey >= today }
    }

    // MARK: Add

    private var addRow: some View {
        HStack(spacing: 8) {
            TextField(ShoppingWords.addPlaceholder, text: $newItem)
                .font(Theme.body)
                .foregroundStyle(Theme.textPrimary)
                .focused($addFieldFocused)
                .submitLabel(.done)
                .onSubmit(addTyped)
                .padding(.horizontal, Theme.cardPadding)
                .padding(.vertical, 12)
                .liftCardBackground()

            // The padding and fill inside the label, so the whole pill takes
            // the tap and not only the word.
            Button(action: addTyped) {
                Text(ShoppingWords.add)
                    .font(Theme.control)
                    .foregroundStyle(Theme.onAccent)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 44)
                    .background(Theme.accent, in: RoundedRectangle(cornerRadius: Theme.chipRadius))
                    .contentShape(Rectangle())
            }
                .buttonStyle(.plain)
                .disabled(ShoppingRows.itemText(newItem) == nil)
                .opacity(ShoppingRows.itemText(newItem) == nil ? 0.55 : 1)

            // Only where the camera can read a barcode, as in food search: no
            // camera, an older device and the simulator have no Scan at all.
            if scanAvailability != .unsupported {
                Button(action: startScan) {
                    Label(ShoppingWords.scan, systemImage: "barcode.viewfinder")
                        .font(Theme.control)
                        .foregroundStyle(Theme.accentText)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 44)
                        .liftCardBackground()
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func addTyped() {
        guard ShoppingListEdits.add(newItem, in: context) != nil else { return }
        newItem = ""
    }

    // MARK: Share and Print

    /// Both from `ShoppingRows.text`, the rows the screen shows in the order
    /// it shows them, so what is sent cannot disagree with the screen.
    private func shareAndPrint(_ text: String) -> some View {
        HStack(spacing: 10) {
            ShareLink(item: text) {
                Label("Share", systemImage: "square.and.arrow.up")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)

            Button {
                TextPrinting.present(title: String(localized: "Shopping list"), text: text)
            } label: {
                Label("Print", systemImage: "printer")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
        }
        .tint(Theme.accentText)
        .foregroundStyle(Theme.accentText)
        .scaledFont(size: 15, weight: .semibold)
    }

    // MARK: A line

    @ViewBuilder
    private func card(_ row: ShoppingRow) -> some View {
        let line = HStack(alignment: .top, spacing: 0) {
            Button {
                ShoppingListEdits.toggle(row.tickKey, in: context)
                // So a later tick from the watch, made before this one, loses.
                ShoppingTickTimes(defaults: .standard).record([row.tickKey], at: .now)
            } label: {
                HStack(alignment: .top, spacing: 12) {
                    // textSecondary, not hairline: an empty box needs 3:1 to be
                    // seen at all (hairline was about 1.4:1).
                    Image(systemName: row.checked ? "checkmark.square.fill" : "square")
                        .scaledFont(size: 18)
                        .foregroundStyle(row.checked ? Theme.accentText : Theme.textSecondary)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(row.name)
                            .font(Theme.body)
                            .foregroundStyle(row.checked ? Theme.textSecondary : Theme.textPrimary)
                            .strikethrough(row.checked, color: Theme.textSecondary)

                        if !row.amounts.isEmpty {
                            Text(ShoppingAmountFormat.label(row.amounts))
                                .font(Theme.detail)
                                .foregroundStyle(Theme.textSecondary)
                        }

                        // Ingredients that never parsed. Shown verbatim so nothing
                        // silently drops off the list you shop from.
                        ForEach(row.unparsed, id: \.self) { raw in
                            Text(raw)
                                .font(Theme.detail)
                                .foregroundStyle(Theme.textSecondary)
                        }

                        if let note = row.note {
                            Text(note)
                                .font(Theme.detail)
                                .italic()
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding([.leading, .vertical], Theme.cardPadding)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityValue(row.checked ? "Checked" : "Not checked")
            .accessibilityAddTraits(.isToggle)
            .modifier(RemoveAction(row: row, remove: remove))

            Button {
                noteDraft = row.note ?? ""
                editingNote = row
            } label: {
                Text(ShoppingWords.note)
                    .font(Theme.detail.weight(.semibold))
                    .foregroundStyle(Theme.accentText)
                    .padding(.horizontal, 12)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.top, Theme.cardPadding - 12)
            .padding(.trailing, 4)
            .accessibilityLabel("\(ShoppingWords.note), \(row.name)")
        }
        .liftCardBackground()

        if row.addedID != nil {
            line
                .contextMenu {
                    Button(role: .destructive) { remove(row) } label: {
                        Label(ShoppingWords.remove, systemImage: "trash")
                    }
                }
                .modifier(SwipeToRemove { remove(row) })
        } else {
            line
        }
    }

    /// Remove, on the line's own accessibility element, for an added line.
    private struct RemoveAction: ViewModifier {
        let row: ShoppingRow
        let remove: (ShoppingRow) -> Void

        func body(content: Content) -> some View {
            if row.addedID != nil {
                content.accessibilityAction(named: ShoppingWords.remove) { remove(row) }
            } else {
                content
            }
        }
    }

    /// Removes an added line and its tick, with Undo.
    private func remove(_ row: ShoppingRow) {
        guard let id = row.addedID,
              let item = addedItems.first(where: { $0.id == id }) else { return }
        let snapshot = ShoppingRows.Added(item)
        let wasTicked = row.checked
        ShoppingListEdits.remove([id], in: context)
        UndoToastCenter.shared.show(String(localized: "Removed \(row.name)")) { [context] in

            ShoppingListEdits.restore([snapshot], in: context)
            if wasTicked { ShoppingListEdits.toggle(row.tickKey, in: context) }
        }
    }

    private func clearTicks() {
        let keys = ShoppingListEdits.rows(in: context).map(\.tickKey)
        ShoppingListEdits.clearTicks(in: context)
        ShoppingTickTimes(defaults: .standard).record(keys, at: .now)
    }

    // MARK: Scan

    /// Read fresh each time, so a tap after coming back from Settings sees
    /// the camera as it is now.
    private var scanAvailability: ScanAvailability {
        ScanAvailability.current(isSupported: DataScannerViewController.isSupported,
                                 isAvailable: DataScannerViewController.isAvailable,
                                 cameraAccess: .init(AVCaptureDevice.authorizationStatus(for: .video)))
    }

    private var scannerScreen: some View {
        NavigationStack {
            BarcodeScannerView { raw, symbology in
                scanOutcome = BarcodeLookup.look(up: raw, symbology: symbology, in: context)
                scanning = false
            } onUnavailable: {
                scannerLostCamera = true
                scanning = false
            }
            .ignoresSafeArea()
            .navigationTitle("Scan a barcode")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { scanning = false }
                }
            }
        }
        .liftAppearance()
    }

    /// The first tap on a phone never asked asks for the camera, as food
    /// search does.
    private func startScan() {
        switch scanAvailability {
        case .ready: scanning = true
        case .needsPermission:
            Task { @MainActor in
                _ = await AVCaptureDevice.requestAccess(for: .video)
                if scanAvailability == .ready {
                    scanning = true
                } else {
                    scanMessage = .cameraUnavailable
                }
            }
        case .unavailable: scanMessage = .cameraUnavailable
        case .unsupported: break
        }
    }

    /// Runs once the cover has gone, so whatever comes next is the only
    /// presentation in flight.
    private func scannerDismissed() {
        if scannerLostCamera {
            scannerLostCamera = false
            scanMessage = .cameraUnavailable
            return
        }
        guard let outcome = scanOutcome else { return }
        scanOutcome = nil
        switch ShoppingListEdits.addScanned(outcome, in: context) {
        case .add: break
        case .miss: scanMessage = .miss
        case .didNotScanCleanly: scanMessage = .didNotScanCleanly
        }
    }
}

// MARK: - Swipe to remove

/// Swipe an added line left to show Remove; a long swipe removes it outright.
///
/// Hand-built because the list is a grid of cards in a `ScrollView`, not a
/// `List`, and `.swipeActions` exists only on a `List` row. A simultaneous
/// gesture that acts only on a mostly horizontal drag, so the page still
/// scrolls under a vertical one and a tap still ticks. Remove is also in the
/// card's long-press menu and an accessibility action, so the swipe is never
/// the only way.
private struct SwipeToRemove: ViewModifier {
    let remove: () -> Void

    @State private var offset: CGFloat = 0
    @State private var settled: CGFloat = 0
    /// Set once a drag has gone mostly sideways; a scroll never sets it, so
    /// its end cannot open or close anything.
    @State private var tracking = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let reveal: CGFloat = 96

    func body(content: Content) -> some View {
        content
            .offset(x: offset)
            .background(alignment: .trailing) {
                if offset < 0 {
                    Button(action: removeNow) {
                        Text(ShoppingWords.remove)
                            .font(Theme.control)
                            .foregroundStyle(Theme.onAccent)
                            .lineLimit(1)
                            .fixedSize()
                            .frame(width: max(-offset, reveal), alignment: .center)
                            .frame(maxHeight: .infinity)
                            .background(Theme.accent, in: RoundedRectangle(cornerRadius: Theme.cardRadius))
                    }
                    .buttonStyle(.plain)
                    // The accessibility action on the line says this already.
                    .accessibilityHidden(true)
                }
            }
            .clipped()
            .simultaneousGesture(
                DragGesture(minimumDistance: 20)
                    .onChanged { value in
                        let dx = value.translation.width
                        if !tracking {
                            guard abs(dx) > abs(value.translation.height) * 1.5 else { return }
                            tracking = true
                        }
                        offset = min(0, settled + dx)
                    }
                    .onEnded { value in
                        guard tracking else { return }
                        tracking = false
                        let end = min(0, settled + value.translation.width)
                        if end < -reveal * 2 {
                            removeNow()
                            return
                        }
                        settled = end < -reveal / 2 ? -reveal : 0
                        move { offset = settled }
                    }
            )
    }

    private func removeNow() {
        tracking = false
        settled = 0
        offset = 0
        remove()
    }

    private func move(_ change: () -> Void) {
        if reduceMotion { change() } else { withAnimation(.snappy(duration: 0.2)) { change() } }
    }
}
