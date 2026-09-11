import SwiftUI

struct PeriodDistributionView: View {
    @Bindable var distributionState: PeriodDistributionSelection
    let activityNames: [UUID: String]
    let makePicker: () -> ActivityPickerModel?
    let onDraftChange: (PeriodDistributionDraft) -> Void
    let onConfirm: (PeriodDistributionDraft) async -> String?
    @State private var error: String?
    @State private var saving = false
    @State private var durationMinutes: String
    @State private var durationInputValid = true
    @Environment(\.dismiss) private var dismiss

    init(selection: PeriodDistributionSelection, activityNames: [UUID: String], makePicker: @escaping () -> ActivityPickerModel?,
         onDraftChange: @escaping (PeriodDistributionDraft) -> Void,
         onConfirm: @escaping (PeriodDistributionDraft) async -> String?) {
        self.distributionState = selection
        self.activityNames = activityNames; self.makePicker = makePicker
        self.onDraftChange = onDraftChange; self.onConfirm = onConfirm
        _durationMinutes = State(initialValue: Self.formattedMinutes(for: selection.draft.periods.last))
    }
    var body: some View {
        distributionContent
            .fullScreenCover(item: $distributionState.picker) { picker in
                activityPicker(picker)
            }
            .interactiveDismissDisabled(saving)
    }
    private var distributionContent: some View {
        NavigationStack {
            Form {
                if let error { Text(error).foregroundStyle(.red).accessibilityIdentifier("distribution.error") }
                Section("Actividades del periodo") {
                    ForEach(Array(draft.periods.enumerated()), id: \.element.id) { index, period in
                        let isLast = index == draft.periods.count - 1
                        periodCard(index: index, period: period, isLast: isLast)
                    }
                }
                if durationInputValid && draft.remainingDuration >= 60 {
                    Section {
                        Text("Tiempo restante: \(draft.remainingDuration / 60, format: .number.precision(.fractionLength(0...2))) min")
                        Button("Agregar actividad") { appendUnclassified() }
                            .accessibilityIdentifier("distribution.add")
                    }
                }
                Section {
                    Button("Confirmar distribución") { confirm() }
                        .disabled(saving || !durationInputValid || (try? draft.confirmedPeriods()) == nil)
                        .accessibilityIdentifier("distribution.confirm")
                    Button("Cancelar") { dismiss() }
                        .disabled(saving)
                        .accessibilityIdentifier("distribution.bottomCancel")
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
        }
    }
    private var draft: PeriodDistributionDraft { distributionState.draft }
    @ViewBuilder private func periodCard(index: Int, period: DraftActivityPeriod, isLast: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(verbatim: "Actividad " + String(index + 1))
                .font(.caption).foregroundStyle(.secondary)
                .accessibilityIdentifier("distribution.card." + String(index))
            HStack(alignment: .firstTextBaseline) {
                Text(name(for: period)).font(.headline)
                Spacer()
                if isLast && draft.periods.count > 1 {
                    Button(role: .destructive) { removeLast() } label: {
                        Label("Eliminar actividad", systemImage: "trash").labelStyle(.iconOnly)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("distribution.remove")
                }
            }
            LabeledContent("Inicio", value: period.startedAt.formatted(date: .omitted, time: .shortened))
            if isLast { editablePeriodContent(period) } else { lockedPeriodContent(index: index, period: period) }
        }
        .padding(.vertical, 6)
    }
    @ViewBuilder private func editablePeriodContent(_ period: DraftActivityPeriod) -> some View {
        let visibleDraft = draft
        if draft.original.endedAt.timeIntervalSince(period.startedAt) >= 60 {
            LabeledContent("Duración") {
                HStack(spacing: 6) {
                    TextField("Minutos", text: $durationMinutes)
                        .keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(minWidth: 70)
                        .accessibilityLabel("Duración en minutos").accessibilityIdentifier("distribution.duration")
                        .onChange(of: durationMinutes) { _, value in updateDuration(value) }
                    Text("min").foregroundStyle(.secondary)
                }
            }
        } else {
            LabeledContent("Duración", value: duration(period))
        }
        LabeledContent("Fin", value: period.endedAt.formatted(date: .omitted, time: .shortened))
        if period.activity == nil || draft.periods.count > 1 {
            Button(period.activity == nil ? "Seleccionar actividad" : "Cambiar actividad") {
                openPicker(draft: visibleDraft)
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("distribution.select")
        } else {
            Text("Ajusta el fin para liberar tiempo y agregar otra actividad.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }
    @ViewBuilder private func lockedPeriodContent(index: Int, period: DraftActivityPeriod) -> some View {
        LabeledContent("Fin", value: period.endedAt.formatted(date: .omitted, time: .shortened))
        LabeledContent("Duración", value: duration(period))
        Label("Periodo bloqueado", systemImage: "lock.fill")
            .font(.footnote).foregroundStyle(.secondary)
            .accessibilityIdentifier("distribution.locked." + String(index))
    }
    private func activityPicker(_ picker: PeriodDistributionPicker) -> some View {
        ActivityPickerView(model: picker.model, onClose: { distributionState.picker = nil }) { activity in
            var candidate = picker.draft
            candidate.assignLastActivity(.init(id: activity.id, name: activity.name))
            distributionState.draft = candidate
            onDraftChange(candidate)
            durationMinutes = Self.formattedMinutes(for: candidate.periods.last)
            durationInputValid = true
            error = nil
            return nil
        }
    }
    private func updateDuration(_ value: String) {
        let normalized = value.replacingOccurrences(of: ",", with: ".")
        guard let minutes = Double(normalized), minutes.isFinite, minutes >= 1,
              let period = draft.periods.last else {
            durationInputValid = false
            error = "Ingresa una duración válida de al menos 1 minuto."
            return
        }
        do {
            var candidate = distributionState.draft
            try candidate.reduceLast(endingAt: period.startedAt.addingTimeInterval(minutes * 60))
            distributionState.draft = candidate
            onDraftChange(candidate)
            durationInputValid = true
            error = nil
        } catch PeriodDistributionError.minimumSplitDuration {
            durationInputValid = false
            error = "Cada actividad y el tiempo restante deben tener al menos 1 minuto."
        } catch {
            durationInputValid = false
            self.error = "La duración no puede superar el tiempo total disponible."
        }
    }
    private func openPicker(draft: PeriodDistributionDraft) {
        onDraftChange(draft)
        distributionState.picker = makePicker().map { PeriodDistributionPicker(model: $0, draft: draft) }
        if distributionState.picker == nil { error = "No está disponible el contexto docente de esta sesión." }
    }
    private func appendUnclassified() {
        do {
            var candidate = distributionState.draft
            try candidate.appendUnclassified()
            distributionState.draft = candidate
            onDraftChange(candidate)
            durationMinutes = Self.formattedMinutes(for: candidate.periods.last)
            durationInputValid = true
            error = nil
        }
        catch { self.error = sessionEditMessage(error) }
    }
    private func removeLast() {
        do {
            var candidate = distributionState.draft
            try candidate.removeLast()
            distributionState.draft = candidate
            onDraftChange(candidate)
            durationMinutes = Self.formattedMinutes(for: candidate.periods.last)
            durationInputValid = true
            error = nil
        }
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
    private static func formattedMinutes(for period: DraftActivityPeriod?) -> String {
        guard let period else { return "" }
        return (period.endedAt.timeIntervalSince(period.startedAt) / 60)
            .formatted(.number.precision(.fractionLength(0...2)))
    }
}
