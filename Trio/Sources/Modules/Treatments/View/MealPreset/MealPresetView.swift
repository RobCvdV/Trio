import CoreData
import Foundation
import SwiftUI

// MARK: - Model

/// Unit of a meal preset's portion. `.portion` means the preset has no size ("1 portion").
enum MealPortionUnit: String, CaseIterable, Identifiable {
    case portion
    case grams = "g"
    case milliliters = "ml"
    case pieces = "piece"

    var id: String { rawValue }

    /// Short unit shown after an amount, e.g. "100 g".
    var symbol: String {
        switch self {
        case .portion: String(localized: "portion", comment: "A meal preset portion without a size, e.g. '1 portion'")
        case .grams: String(localized: "g", comment: "Units for carbs")
        case .milliliters: String(localized: "ml", comment: "Milliliters, unit of a meal portion")
        case .pieces: String(localized: "pcs", comment: "Pieces, unit of a meal portion")
        }
    }

    /// Label in the unit picker of the preset editor.
    var pickerLabel: String {
        switch self {
        case .portion: String(localized: "Portion", comment: "Meal portion unit picker: no size")
        case .grams: String(localized: "g", comment: "Units for carbs")
        case .milliliters: String(localized: "ml", comment: "Milliliters, unit of a meal portion")
        case .pieces: String(localized: "Pieces", comment: "Meal portion unit picker: pieces")
        }
    }
}

/// One preset in the meal being composed, with a (fractional) number of portions.
/// Nutrient values are per portion and copied from the preset, so the meal stays intact if the preset is deleted.
struct MealItem: Identifiable, Equatable {
    let id: NSManagedObjectID
    let dish: String
    let carbs: Decimal
    let fat: Decimal
    let protein: Decimal
    /// Size of one portion in `portionUnit`, `nil` when the preset has no portion size.
    let portionAmount: Decimal?
    let portionUnit: MealPortionUnit
    /// Number of portions, e.g. 0.5 or 1.5.
    var quantity: Decimal

    init(preset: MealPresetStored, quantity: Decimal) {
        id = preset.objectID
        dish = preset.dish ?? ""
        carbs = preset.carbs?.decimalValue ?? 0
        fat = preset.fat?.decimalValue ?? 0
        protein = preset.protein?.decimalValue ?? 0
        portionAmount = preset.portionSize?.amount
        portionUnit = preset.portionSize?.unit ?? .portion
        self.quantity = quantity
    }

    var totalCarbs: Decimal { carbs * quantity }
    var totalFat: Decimal { fat * quantity }
    var totalProtein: Decimal { protein * quantity }

    /// Eaten amount in the portion's unit (e.g. 150 g), `nil` for presets without a portion size.
    var amount: Decimal? { portionAmount.map { $0 * quantity } }

    /// Number of portions for an entered amount: in the portion's unit when the preset has a size
    /// (150 g of a 100 g portion is 1.5), otherwise the amount already is a number of portions.
    func quantity(forAmount amount: Decimal) -> Decimal {
        guard let portionAmount, portionAmount > 0 else { return amount }
        return amount / portionAmount
    }
}

struct MealTotals: Equatable {
    var carbs: Decimal
    var fat: Decimal
    var protein: Decimal

    static let zero = MealTotals(carbs: 0, fat: 0, protein: 0)
}

extension MealPresetStored {
    /// The portion size, or `nil` when the preset is just "1 portion".
    var portionSize: (amount: Decimal, unit: MealPortionUnit)? {
        guard let unit = MealPortionUnit(rawValue: portionUnit ?? ""), unit != .portion,
              let amount = portionAmount?.decimalValue, amount > 0
        else { return nil }
        return (amount, unit)
    }

    /// e.g. "100 g", "2 pcs" or "1 portion".
    var portionLabel: String {
        guard let size = portionSize else { return MealFormat.portionLabel(amount: nil, unit: .portion) }
        return MealFormat.portionLabel(amount: size.amount, unit: size.unit)
    }
}

enum MealFormat {
    static let quickQuantities: [Decimal] = [
        Decimal(1) / 4, Decimal(1) / 2, Decimal(3) / 4, 1,
        Decimal(3) / 2, 2, Decimal(5) / 2, 3
    ]

    /// The −1, −½, +½ and +1 buttons below the quick choices in the amount popup.
    static let quantitySteps: [Decimal] = [-1, Decimal(-1) / 2, Decimal(1) / 2, 1]

    /// The amount after pressing a step button: never below zero, and a canonical `Decimal` (1.5 + 0.5 gives 2,
    /// not "2.0") so it compares equal to the quick-choice values and highlights the matching one.
    static func stepped(_ quantity: Decimal, by step: Decimal) -> Decimal {
        canonical(max(0, quantity + step))
    }

