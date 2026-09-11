import SwiftUI

struct RetrospectiveView: View {
    @Bindable var model: RetrospectiveViewModel
    let onSaved: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDiscard = false

    var body: some View {
        NavigationStack {
            if model.isBuilding {
                RetrospectiveActivityBuilder(model: model, confirmDiscard: $confirmDiscard, onClose: { dismiss() })
            } else {
                RetrospectiveSetupView(model: model, onClose: { dismiss() })
            }
        }
        .task { await model.load() }
        .sheet(item: $model.picker) { picker in ActivityPickerView(model: picker, onSelect: model.select) }
        .alert("¿Descartar el borrador?", isPresented: $confirmDiscard) {
            Button("Cancelar", role: .cancel) {}
            Button("Descartar", role: .destructive) { Task { await model.discard() } }
        } message: { Text("Se eliminará el registro de actividad pasada.") }
        .onChange(of: model.didSave) { _, saved in if saved { onSaved(); dismiss() } }
        .interactiveDismissDisabled(model.busy)
    }
}

private struct RetrospectiveSetupView: View {
    @Bindable var model: RetrospectiveViewModel
    let onClose: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Form {
            if let error = model.error { Text(error).foregroundStyle(.red) }
            Section("Datos del registro") {
                Picker("Contexto", selection: $model.contextID) {
                    ForEach(model.contexts) { context in
                        Text("\(context.course.name) · \(context.group.name)").tag(Optional(context.id))
                    }
                }
                if let context = model.contexts.first(where: { $0.id == model.contextID }) {
                    Text("\(context.course.name) · \(context.group.name)").fixedSize(horizontal: false, vertical: true)
                }
                DateAndTimeInput(label: "inicio", selection: $model.selectedStart, upperBound: Date(), identifier: "retro.start")
                    .environment(\.timeZone, TimeZone(identifier: model.timeZoneID) ?? .current)
            }
            Section {
                Button("Continuar") { model.continueToActivities() }
                    .frame(maxWidth: .infinity).disabled(!model.canContinue)
                    .accessibilityIdentifier("retro.continue")
            }
        }
        .scrollContentBackground(.hidden)
        .background(TeachLogColors.screenBackground(for: colorScheme))
        .disabled(model.busy)
        .navigationTitle("Actividad pasada")
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cerrar", action: onClose).disabled(model.busy) } }
    }
}

private struct RetrospectiveActivityBuilder: View {
    @Bindable var model: RetrospectiveViewModel
    @Binding var confirmDiscard: Bool
    let onClose: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Form {
            if let error = model.error { Text(error).foregroundStyle(.red).accessibilityIdentifier("retro.error") }
            Section("Actividades") { activityCards }
            Section {
                Button("Agregar otra actividad") { Task { await model.addAnother() } }
                    .disabled(!model.canAddAnother).accessibilityIdentifier("retro.add")
                Button("Guardar") { Task { await model.save() } }
                    .disabled(!model.canSave).accessibilityIdentifier("retro.save")
                if model.draft != nil { Button("Descartar borrador", role: .destructive) { confirmDiscard = true } }
            }
            Text("Cada actividad comienza cuando termina la anterior. Solo la última actividad se puede modificar.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .scrollContentBackground(.hidden)
        .background(TeachLogColors.screenBackground(for: colorScheme))
        .disabled(model.busy)
        .navigationTitle("Distribuir actividad")
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cerrar", action: onClose).disabled(model.busy) } }
    }

    @ViewBuilder private var activityCards: some View {
        if let draft = model.draft {
            ForEach(Array(draft.periods.enumerated()), id: \.element.id) { index, period in
                if model.hasPendingCard || index < draft.periods.count - 1 {
                    RetrospectiveLockedCard(index: index, period: period)
                } else {
                    activeCard(index: index, startedAt: period.startedAt)
                }
            }
        }
        if model.hasPendingCard, let start = model.currentStartedAt {
            activeCard(index: model.currentCardIndex - 1, startedAt: start)
        }
    }

    private func activeCard(index: Int, startedAt: Date) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Actividad \(index + 1)").font(.caption).foregroundStyle(.secondary)
                    .accessibilityIdentifier("retro.card.\(index)")
                Spacer()
                if model.canRemoveLast {
                    Button(role: .destructive) { Task { await model.removeLast() } } label: {
                        Label("Eliminar actividad", systemImage: "trash").labelStyle(.iconOnly)
                    }.buttonStyle(.borderless).accessibilityIdentifier("retro.remove")
                }
            }
            Text(model.selectedActivity?.name ?? "Actividad sin seleccionar").font(.headline)
            LabeledContent("Inicio", value: formatTime(startedAt))
            Button(model.selectedActivity == nil ? "Seleccionar actividad" : "Cambiar actividad") { model.selectActivity() }
                .buttonStyle(.bordered).accessibilityIdentifier("retro.select")
            LabeledContent("Duración") {
                HStack(spacing: 6) {
                    TextField("Minutos", value: Binding(
                        get: { model.durationMinutes },
                        set: { value in model.updateDuration(value) }
                    ), format: .number.precision(.fractionLength(0...2)))
                        .keyboardType(.decimalPad).multilineTextAlignment(.trailing).accessibilityIdentifier("retro.minutes")
                    Text("min").foregroundStyle(.secondary)
                }
            }
            if let end = model.currentEndedAt { LabeledContent("Fin", value: formatTime(end)) }
        }.padding(.vertical, 6)
    }
    private func formatTime(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }
}

private struct RetrospectiveLockedCard: View {
    let index: Int
    let period: DraftActivityPeriod

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Actividad \(index + 1)").font(.caption).foregroundStyle(.secondary)
                .accessibilityIdentifier("retro.card.\(index)")
            Text(period.activity?.name ?? "Actividad sin nombre disponible").font(.headline)
            LabeledContent("Inicio", value: period.startedAt.formatted(date: .omitted, time: .shortened))
            LabeledContent("Fin", value: period.endedAt.formatted(date: .omitted, time: .shortened))
            LabeledContent("Duración", value: "\(Int(period.endedAt.timeIntervalSince(period.startedAt) / 60)) min")
            Label("Actividad bloqueada", systemImage: "lock.fill").font(.footnote).foregroundStyle(.secondary)
                .accessibilityIdentifier("retro.locked.\(index)")
        }.padding(.vertical, 6)
    }
}
