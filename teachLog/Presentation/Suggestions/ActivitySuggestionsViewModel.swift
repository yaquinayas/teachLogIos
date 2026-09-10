import Foundation
import Observation

@MainActor @Observable final class ActivitySuggestionsViewModel: Identifiable {
    let id = UUID()
    let contextID: UUID
    let categories: [ActivityTaxonomyReference]
    var categoryID: UUID?
    var name = ""
    var description = ""
    private(set) var items: [ActivitySuggestion] = []
    private(set) var editingID: UUID?
    private(set) var busy = false
    private(set) var errorMessage: String?
    private let repository: any ActivitySuggestionRepository

    init(contextID: UUID, categories: [ActivityTaxonomyReference], repository: any ActivitySuggestionRepository) {
        self.contextID = contextID
        self.categories = categories
        categoryID = categories.first?.id
        self.repository = repository
    }

    func load() async { await perform { items = try await repository.suggestions() } }

    func submit() async {
        guard let categoryID else { errorMessage = "Selecciona una categoría."; return }
        await perform {
            if let editingID {
                let updated = try await repository.update(id: editingID, name: name, description: description)
                replace(updated)
            } else {
                let created = try await repository.create(.init(teachingContextID: contextID,
                    categoryID: categoryID, proposedName: name, proposedDescription: description))
                items.insert(created, at: 0)
            }
            clearForm()
        }
    }

    func edit(_ item: ActivitySuggestion) {
        guard item.status == .pending else { return }
        editingID = item.id; categoryID = item.category.id
        name = item.proposedName; description = item.proposedDescription ?? ""
    }

    func delete(_ item: ActivitySuggestion) async {
        await perform {
            try await repository.delete(id: item.id)
            if item.status == .pending { items.removeAll { $0.id == item.id } }
            else { replace(try await repository.suggestion(id: item.id)) }
        }
    }

    func cancelEditing() { clearForm() }

    private func replace(_ item: ActivitySuggestion) {
        if let index = items.firstIndex(where: { $0.id == item.id }) { items[index] = item }
    }
    private func clearForm() { editingID = nil; name = ""; description = ""; categoryID = categories.first?.id }
    private func perform(_ operation: () async throws -> Void) async {
        guard !busy else { return }; busy = true; errorMessage = nil; defer { busy = false }
        do { try await operation() }
        catch ActivitySuggestionError.invalidName { errorMessage = "Escribe un nombre para la actividad." }
        catch ActivitySuggestionError.notPending { errorMessage = "Solo se pueden editar sugerencias pendientes." }
        catch HTTPError.status(409) { errorMessage = "La actividad aprobada ya está en uso y no puede cancelarse." }
        catch HTTPError.status(403) { errorMessage = "No tienes permiso para realizar esta acción." }
        catch { errorMessage = "No fue posible completar la solicitud. Verifica la conexión e intenta de nuevo." }
    }
}
