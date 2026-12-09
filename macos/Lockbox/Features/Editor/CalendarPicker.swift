import AppKit
import SwiftUI

struct CalendarPicker: NSViewRepresentable {
    @Binding var date: Date
    var minimum: Date

    func makeNSView(context: Context) -> NSDatePicker {
        let picker = NSDatePicker()
        picker.datePickerStyle = .clockAndCalendar
        picker.datePickerElements = .yearMonthDay
        picker.focusRingType = .none
        picker.isBezeled = false
        picker.drawsBackground = false
        picker.minDate = minimum
        picker.target = context.coordinator
        picker.action = #selector(Coordinator.changed(_:))
        return picker
    }

    func updateNSView(_ picker: NSDatePicker, context: Context) {
        if picker.dateValue != date {
            picker.dateValue = date
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(date: $date)
    }

    @MainActor
    final class Coordinator: NSObject {
        private let date: Binding<Date>

        init(date: Binding<Date>) {
            self.date = date
        }

        @objc func changed(_ picker: NSDatePicker) {
            date.wrappedValue = picker.dateValue
        }
    }
}
