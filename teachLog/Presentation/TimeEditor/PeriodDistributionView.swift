import SwiftUI

struct PeriodDistributionView: View {
    let activityNames: [UUID: String]
    let makePicker: () -> ActivityPickerModel?
    let onConfirm: (PeriodDistributionDraft) async -> String?
    @State private var draft: PeriodDistributionDraft
    @State private var error: String?
    @State private var picker: ActivityPickerModel?
    @State private var saving = false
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
                    ForEach(Array(draft.periods.enumerated()), id: \.element.id) { index, period in
                        let isLast = index == draft.periods.count - 1
                        VStack(alignment: .leading, spacing: 12) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(name(for: period)).font(.headline)
                                Spacer()
                                if isLast && draft.periods.count > 1 {
                                    Button(role: .destructive) { removeLast() } label: {
                                        Label("Eliminar actividad", systemImage: "trash")
                                            .labelStyle(.iconOnly)
                                    }
                                    .accessibilityIdentifier("distribution.remove")
                                }
                            }
                            LabeledContent("Inicio", value: period.startedAt.formatted(date: .omitted, time: .shortened))
                            if isLast {
                                if draft.original.endedAt.timeIntervalSince(period.startedAt) >= 60 {
                                    DatePicker("Fin", selection: lastEndBinding,
                                               in: period.startedAt.addingTimeInterval(60) ... draft.original.endedAt,
                                               displayedComponents: .hourAndMinute)
                                        .accessibilityIdentifier("distribution.end")
                                } else {
                                    LabeledContent("Fin", value: period.endedAt.formatted(date: .omitted, time: .shortened))
                                }
                                LabeledContent("Duración", value: duration(period))
                                if period.activity == nil || draft.periods.count > 1 {
                                    Button(period.activity == nil ? "Seleccionar actividad" : "Cambiar actividad") {
                                        openPicker()
                                    }
                                    .accessibilityIdentifier("distribution.select")
                                } else {
                                    Text("Ajusta el fin para liberar tiempo y agregar otra actividad.")
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                }
                            } else {
                                LabeledContent("Fin", value: period.endedAt.formatted(date: .omitted, time: .shortened))
                                LabeledContent("Duración", value: duration(period))
                                Label("Periodo bloqueado", systemImage: "lock.fill")
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 6)
                    }
                }
                if draft.remainingDuration >= 60 {
                    Section {
                        Text("Tiempo restante: \(draft.remainingDuration / 60, format: .number.precision(.fractionLength(0...2))) min")
                        Button("Agregar actividad") { appendUnclassified() }
                            .accessibilityIdentifier("distribution.add")
                    }
                }
                Section {
                    Button("Confirmar distribución") { confirm() }
                        .disabled(saving || (try? draft.confirmedPeriods()) == nil)
                        .accessibilityIdentifier("distribution.confirm")
                    if (try? draft.confirmedPeriods()) == nil {
                        Text("Asigna una actividad a todas las cards y distribuye todo el tiempo antes de confirmar.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            .disabled(saving)
            .navigationTitle("Distribuir")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancelar") { dismiss() }.disabled(saving).accessibilityIdentifier("distribution.cancel")
                }
            }
            .sheet(item: $picker) { picker in
                ActivityPickerView(model: picker) { activity in
                    draft.assignLastActivity(.init(id: activity.id, name: activity.name))
                    error = nil
                    return nil
                }
            }
        }
        .interactiveDismissDisabled(saving)
    }
    private var lastEndBinding: Binding<Date> {
        Binding(
            get: { draft.periods.last?.endedAt ?? draft.original.endedAt },
            set: { end in
                do { try draft.reduceLast(endingAt: end); error = nil }
                catch PeriodDistributionError.minimumSplitDuration {
                    error = "Cada actividad y el tiempo restante deben tener al menos 1 minuto."
                } catch { self.error = "El fin debe estar dentro del periodo original." }
            })
    }
    private func openPicker() {
        picker = makePicker()
        if picker == nil { error = "No está disponible el contexto docente de esta sesión." }
    }
    private func appendUnclassified() {
        do { try draft.appendUnclassified(); error = nil }
        catch { self.error = sessionEditMessage(error) }
    }
    private func removeLast() {
        do { try draft.removeLast(); error = nil }
        catch { self.error = sessionEditMessage(error) }
    }
    private func confirm() {
        saving = true
        Task {
            error = await onConfirm(draft)
            saving = false
            if error == nil { dismiss() }
        }
    }
    private func name(for period: DraftActivityPeriod) -> String {
        period.activity?.name ?? activityNames[period.id] ?? (period.activity == nil ? "Actividad sin clasificar" : "Actividad sin nombre disponible")
    }
    private func duration(_ period: DraftActivityPeriod) -> String {
        let seconds = period.endedAt.timeIntervalSince(period.startedAt)
        if seconds < 60 { return "Menos de 1 min" }
        let minutes = Int(seconds / 60)
        return "\(minutes) min"
    }
}
