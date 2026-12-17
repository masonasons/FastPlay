import SwiftUI

/// FastPlay's settings on the watch: the iPhone app's pages (SettingsPages), each
/// a list of switches, choices and numbers.
struct SettingsView: View {
    var body: some View {
        List(SettingsPages.all, id: \.title) { page in
            NavigationLink {
                SettingsPageView(page: page)
            } label: {
                VStack(alignment: .leading) {
                    Text(page.title)
                    Text(page.detail).font(.footnote).foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
        }
        .navigationTitle("Settings")
    }
}

/// One page: its sections, each row as its kind wants it.
struct SettingsPageView: View {
    let page: SettingsPage
    // Bumped after a change, so that every row reads its value again (a change can
    // change others: an effect turned on adds its settings)
    @State private var version = 0

    var body: some View {
        List {
            ForEach(Array(page.sections(FPEngine.shared).enumerated()), id: \.offset) { _, section in
                Section {
                    ForEach(Array(section.rows.enumerated()), id: \.offset) { _, row in
                        SettingRowView(row: row, changed: { version += 1 })
                    }
                } header: {
                    if let title = section.title { Text(title) }
                } footer: {
                    if let footer = section.footer { Text(footer) }
                }
            }
        }
        .id(version)
        .navigationTitle(page.title)
    }
}

struct SettingRowView: View {
    let row: SettingRow
    let changed: () -> Void

    var body: some View {
        switch row {
        case let .toggle(title, isOn, set):
            Toggle(title, isOn: Binding(get: isOn, set: { set($0); changed() }))
        case let .choice(title, options, selected, set):
            Picker(title, selection: Binding(get: selected, set: { set($0); changed() })) {
                ForEach(options.indices, id: \.self) { Text(options[$0]).tag($0) }
            }
            .pickerStyle(.navigationLink)
        case let .number(title, unit, range, value, set):
            NavigationLink {
                NumberSettingView(title: title, unit: unit, range: range, value: value(), set: { set($0); changed() })
            } label: {
                LabeledContent(title, value: NumberSettingView.text(value(), unit))
            }
        case let .file(title, _, name, _):
            // Files are chosen on the iPhone
            LabeledContent(title, value: name().isEmpty ? "None" : name())
        case let .info(title, detail):
            LabeledContent(title, value: detail)
        }
    }
}

/// A number: turned with the Digital Crown or the buttons, or typed.
struct NumberSettingView: View {
    let title: String
    let unit: String
    let range: ClosedRange<Double>
    @State var value: Double
    let set: (Double) -> Void
    @State private var typed = ""

    static func text(_ value: Double, _ unit: String) -> String {
        let number = value.rounded() == value ? String(Int(value)) : String(format: "%.1f", value)
        return unit.isEmpty ? number : "\(number) \(unit)"
    }

    /// A round step for the range: about a hundredth of it
    private var step: Double {
        let span = range.upperBound - range.lowerBound
        for candidate in [1.0, 5, 10, 50, 100, 500, 1000] where span / candidate <= 120 { return candidate }
        return 1000
    }

    var body: some View {
        List {
            Stepper(value: Binding(get: { value }, set: { apply($0) }), in: range, step: step) {
                Text(Self.text(value, unit)).font(.title3).monospacedDigit()
            }
            .accessibilityLabel(title)
            .accessibilityValue(Self.text(value, unit))
            TextField("Type a number", text: $typed)
                .onSubmit {
                    if let number = Double(typed.replacingOccurrences(of: ",", with: ".")) { apply(number) }
                    typed = ""
                }
            Text("From \(Self.text(range.lowerBound, unit)) to \(Self.text(range.upperBound, unit))")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .navigationTitle(title)
    }

    private func apply(_ number: Double) {
        value = min(max(number, range.lowerBound), range.upperBound)
        set(value)
    }
}