    /// Re-reads a `Decimal` from its own digits, which removes trailing zeros from its internal form.
    /// Foundation's `Decimal ==` can treat 2.0 and 2 as different.
    static func canonical(_ value: Decimal) -> Decimal {
        Decimal(string: NSDecimalNumber(decimal: value).stringValue, locale: Locale(identifier: "en_US_POSIX")) ?? value
    }

    /// "+½", "−1": label of a step button.
    static func stepLabel(_ step: Decimal) -> String {
        (step < 0 ? "−" : "+") + quantity(step < 0 ? -step : step)
    }

    private static let numberFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 1
        return formatter
    }()

    private static let quantityFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 2
        return formatter
    }()

    static func number(_ value: Decimal) -> String {
        numberFormatter.string(from: value as NSNumber) ?? "\(value)"
    }

    /// Number of portions, using fraction glyphs where possible: "½", "1½", "2¼". Other values as decimals.
    static func quantity(_ value: Decimal) -> String {
        let whole = value.rounded(scale: 0, roundingMode: .down)
        let fraction = value - whole
        let glyph: String? = switch fraction {
        case 0: ""
        case Decimal(1) / 4: "¼"
        case Decimal(1) / 2: "½"
        case Decimal(3) / 4: "¾"
        default: nil
        }
        guard let glyph else { return quantityFormatter.string(from: value as NSNumber) ?? "\(value)" }
        if whole == 0 { return glyph.isEmpty ? "0" : glyph }
        return (quantityFormatter.string(from: whole as NSNumber) ?? "\(whole)") + glyph
    }

    static func portionLabel(amount: Decimal?, unit: MealPortionUnit) -> String {
        guard let amount, unit != .portion else {
            return String(localized: "1 portion", comment: "Meal preset without a portion size")
        }
        return "\(number(amount)) \(unit.symbol)"
    }

    /// "28 g carbs", plus fat and protein when they are shown.
    static func nutrients(carbs: Decimal, fat: Decimal, protein: Decimal, showFatAndProtein: Bool) -> String {
        var parts = [String(localized: "\(number(carbs)) g carbs", comment: "Carbs of a meal preset or meal item")]
        if showFatAndProtein {
            if fat > 0 { parts.append(String(localized: "\(number(fat)) g fat", comment: "Fat of a meal preset or meal item")) }
            if protein > 0 {
                parts.append(String(localized: "\(number(protein)) g protein", comment: "Protein of a meal preset or meal item"))
            }
        }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Meal composer

/// The meal being put together, with its amounts, totals and the button to apply it to the treatment.
/// Food is added through `MealPresetPickerView`; amounts are changed here.
struct MealPresetView: View {
    @Bindable var state: Treatments.StateModel

    @Environment(\.colorScheme) var colorScheme
    @Environment(\.dismiss) var dismiss
    @Environment(AppState.self) var appState

    @State private var showPicker = false
    @State private var quantityEditor: MealItem?
    @State private var showClearMealConfirmation = false

    private var showFatAndProtein: Bool { state.useFPUconversion }

    var body: some View {
        NavigationStack {
            Form {
                currentMealSection
                if !state.mealItems.isEmpty {
                    totalsSection
                }
                if !state.mealItems.isEmpty || state.hasUnappliedMealChanges {
                    applyButton
                }
            }
            .scrollContentBackground(.hidden)
            .background(appState.trioBackgroundColor(for: colorScheme))
            .navigationTitle("Meal")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showPicker = true
                    } label: {
                        Label("Add Food", systemImage: "plus")
                    }
                }
            }
            .sheet(isPresented: $showPicker) {
                MealPresetPickerView(state: state)
            }
            .sheet(item: $quantityEditor) { item in
                MealQuantityEditor(
                    item: item,
                    displayFatAndProtein: showFatAndProtein,
                    onCommit: { quantity in
                        state.setMealQuantity(quantity, for: item.id)
                        quantityEditor = nil
                    },
                    onCancel: { quantityEditor = nil }
                )
                .presentationDetents([.medium, .large])
            }
            .confirmationDialog(
                "Clear the current meal?",
                isPresented: $showClearMealConfirmation,
                titleVisibility: .visible
            ) {
                Button("Clear Meal", role: .destructive) { state.clearMeal() }
            }
        }
    }

    // MARK: Current meal

    private var currentMealSection: some View {
        Section {
            if state.mealItems.isEmpty {
                Text("Nothing added yet. Choose food from your saved presets to put your meal together.")
                    .foregroundStyle(.secondary)
            }

            ForEach(state.mealItems) { item in
                mealItemRow(item)
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        Button(role: .destructive) {
                            state.removeMealItem(item.id)
                        } label: {
                            Label("Remove", systemImage: "trash")
                        }
                    }
            }

            Button {
                showPicker = true
            } label: {
                Label("Add Food", systemImage: "plus.circle.fill")
            }
        } header: {
            HStack {
                Text("Current Meal")
                Spacer()
                if !state.mealItems.isEmpty {
                    Button("Clear Meal") { showClearMealConfirmation = true }
                        .font(.caption)
                        .textCase(nil)
                        .tint(.orange)
                }
            }
        } footer: {
            if !state.mealItems.isEmpty {
                Text("Tap the amount to pick a fraction or enter the eaten weight. Swipe left to remove.")
            }
        }
        .listRowBackground(Color.chart)
    }

    private var totalsSection: some View {
        Section {
            let totals = state.mealTotals
            HStack {
                Text("Total").fontWeight(.semibold)
                Spacer()
                Text(MealFormat.nutrients(
                    carbs: totals.carbs,
                    fat: totals.fat,
                    protein: totals.protein,
                    showFatAndProtein: showFatAndProtein
                ))
                    .font(.subheadline)
                    .multilineTextAlignment(.trailing)
            }
        }
        .listRowBackground(Color.chart)
    }

    private func mealItemRow(_ item: MealItem) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.dish)
                    .lineLimit(1)
                Text(mealItemDetail(item))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 4)

            Button {
                state.removePortion(of: item.id)
            } label: {
                Image(systemName: "minus.circle.fill").font(.title3)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(Text("Remove one serving"))

            Button {
                quantityEditor = item
            } label: {
                Text(verbatim: "\(MealFormat.quantity(item.quantity))×")
                    .font(.body.monospacedDigit().weight(.semibold))
                    .frame(minWidth: 44)
                    .padding(.vertical, 4)
                    .padding(.horizontal, 6)
                    .background(Capsule().fill(Color.blue.opacity(0.15)))
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(Text("Change amount"))

            Button {
                state.addPortion(to: item.id)
            } label: {
                Image(systemName: "plus.circle.fill").font(.title3)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(Text("Add one serving"))
        }
        .tint(.blue)
    }

    private func mealItemDetail(_ item: MealItem) -> String {
        let nutrients = MealFormat.nutrients(
            carbs: item.totalCarbs,
            fat: item.totalFat,
            protein: item.totalProtein,
            showFatAndProtein: showFatAndProtein
        )
        guard let amount = item.amount else { return nutrients }
        return "\(MealFormat.number(amount)) \(item.portionUnit.symbol) · \(nutrients)"
    }

    // MARK: Apply

    private var applyButton: some View {
        let carbs = MealFormat.number(state.mealTotals.carbs)
        let canApply = state.hasUnappliedMealChanges
        return Button {
            state.applyMeal()
            dismiss()
        } label: {
            Text(canApply ? "Apply to Treatment (\(carbs) g)" : "Applied to Treatment")
                .font(.headline)
                .foregroundStyle(Color.white)
                .frame(maxWidth: .infinity, alignment: .center)
        }
        .disabled(!canApply)
        .listRowBackground(canApply ? Color(.systemBlue) : Color(.systemGray3))
        .shadow(radius: 3)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

// MARK: - Choosing food

/// Saved presets to choose from. Several can be ticked and added at once, each with one portion; the amount is set
/// afterwards on the meal itself. Presets are also created, edited and deleted here.
struct MealPresetPickerView: View {
    @Bindable var state: Treatments.StateModel

    @Environment(\.colorScheme) var colorScheme
    @Environment(\.dismiss) var dismiss
    @Environment(AppState.self) var appState

    @State private var searchText = ""
    @State private var selection: [NSManagedObjectID] = []
    @State private var presetEditor: PresetEditorTarget?
    @State private var presetToDelete: MealPresetStored?

    @FetchRequest(
        entity: MealPresetStored.entity(),
        sortDescriptors: [NSSortDescriptor(key: "dish", ascending: true)]
    ) var presets: FetchedResults<MealPresetStored>

    private struct PresetEditorTarget: Identifiable {
        let id = UUID()
        let preset: MealPresetStored?
    }

    private var showFatAndProtein: Bool { state.useFPUconversion }

    private var filteredPresets: [MealPresetStored] {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return Array(presets) }
        return presets.filter { ($0.dish ?? "").localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        presetEditor = PresetEditorTarget(preset: nil)
                    } label: {
                        Label("New Preset", systemImage: "plus")
                    }
                }
                .listRowBackground(Color.chart)

                Section {
                    if presets.isEmpty {
                        Text("No presets yet.")
                            .foregroundStyle(.secondary)
                    } else if filteredPresets.isEmpty {
                        Text("No presets found.")
                            .foregroundStyle(.secondary)
                    }

                    ForEach(filteredPresets, id: \.objectID) { preset in
                        presetRow(preset)
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button(role: .destructive) {
                                    presetToDelete = preset
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                                Button {
                                    presetEditor = PresetEditorTarget(preset: preset)
                                } label: {
                                    Label("Edit", systemImage: "pencil")
                                }
                                .tint(.blue)
                            }
                            .contextMenu {
                                Button {
                                    presetEditor = PresetEditorTarget(preset: preset)
                                } label: {
                                    Label("Edit Preset", systemImage: "pencil")
                                }
                                Button(role: .destructive) {
                                    presetToDelete = preset
                                } label: {
                                    Label("Delete Preset", systemImage: "trash")
                                }
                            }
                    }
                } header: {
                    Text("Saved Food")
                } footer: {
                    if !presets.isEmpty {
                        Text("Tick everything that is part of the meal. Swipe left to edit or delete a preset.")
                    }
                }
                .listRowBackground(Color.chart)
            }
            .scrollContentBackground(.hidden)
            .background(appState.trioBackgroundColor(for: colorScheme))
            .searchable(text: $searchText, prompt: Text("Search presets"))
            .navigationTitle("Add Food")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(selection.isEmpty ? "Add" : "Add (\(selection.count))") {
                        addSelection()
                    }
                    .disabled(selection.isEmpty)
                }
            }
            .sheet(item: $presetEditor) { target in
                AddMealPresetView(
                    preset: target.preset,
                    displayFatAndProtein: showFatAndProtein,
                    onSaved: { preset in
                        state.refreshMealItem(from: preset)
                        // A newly created preset is meant to be eaten: tick it right away.
                        if target.preset == nil, !isInMeal(preset), !selection.contains(preset.objectID) {
                            selection.append(preset.objectID)
                        }
                        presetEditor = nil
                    },
                    onCancel: { presetEditor = nil }
                )
            }
            .alert(
                "Delete preset '\(presetToDelete?.dish ?? "")'?",
                isPresented: Binding(
                    get: { presetToDelete != nil },
                    set: { if !$0 { presetToDelete = nil } }
                ),
                actions: {
                    Button("Cancel", role: .cancel) { presetToDelete = nil }
                    Button("Delete", role: .destructive) {
                        if let preset = presetToDelete {
                            selection.removeAll { $0 == preset.objectID }
                            state.deletePreset(preset)
                        }
                        presetToDelete = nil
                    }
                },
                message: { Text("The preset is removed from your list. Your current meal is not changed.") }
            )
        }
    }

    private func isInMeal(_ preset: MealPresetStored) -> Bool {
        state.mealQuantity(for: preset.objectID) > 0
    }

    private func presetRow(_ preset: MealPresetStored) -> some View {
        let inMeal = isInMeal(preset)
        let isSelected = selection.contains(preset.objectID)
        return Button {
            if isSelected {
                selection.removeAll { $0 == preset.objectID }
            } else {
                selection.append(preset.objectID)
            }
        } label: {
            HStack {
                Image(systemName: inMeal || isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(inMeal ? Color.secondary : (isSelected ? Color.blue : Color.secondary))
                VStack(alignment: .leading, spacing: 2) {
                    Text(preset.dish ?? "")
                        .foregroundStyle(inMeal ? .secondary : .primary)
                        .lineLimit(1)
                    Text(verbatim: "\(preset.portionLabel) · \(presetNutrients(preset))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if inMeal {
                    Text("In meal")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(inMeal)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func presetNutrients(_ preset: MealPresetStored) -> String {
        MealFormat.nutrients(
            carbs: preset.carbs?.decimalValue ?? 0,
            fat: preset.fat?.decimalValue ?? 0,
            protein: preset.protein?.decimalValue ?? 0,
            showFatAndProtein: showFatAndProtein
        )
    }

    private func addSelection() {
        // Keep the order in which the food was ticked.
        let chosen = selection.compactMap { id in presets.first { $0.objectID == id } }
        state.addPresets(chosen)
        dismiss()
    }
}

// MARK: - Quantity editor

/// Popup to set the amount of one meal item: quick fraction buttons, or a free amount
/// (in the portion's unit, e.g. grams, or in portions when the preset has no size).
struct MealQuantityEditor: View {
    let item: MealItem
    let displayFatAndProtein: Bool
    /// Called with the new number of portions; zero removes the item.
    let onCommit: (Decimal) -> Void
    let onCancel: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(AppState.self) private var appState

    @State private var quantity: Decimal
    @State private var amount: Decimal

    init(
        item: MealItem,
        displayFatAndProtein: Bool,
        onCommit: @escaping (Decimal) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.item = item
        self.displayFatAndProtein = displayFatAndProtein
        self.onCommit = onCommit
        self.onCancel = onCancel
        _quantity = State(initialValue: item.quantity)
        _amount = State(initialValue: item.amount ?? 0)
    }

    private var amountFormatter: NumberFormatter {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumIntegerDigits = 4
        formatter.maximumFractionDigits = item.portionAmount == nil ? 2 : 1
        return formatter
    }

    private var hasPortionSize: Bool { item.portionAmount != nil }

    private var amountBinding: Binding<Decimal> {
        guard hasPortionSize else { return $quantity }
        return Binding(
            get: { amount },
            set: { newValue in
                amount = newValue
                quantity = item.quantity(forAmount: newValue)
            }
        )
    }

    private func applyStep(_ step: Decimal) {
        quantity = MealFormat.stepped(quantity, by: step)
        if let portionAmount = item.portionAmount {
            amount = MealFormat.canonical(quantity * portionAmount)
        }
    }

    private func stepAccessibilityLabel(_ step: Decimal) -> LocalizedStringKey {
        switch step {
        case -1: "Remove one serving"
        case 1: "Add one serving"
        case let value where value < 0: "Remove half a serving"
        default: "Add half a serving"
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                        ForEach(MealFormat.quickQuantities, id: \.self) { value in
                            Button {
                                onCommit(value)
                            } label: {
                                Text(verbatim: "\(MealFormat.quantity(value))×")
                                    .font(.body.monospacedDigit().weight(.semibold))
                                    .frame(maxWidth: .infinity, minHeight: 36)
                            }
                            .buttonStyle(.bordered)
                            .tint(MealFormat.canonical(value) == MealFormat.canonical(quantity) ? Color.blue : Color.gray)
                        }
                    }
                    .padding(.vertical, 4)

                    // Step from the current amount without closing the popup; Done saves it.
                    HStack(spacing: 8) {
                        ForEach(MealFormat.quantitySteps, id: \.self) { step in
                            Button {
                                applyStep(step)
                            } label: {
                                Text(verbatim: MealFormat.stepLabel(step))
                                    .font(.body.monospacedDigit().weight(.semibold))
                                    .frame(maxWidth: .infinity, minHeight: 36)
                            }
                            .buttonStyle(.bordered)
                            .tint(step < 0 ? Color.orange : Color.green)
                            .disabled(step < 0 && quantity <= 0)
                            .accessibilityLabel(Text(stepAccessibilityLabel(step)))
                        }
                    }
                    .padding(.vertical, 4)
                } header: {
                    Text("Quick Choice")
                } footer: {
                    Text("Portions of \(MealFormat.portionLabel(amount: item.portionAmount, unit: item.portionUnit))")
                }
                .listRowBackground(Color.chart)

                Section {
                    HStack {
                        Text(hasPortionSize ? "Amount" : "Portions").fontWeight(.semibold)
                        Spacer()
                        TextFieldWithToolBar(
                            text: amountBinding,
                            placeholder: "0",
                            keyboardType: .decimalPad,
                            numberFormatter: amountFormatter,
                            unitsText: hasPortionSize ? item.portionUnit.symbol : "×"
                        )
                    }
                    if hasPortionSize {
                        Text(verbatim: "= \(MealFormat.quantity(quantity))× \(MealFormat.portionLabel(amount: item.portionAmount, unit: item.portionUnit))")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("Result")
                        Spacer()
                        Text(MealFormat.nutrients(
                            carbs: item.carbs * quantity,
                            fat: item.fat * quantity,
                            protein: item.protein * quantity,
                            showFatAndProtein: displayFatAndProtein
                        ))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.trailing)
                    }
                } header: {
                    Text("Enter Amount")
                }
                .listRowBackground(Color.chart)

                Section {
                    Button("Remove from Meal", role: .destructive) {
                        onCommit(0)
                    }
                    .frame(maxWidth: .infinity, alignment: .center)
                }
                .listRowBackground(Color.chart)
            }
            .scrollContentBackground(.hidden)
            .background(appState.trioBackgroundColor(for: colorScheme))
            .navigationTitle(item.dish)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { onCancel() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { onCommit(quantity) }
                }
            }
        }
    }
}
