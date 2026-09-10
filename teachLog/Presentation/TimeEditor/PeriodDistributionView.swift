import SwiftUI

struct PeriodDistributionView: View {
    let activityNames: [UUID: String]
    let makePicker: () -> ActivityPickerModel?
    let onConfirm: (PeriodDistributionDraft) async -> String?
    @State private var draft: PeriodDistributionDraft
    @State private var minutes = ""
    @State private var error: String?
    @State private var picker: ActivityPickerModel?
    @State private var adding = false
    @State private var saving = false
    @FocusState private var minutesFocused: Bool
    @Environment(\.dismiss) private var dismiss

    init(selection: PeriodDistributionSelection, activityNames: [UUID: String], makePicker: @escaping () -> ActivityPickerModel?,
         onConfirm: @escaping (PeriodDistributionDraft) async -> String?) {
        self.activityNames = activityNames; self.makePicker = makePicker; self.onConfirm = onConfirm
        _draft = State(initialValue: selection.draft)
    }
    var body: some View {
        NavigationStack {
            Form {
                if let error { Text(error).foregroundStyle(.red).accessibilityIdentifier("distribution.error") }
                Section("Actividades del periodo") {
                    ForEach(draft.periods) { period in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(period.activity?.name ?? activityNames[period.id] ?? (period.activity == nil ? "Sin clasificar" : "Actividad sin nombre disponible"))
                            Text("\(period.startedAt.formatted(date: .omitted, time: .standard)) — \(period.endedAt.formatted(date: .omitted, time: .standard))")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
                Section("Última actividad") {
                    Button("Seleccionar actividad") { openPicker(adding: false) }.accessibilityIdentifier("distribution.select")
                    TextField("Duración en minutos", text: $minutes)
                        .keyboardType(.decimalPad).focused($minutesFocused).accessibilityIdentifier("distribution.minutes")
                    Button("Aplicar duración") { reduce() }.accessibilityIdentifier("distribution.reduce")
                        .disabled(!draft.canSplitLast)
                    Text("Solo puedes reducir o reasignar la última actividad. El tiempo restante se asigna al agregar otra.")
                        .font(.footnote).foregroundStyle(.secondary)
                    if !draft.canSplitLast {
                        Text("Se requieren al menos 2 minutos para dividir: 1 minuto para cada actividad.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                if draft.remainingDuration >= 60 {
                    Section {
                        Text("Tiempo restante: \(draft.remainingDuration / 60, format: .number.precision(.fractionLength(0...2))) min")
                        Button("Agregar actividad") { openPicker(adding: true) }.accessibilityIdentifier("distribution.add")
                    }
                }
                if draft.periods.count > 1 {
                    Button("Eliminar última actividad", role: .destructive) {
                        do { try draft.removeLast(); minutes = ""; error = nil } catch { self.error = sessionEditMessage(error) }
                    }.accessibilityIdentifier("distribution.remove")
                }
            }
            .disabled(saving)
            .navigationTitle("Distribuir")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancelar") { dismiss() }.disabled(saving).accessibilityIdentifier("distribution.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Confirmar") {
                        saving = true
                        Task {
                            error = await onConfirm(draft)
                            saving = false
                            if error == nil { dismiss() }
                        }
                    }.disabled(saving || (try? draft.confirmedPeriods()) == nil).accessibilityIdentifier("distribution.confirm")
                }
            }
            .sheet(item: $picker) { picker in
                ActivityPickerView(model: picker) { activity in
                    do {
                        let reference = ActivityReference(id: activity.id, name: activity.name)
                        if adding {
                            try draft.append(activity: reference)
                            minutes = ""
                        } else {
                            draft.assignLastActivity(reference)
                        }
                        error = nil
                        return nil
                    } catch { return sessionEditMessage(error) }
                }
            }
        }
        .interactiveDismissDisabled(saving)
    }
    private func openPicker(adding: Bool) {
        self.adding = adding
        picker = makePicker()
        if picker == nil { error = "No está disponible el contexto docente de esta sesión." }
    }
    private func reduce() {
        guard let value = Double(minutes.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")),
              value.isFinite, value > 0, let last = draft.periods.last else {
            error = "Introduce una duración positiva en minutos."; return
        }
        do {
            try draft.reduceLast(endingAt: last.startedAt.addingTimeInterval(value * 60))
            minutes = ""; minutesFocused = false; error = nil
        } catch PeriodDistributionError.minimumSplitDuration {
            self.error = "Cada actividad debe conservar al menos 1 minuto."
        } catch { self.error = "La duración debe ser positiva y no superar la duración actual de la última actividad." }
    }
}
