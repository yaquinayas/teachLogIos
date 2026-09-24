import Foundation
import Testing
@testable import teachLog

struct ActivityPickerGroupingTests {
    @Test func groupsByCategoryAndSortsCategoriesAndActivities() throws {
        let planning = ActivityTaxonomyReference(id: UUID(), code: "PLAN", name: "Planeación")
        let evaluation = ActivityTaxonomyReference(id: UUID(), code: "EVAL", name: "Evaluación")
        let contextID = UUID()
        func activity(_ name: String, category: ActivityTaxonomyReference?) -> ActivityDefinition {
            .init(id: UUID(), code: name.uppercased(), name: name, description: "Descripción de \(name)",
                  isActive: true, teachingContextId: contextID, model: nil, category: category)
        }

        let groups = ActivityPickerGroup.grouped([
            activity("Tutoría", category: nil),
            activity("Rúbrica", category: evaluation),
            activity("Clase", category: planning),
            activity("Agenda", category: planning)
        ])

        #expect(groups.map(\.title) == ["Evaluación", "Planeación", "Sin categoría"])
        #expect(groups[1].activities.map(\.name) == ["Agenda", "Clase"])
        #expect(groups[2].activities.map(\.name) == ["Tutoría"])
    }
}
