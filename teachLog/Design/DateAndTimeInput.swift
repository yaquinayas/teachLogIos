import SwiftUI

struct DateAndTimeInput: View {
    let label: String
    @Binding var selection: Date
    var upperBound: Date?
    var identifier: String

    var body: some View {
        if let upperBound {
            pickers(in: Date.distantPast...upperBound)
        } else {
            pickers(in: Date.distantPast...Date.distantFuture)
        }
    }

    @ViewBuilder private func pickers(in range: ClosedRange<Date>) -> some View {
        DatePicker("Fecha de \(label)", selection: $selection, in: range, displayedComponents: .date)
            .datePickerStyle(.compact)
            .accessibilityIdentifier("\(identifier).date")
        DatePicker("Hora de \(label)", selection: $selection, in: range, displayedComponents: .hourAndMinute)
            .datePickerStyle(.compact)
            .accessibilityIdentifier("\(identifier).time")
    }
}
