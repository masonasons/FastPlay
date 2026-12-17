import UIKit

/// A screen of settings: switches, choices, numbers and files, in sections.
class SettingsPageViewController: UITableViewController {
    let engine = FPEngine.shared
    private var sections: [SettingSection] = []
    private let makeSections: (FPEngine) -> [SettingSection]
    private let files = FileTransfer()

    init(title: String, sections: @escaping (FPEngine) -> [SettingSection]) {
        makeSections = sections
        super.init(style: .insetGrouped)
        self.title = title
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.largeTitleDisplayMode = .never
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "cell")
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setToolbarHidden(true, animated: animated)
        sections = makeSections(engine)  // one choice can change what another offers
        tableView.reloadData()
    }

    private func row(at indexPath: IndexPath) -> SettingRow {
        sections[indexPath.section].rows[indexPath.row]
    }

    private static func text(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(format: "%g", value)
    }

    // MARK: Table

    override func numberOfSections(in tableView: UITableView) -> Int { sections.count }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        sections[section].rows.count
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        sections[section].title
    }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        sections[section].footer
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "cell", for: indexPath)
        cell.accessoryView = nil
        cell.accessoryType = .none
        cell.selectionStyle = .default
        cell.accessibilityHint = nil
        var content = UIListContentConfiguration.valueCell()
        content.textProperties.numberOfLines = 0
        switch row(at: indexPath) {
        case let .toggle(title, isOn, set):
            content.text = title
            let toggle = UISwitch()
            toggle.isOn = isOn()
            toggle.addAction(UIAction { action in
                set((action.sender as? UISwitch)?.isOn ?? false)
            }, for: .valueChanged)
            toggle.accessibilityLabel = title
            cell.accessoryView = toggle
            cell.selectionStyle = .none
        case let .choice(title, options, selected, _):
            content.text = title
            content.secondaryText = options.isEmpty ? "" : options[min(max(selected(), 0), options.count - 1)]
            cell.accessoryType = .disclosureIndicator
        case let .number(title, unit, _, value, _):
            content.text = title
            content.secondaryText = unit.isEmpty ? Self.text(value()) : "\(Self.text(value())) \(unit)"
            cell.accessibilityHint = "Opens a box to type a new value"
        case let .file(title, _, name, _):
            content.text = title
            content.secondaryText = name().isEmpty ? "None" : name()
            cell.accessibilityHint = "Chooses a file"
        case let .info(title, detail):
            content = UIListContentConfiguration.subtitleCell()
            content.text = title
            content.secondaryText = detail
            content.secondaryTextProperties.numberOfLines = 0
            cell.selectionStyle = .none
        case let .screen(title, detail, symbol, _):
            content = UIListContentConfiguration.subtitleCell()
            content.text = title
            content.secondaryText = detail
            content.image = UIImage(systemName: symbol)
            cell.accessoryType = .disclosureIndicator
        }
        cell.contentConfiguration = content
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let cell = tableView.cellForRow(at: indexPath)
        switch row(at: indexPath) {
        case .toggle, .info:
            break
        case let .screen(_, _, _, make):
            navigationController?.pushViewController(make(), animated: true)
        case let .choice(title, options, selected, set):
            let sheet = UIAlertController(title: title, message: nil, preferredStyle: .actionSheet)
            for (index, option) in options.enumerated() {
                let action = UIAlertAction(title: option, style: .default) { [weak self] _ in
                    set(index)
                    self?.refresh()
                }
                if index == selected() { action.setValue(true, forKey: "checked") }
                sheet.addAction(action)
            }
            sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel))
            sheet.popoverPresentationController?.sourceView = cell
            sheet.popoverPresentationController?.sourceRect = cell?.bounds ?? .zero
            present(sheet, animated: true)
        case let .number(title, unit, range, value, set):
            let bounds = "From \(Self.text(range.lowerBound)) to \(Self.text(range.upperBound))" + (unit.isEmpty ? "." : " \(unit).")
            let alert = UIAlertController(title: title, message: bounds, preferredStyle: .alert)
            alert.addTextField { field in
                field.text = Self.text(value())
                field.keyboardType = range.lowerBound < 0 ? .numbersAndPunctuation : .decimalPad
                field.accessibilityLabel = title
                field.clearButtonMode = .whileEditing
            }
            alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
            alert.addAction(UIAlertAction(title: "Set", style: .default) { [weak self, weak alert] _ in
                let typed = (alert?.textFields?.first?.text ?? "").replacingOccurrences(of: ",", with: ".")
                guard let number = Double(typed) else { return }
                set(min(max(number, range.lowerBound), range.upperBound))
                self?.refresh()
            })
            present(alert, animated: true)
        case let .file(title, extensions, name, set):
            let sheet = UIAlertController(title: title, message: name().isEmpty ? nil : name(), preferredStyle: .actionSheet)
            sheet.addAction(UIAlertAction(title: "Choose a File", style: .default) { [weak self] _ in
                guard let self else { return }
                self.files.importFile(extensions: extensions, from: self) { url in
                    let ok = set(url.path)
                    try? FileManager.default.removeItem(at: url)
                    self.refresh()
                    if !ok {
                        let alert = UIAlertController(title: title, message: "That file could not be used.", preferredStyle: .alert)
                        alert.addAction(UIAlertAction(title: "OK", style: .default))
                        self.present(alert, animated: true)
                    }
                }
            })
            if !name().isEmpty {
                sheet.addAction(UIAlertAction(title: "Clear", style: .destructive) { [weak self] _ in
                    _ = set(nil)
                    self?.refresh()
                })
            }
            sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel))
            sheet.popoverPresentationController?.sourceView = cell
            sheet.popoverPresentationController?.sourceRect = cell?.bounds ?? .zero
            present(sheet, animated: true)
        }
    }

    private func refresh() {
        sections = makeSections(engine)
        tableView.reloadData()
    }
}

/// The settings, a screen for each of the desktop Options window's tabs that means
/// something on a phone, in the same order and with the same options in each.
final class SettingsViewController: SettingsPageViewController {
    init() {
        super.init(title: "Settings") { _ in
            [SettingSection(title: nil, footer: nil, rows: SettingsPages.all.map { page in
                .screen(title: page.title, detail: page.detail, symbol: page.symbol) { Self.screen(for: page) }
            })]
        }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// One of the screens by its title, for opening it directly.
    static func page(titled title: String) -> UIViewController? {
        SettingsPages.all.first { $0.title == title }.map(screen(for:))
    }

    private static func screen(for page: SettingsPage) -> UIViewController {
        if page.title == "Auto Sync" { return AutoSyncViewController() }
        return SettingsPageViewController(title: page.title, sections: page.sections)
    }

}
