import AppKit
import Security
import ServiceManagement

let appVersion = "0.1.0"
let defaultCharacterWarningThreshold = 100
let defaultKeystrokeDelayMs = 20
let defaultKeystrokeJitterMs = 10
let githubURL = "https://github.com/ericpullen/TypeAround"

extension NSView {
    func findView(withTag tag: Int) -> NSView? {
        if self.tag == tag && !(self is NSStackView) { return self }
        for sub in subviews {
            if let found = sub.findView(withTag: tag) { return found }
        }
        return nil
    }
}

struct KeychainEntry {
    let service: String
    let account: String
    let kind: String  // "Internet" or "Generic"
}

class AppDelegate: NSObject, NSApplicationDelegate, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
    var statusItem: NSStatusItem?
    var settingsWindow: NSWindow?
    var aboutWindow: NSWindow?
    var browseWindow: NSWindow?

    // Keychain browser state
    var keychainEntries: [KeychainEntry] = []
    var filteredEntries: [KeychainEntry] = []
    var browseTableView: NSTableView?
    var browseSearchField: NSSearchField?

    // Saved passwords table in settings
    var savedPasswordsTableView: NSTableView?
    var savedPasswordsForSettings: [[String: String]] = []

    // Clipboard history
    var clipboardHistory: [String] = []
    var lastChangeCount: Int = 0
    let maxClipboardHistory = 5
    var recentlyTypedPasswords: Set<String> = []

    var characterWarningThreshold: Int {
        let stored = UserDefaults.standard.integer(forKey: "characterWarningThreshold")
        return stored > 0 ? stored : defaultCharacterWarningThreshold
    }

    var keystrokeDelayMs: Int {
        if UserDefaults.standard.object(forKey: "keystrokeDelayMs") != nil {
            return UserDefaults.standard.integer(forKey: "keystrokeDelayMs")
        }
        return defaultKeystrokeDelayMs
    }

    var keystrokeJitterMs: Int {
        if UserDefaults.standard.object(forKey: "keystrokeJitterMs") != nil {
            return UserDefaults.standard.integer(forKey: "keystrokeJitterMs")
        }
        return defaultKeystrokeJitterMs
    }

    var isLaunchAtLoginEnabled: Bool {
        if #available(macOS 13.0, *) {
            return SMAppService.mainApp.status == .enabled
        }
        return false
    }

    // MARK: - Saved Passwords Storage

    func loadSavedPasswords() -> [[String: String]] {
        // Migrate from old single-password format if needed.
        if UserDefaults.standard.array(forKey: "savedPasswords") == nil {
            let service = UserDefaults.standard.string(forKey: "passwordService") ?? ""
            let account = UserDefaults.standard.string(forKey: "passwordAccount") ?? ""
            if !service.isEmpty || !account.isEmpty {
                let migrated = [["service": service, "account": account]]
                UserDefaults.standard.set(migrated, forKey: "savedPasswords")
                UserDefaults.standard.removeObject(forKey: "passwordService")
                UserDefaults.standard.removeObject(forKey: "passwordAccount")
            }
        }
        return (UserDefaults.standard.array(forKey: "savedPasswords") as? [[String: String]]) ?? []
    }

    func saveSavedPasswords(_ passwords: [[String: String]]) {
        UserDefaults.standard.set(passwords, forKey: "savedPasswords")
    }

    // MARK: - App Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        requestAccessibilityIfNeeded()
        setupStatusItem()

        // Seed with current clipboard content.
        lastChangeCount = NSPasteboard.general.changeCount
        if let text = NSPasteboard.general.string(forType: .string), !text.isEmpty {
            clipboardHistory.insert(text, at: 0)
        }

        // Poll clipboard for changes every 0.5s (macOS has no clipboard change notification).
        Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            self?.checkClipboard()
        }
    }

    func checkClipboard() {
        let currentCount = NSPasteboard.general.changeCount
        guard currentCount != lastChangeCount else { return }
        lastChangeCount = currentCount

        guard let text = NSPasteboard.general.string(forType: .string), !text.isEmpty else { return }

        // Never store passwords in clipboard history.
        if recentlyTypedPasswords.contains(text) { return }

        // Don't add duplicates if the same text is copied again.
        if clipboardHistory.first == text { return }

        // Remove any older occurrence of the same text, then prepend.
        clipboardHistory.removeAll { $0 == text }
        clipboardHistory.insert(text, at: 0)

        if clipboardHistory.count > maxClipboardHistory {
            clipboardHistory = Array(clipboardHistory.prefix(maxClipboardHistory))
        }
    }

    func requestAccessibilityIfNeeded() {
        if !AXIsProcessTrusted() {
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            AXIsProcessTrustedWithOptions(options)
        }
    }

    func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)

        if let button = statusItem?.button {
            button.image = NSImage(systemSymbolName: "doc.on.clipboard", accessibilityDescription: "TypeAround")
        }

        let menu = NSMenu()
        menu.delegate = self
        statusItem?.menu = menu
    }

    func clipboardPreview(_ text: String) -> String {
        let preview = text.prefix(20).replacingOccurrences(of: "\n", with: " ")
        let suffix = text.count > 20 ? "..." : ""
        return "\"\(preview)\(suffix)\" (\(text.count) chars)"
    }

    // Rebuild the menu every time it opens so clipboard preview and passwords are current.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        // Clipboard history
        if clipboardHistory.isEmpty {
            let emptyItem = NSMenuItem(title: "Clipboard empty", action: nil, keyEquivalent: "")
            emptyItem.isEnabled = false
            menu.addItem(emptyItem)
        } else {
            for (index, text) in clipboardHistory.enumerated() {
                let title = (index == 0 ? "Type " : "Type ") + clipboardPreview(text)
                let item = NSMenuItem(title: title, action: #selector(pasteClipboardItem(_:)), keyEquivalent: "")
                item.target = self
                item.tag = index
                if index == 0 {
                    item.keyEquivalent = ""
                }
                menu.addItem(item)
            }
        }

        // Password entries
        let passwords = loadSavedPasswords()
        if !passwords.isEmpty {
            menu.addItem(.separator())

            for (index, entry) in passwords.enumerated() {
                let service = entry["service"] ?? ""
                let account = entry["account"] ?? ""
                let label = "PW: " + [account, service].filter { !$0.isEmpty }.joined(separator: " @ ")
                let item = NSMenuItem(title: label, action: #selector(pastePasswordAtIndex(_:)), keyEquivalent: "")
                item.target = self
                item.tag = index
                menu.addItem(item)
            }
        }

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(title: "Settings...", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let aboutItem = NSMenuItem(title: "About TypeAround", action: #selector(openAbout), keyEquivalent: "")
        aboutItem.target = self
        menu.addItem(aboutItem)

        let quitItem = NSMenuItem(title: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quitItem)
    }

    // MARK: - Paste Actions

    @objc func pasteClipboardItem(_ sender: NSMenuItem) {
        let index = sender.tag
        guard index >= 0, index < clipboardHistory.count else { return }
        pasteText(clipboardHistory[index])
    }

    @objc func forcePaste() {
        guard let text = NSPasteboard.general.string(forType: .string), !text.isEmpty else {
            showError("Nothing found on the clipboard.")
            return
        }
        pasteText(text)
    }

    func pasteText(_ text: String) {
        guard AXIsProcessTrusted() else {
            showError("Accessibility permission is not granted.\n\nGo to System Settings → Privacy & Security → Accessibility and enable TypeAround.")
            return
        }

        let threshold = characterWarningThreshold
        let isLarge = threshold > 0 && text.count > threshold

        let previousApp = NSWorkspace.shared.frontmostApplication

        if isLarge {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "Large Paste"
            alert.informativeText = "This text has \(text.count) characters. Typing this many keystrokes may take a moment.\n\nContinue?"
            alert.addButton(withTitle: "Paste")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }

        previousApp?.activate()

        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.5) {
            self.typeString(text, withDelay: isLarge)
        }
    }

    @objc func pastePasswordAtIndex(_ sender: NSMenuItem) {
        let passwords = loadSavedPasswords()
        let index = sender.tag
        guard index >= 0, index < passwords.count else { return }

        let entry = passwords[index]
        let service = entry["service"] ?? ""
        let account = entry["account"] ?? ""

        guard let password = fetchPasswordFromKeychain(service: service, account: account) else {
            showError("Could not find a password in Keychain for \"\(service)\".\n\nThe entry may have been removed from Keychain.")
            return
        }

        // Prevent this password from ever appearing in clipboard history.
        recentlyTypedPasswords.insert(password)

        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.3) { [password] in
            self.typeString(password)
        }
    }

    func fetchPasswordFromKeychain(service: String, account: String) -> String? {
        let classes: [(CFString, CFString)] = [
            (kSecClassInternetPassword, kSecAttrServer),
            (kSecClassGenericPassword, kSecAttrService)
        ]
        for (secClass, serviceKey) in classes {
            var query: [String: Any] = [
                kSecClass as String: secClass,
                kSecReturnData as String: true,
                kSecMatchLimit as String: kSecMatchLimitOne,
                kSecAttrSynchronizable as String: kSecAttrSynchronizableAny
            ]
            if !service.isEmpty { query[serviceKey as String] = service }
            if !account.isEmpty { query[kSecAttrAccount as String] = account }

            var result: AnyObject?
            if SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
               let data = result as? Data,
               let password = String(data: data, encoding: .utf8) {
                return password
            }
        }
        return nil
    }

    // MARK: - Settings Window

    let labelWidth: CGFloat = 100

    @objc func openSettings() {
        if let existing = settingsWindow, existing.isVisible {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        savedPasswordsForSettings = loadSavedPasswords()

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 520),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "Settings"
        window.center()
        window.isReleasedWhenClosed = false

        let formatter = NumberFormatter()
        formatter.minimum = 0
        formatter.allowsFloats = false

        // Build the main vertical stack.
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)

        // ── Launch at login ──
        let launchCheckbox = NSButton(checkboxWithTitle: "Launch TypeAround at login", target: nil, action: nil)
        launchCheckbox.state = isLaunchAtLoginEnabled ? .on : .off
        launchCheckbox.tag = 10
        stack.addArrangedSubview(launchCheckbox)
        stack.setCustomSpacing(16, after: launchCheckbox)

        stack.addArrangedSubview(makeSeparator())

        // ── Warning threshold ──
        let thresholdField = NSTextField()
        thresholdField.integerValue = characterWarningThreshold
        thresholdField.tag = 1
        thresholdField.formatter = formatter
        thresholdField.translatesAutoresizingMaskIntoConstraints = false
        thresholdField.widthAnchor.constraint(equalToConstant: 60).isActive = true

        let thresholdRow = makeRow("Warn after:", views: [
            thresholdField,
            makeHint("characters  (0 to disable)")
        ])
        stack.addArrangedSubview(thresholdRow)
        stack.setCustomSpacing(4, after: thresholdRow)

        let thresholdDesc = makeDescriptionLabel("Show a confirmation and apply keystroke delay when\nclipboard text exceeds this length.")
        stack.addArrangedSubview(makeRow(nil, views: [thresholdDesc]))
        stack.setCustomSpacing(16, after: stack.arrangedSubviews.last!)

        stack.addArrangedSubview(makeSeparator())

        // ── Keystroke Delay ──
        let delayField = NSTextField()
        delayField.integerValue = keystrokeDelayMs
        delayField.tag = 4
        delayField.formatter = formatter
        delayField.translatesAutoresizingMaskIntoConstraints = false
        delayField.widthAnchor.constraint(equalToConstant: 60).isActive = true

        let delayRow = makeRow("Base delay:", views: [
            delayField,
            makeHint("ms between keystrokes")
        ])
        stack.addArrangedSubview(delayRow)
        stack.setCustomSpacing(8, after: delayRow)

        let jitterField = NSTextField()
        jitterField.integerValue = keystrokeJitterMs
        jitterField.tag = 5
        jitterField.formatter = formatter
        jitterField.translatesAutoresizingMaskIntoConstraints = false
        jitterField.widthAnchor.constraint(equalToConstant: 60).isActive = true

        let jitterRow = makeRow("Jitter:", views: [
            jitterField,
            makeHint("ms random variation")
        ])
        stack.addArrangedSubview(jitterRow)
        stack.setCustomSpacing(4, after: jitterRow)

        let delayDesc = makeDescriptionLabel("Slows typing for large pastes so remote desktops\n(e.g. AWS WorkSpaces) don't drop keystrokes.")
        stack.addArrangedSubview(makeRow(nil, views: [delayDesc]))
        stack.setCustomSpacing(16, after: stack.arrangedSubviews.last!)

        stack.addArrangedSubview(makeSeparator())

        // ── Saved Passwords ──
        let pwLabel = NSTextField(labelWithString: "Passwords:")
        pwLabel.font = NSFont.systemFont(ofSize: 13)
        pwLabel.alignment = .right
        pwLabel.translatesAutoresizingMaskIntoConstraints = false
        pwLabel.widthAnchor.constraint(equalToConstant: labelWidth).isActive = true

        // Table for saved passwords
        let scrollView = NSScrollView()
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .bezelBorder
        scrollView.heightAnchor.constraint(equalToConstant: 120).isActive = true

        let tableView = NSTableView()
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.tag = 20
        tableView.headerView = nil

        let serviceCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("pw_service"))
        serviceCol.title = "Website"
        serviceCol.width = 160
        tableView.addTableColumn(serviceCol)

        let accountCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("pw_account"))
        accountCol.title = "Username"
        accountCol.width = 160
        tableView.addTableColumn(accountCol)

        tableView.dataSource = self
        tableView.delegate = self
        savedPasswordsTableView = tableView
        scrollView.documentView = tableView

        let pwTableRow = NSStackView()
        pwTableRow.orientation = .horizontal
        pwTableRow.alignment = .top
        pwTableRow.spacing = 8
        pwTableRow.translatesAutoresizingMaskIntoConstraints = false
        pwTableRow.addArrangedSubview(pwLabel)
        pwTableRow.addArrangedSubview(scrollView)
        scrollView.setContentHuggingPriority(.defaultLow, for: .horizontal)
        scrollView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        stack.addArrangedSubview(pwTableRow)
        stack.setCustomSpacing(8, after: pwTableRow)

        // Buttons row for add/remove
        let addFromKeychainButton = NSButton(title: "Add from Keychain...", target: self, action: #selector(openKeychainBrowserForAdd))
        addFromKeychainButton.bezelStyle = .rounded

        let createNewButton = NSButton(title: "Create New...", target: self, action: #selector(openCreatePassword))
        createNewButton.bezelStyle = .rounded

        let removeButton = NSButton(title: "Remove", target: self, action: #selector(removeSavedPassword))
        removeButton.bezelStyle = .rounded

        let pwButtons = NSStackView(views: [addFromKeychainButton, createNewButton, removeButton])
        pwButtons.spacing = 8
        let pwButtonRow = makeRow(nil, views: [pwButtons])
        stack.addArrangedSubview(pwButtonRow)
        stack.setCustomSpacing(4, after: pwButtonRow)

        let pwDesc = makeDescriptionLabel("Passwords are read from Keychain each time\nand never copied to the clipboard.")
        stack.addArrangedSubview(makeRow(nil, views: [pwDesc]))
        stack.setCustomSpacing(20, after: stack.arrangedSubviews.last!)

        stack.addArrangedSubview(makeSeparator())

        // ── Buttons ──
        let saveButton = NSButton(title: "Save", target: self, action: #selector(saveSettings(_:)))
        saveButton.bezelStyle = .rounded
        saveButton.keyEquivalent = "\r"

        let cancelButton = NSButton(title: "Cancel", target: self, action: #selector(cancelSettings(_:)))
        cancelButton.bezelStyle = .rounded
        cancelButton.keyEquivalent = "\u{1b}"

        let buttonStack = NSStackView(views: [cancelButton, saveButton])
        buttonStack.spacing = 8

        let buttonRow = NSStackView()
        buttonRow.orientation = .horizontal
        buttonRow.alignment = .centerY
        let spacer = NSView()
        spacer.translatesAutoresizingMaskIntoConstraints = false
        buttonRow.addArrangedSubview(spacer)
        buttonRow.addArrangedSubview(buttonStack)
        buttonRow.translatesAutoresizingMaskIntoConstraints = false

        stack.addArrangedSubview(buttonRow)

        // Set the stack as the content and constrain it.
        window.contentView = NSView()
        window.contentView!.addSubview(stack)

        let contentView = window.contentView!
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: contentView.topAnchor),
            stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            stack.widthAnchor.constraint(equalToConstant: 500),
            buttonRow.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -40),
            pwTableRow.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -40),
        ])

        window.layoutIfNeeded()
        window.setContentSize(window.contentView!.fittingSize)
        window.center()

        settingsWindow = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc func removeSavedPassword() {
        guard let tableView = savedPasswordsTableView else { return }
        let row = tableView.selectedRow
        guard row >= 0, row < savedPasswordsForSettings.count else { return }
        savedPasswordsForSettings.remove(at: row)
        tableView.reloadData()
    }

    func addPasswordEntry(service: String, account: String) {
        // Don't add duplicates.
        let isDuplicate = savedPasswordsForSettings.contains {
            $0["service"] == service && $0["account"] == account
        }
        guard !isDuplicate else { return }

        savedPasswordsForSettings.append(["service": service, "account": account])
        savedPasswordsTableView?.reloadData()
    }

    /// Creates a two-column row: right-aligned label on the left, controls on the right.
    func makeRow(_ label: String?, views: [NSView]) -> NSStackView {
        let row = NSStackView()
        row.orientation = .horizontal
        row.alignment = .firstBaseline
        row.spacing = 8
        row.translatesAutoresizingMaskIntoConstraints = false

        let labelView = NSTextField(labelWithString: label ?? "")
        labelView.font = NSFont.systemFont(ofSize: 13)
        labelView.alignment = .right
        labelView.translatesAutoresizingMaskIntoConstraints = false
        labelView.widthAnchor.constraint(equalToConstant: labelWidth).isActive = true
        labelView.setContentHuggingPriority(.required, for: .horizontal)
        if label == nil { labelView.textColor = .clear }
        row.addArrangedSubview(labelView)

        for view in views {
            row.addArrangedSubview(view)
        }

        if let last = views.last {
            last.setContentHuggingPriority(.defaultLow, for: .horizontal)
            last.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }

        return row
    }

    func makeSeparator() -> NSBox {
        let sep = NSBox()
        sep.boxType = .separator
        sep.translatesAutoresizingMaskIntoConstraints = false
        return sep
    }

    func makeHint(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = NSFont.systemFont(ofSize: 11)
        label.textColor = .secondaryLabelColor
        label.translatesAutoresizingMaskIntoConstraints = false
        label.setContentHuggingPriority(.required, for: .horizontal)
        return label
    }

    func makeDescriptionLabel(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = NSFont.systemFont(ofSize: 11)
        label.textColor = .tertiaryLabelColor
        label.maximumNumberOfLines = 0
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }

    func findView<T: NSView>(tag: Int) -> T? {
        return settingsWindow?.contentView?.findView(withTag: tag) as? T
    }

    @objc func saveSettings(_ sender: NSButton) {
        let thresholdField: NSTextField? = findView(tag: 1)
        let delayField: NSTextField? = findView(tag: 4)
        let jitterField: NSTextField? = findView(tag: 5)
        let launchCheckbox: NSButton? = findView(tag: 10)

        let threshold = thresholdField?.integerValue ?? defaultCharacterWarningThreshold
        UserDefaults.standard.set(threshold, forKey: "characterWarningThreshold")
        UserDefaults.standard.set(delayField?.integerValue ?? defaultKeystrokeDelayMs, forKey: "keystrokeDelayMs")
        UserDefaults.standard.set(jitterField?.integerValue ?? defaultKeystrokeJitterMs, forKey: "keystrokeJitterMs")

        // Save the password list
        saveSavedPasswords(savedPasswordsForSettings)

        // Launch at login
        if #available(macOS 13.0, *) {
            let shouldEnable = launchCheckbox?.state == .on
            do {
                if shouldEnable {
                    try SMAppService.mainApp.register()
                } else {
                    try SMAppService.mainApp.unregister()
                }
            } catch {
                showError("Could not update launch at login setting:\n\(error.localizedDescription)")
            }
        }

        settingsWindow?.close()
    }

    @objc func cancelSettings(_ sender: NSButton) {
        settingsWindow?.close()
    }

    // MARK: - Keychain Browser

    func listKeychainEntries() -> [KeychainEntry] {
        var entries: [KeychainEntry] = []
        let classes: [(CFString, CFString, String)] = [
            (kSecClassInternetPassword, kSecAttrServer, "Internet"),
            (kSecClassGenericPassword, kSecAttrService, "Generic")
        ]
        for (secClass, serviceKey, kind) in classes {
            let query: [String: Any] = [
                kSecClass as String: secClass,
                kSecReturnAttributes as String: true,
                kSecMatchLimit as String: kSecMatchLimitAll,
                kSecAttrSynchronizable as String: kSecAttrSynchronizableAny
            ]
            var result: AnyObject?
            guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
                  let items = result as? [[String: Any]] else { continue }

            for item in items {
                let service = (item[serviceKey as String] as? String) ?? ""
                let account = (item[kSecAttrAccount as String] as? String) ?? ""
                if !service.isEmpty || !account.isEmpty {
                    entries.append(KeychainEntry(service: service, account: account, kind: kind))
                }
            }
        }
        let sorted = entries.sorted {
            ($0.service.lowercased(), $0.account.lowercased()) < ($1.service.lowercased(), $1.account.lowercased())
        }
        var seen = Set<String>()
        return sorted.filter { entry in
            let key = "\(entry.kind):\(entry.service):\(entry.account)"
            return seen.insert(key).inserted
        }
    }

    @objc func openKeychainBrowserForAdd() {
        openKeychainBrowser()
    }

    func openKeychainBrowser() {
        if let existing = browseWindow, existing.isVisible {
            existing.makeKeyAndOrderFront(nil)
            return
        }

        keychainEntries = listKeychainEntries()
        filteredEntries = keychainEntries

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 400),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Browse Keychain"
        window.center()
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 400, height: 250)

        let content = NSView(frame: window.contentView!.bounds)
        content.autoresizingMask = [.width, .height]

        let searchField = NSSearchField(frame: NSRect(x: 12, y: content.frame.height - 36, width: content.frame.width - 24, height: 24))
        searchField.placeholderString = "Search by website or username..."
        searchField.autoresizingMask = [.width, .minYMargin]
        searchField.target = self
        searchField.action = #selector(keychainSearchChanged(_:))
        browseSearchField = searchField
        content.addSubview(searchField)

        let scrollView = NSScrollView(frame: NSRect(x: 12, y: 44, width: content.frame.width - 24, height: content.frame.height - 88))
        scrollView.autoresizingMask = [.width, .height]
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .bezelBorder

        let tableView = NSTableView()
        tableView.style = .fullWidth
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.allowsMultipleSelection = true
        tableView.doubleAction = #selector(keychainBrowseSelect)
        tableView.target = self

        let serviceCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("service"))
        serviceCol.title = "Website / Service"
        serviceCol.width = 220
        serviceCol.minWidth = 100
        tableView.addTableColumn(serviceCol)

        let accountCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("account"))
        accountCol.title = "Username"
        accountCol.width = 180
        accountCol.minWidth = 80
        tableView.addTableColumn(accountCol)

        let kindCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("kind"))
        kindCol.title = "Type"
        kindCol.width = 70
        kindCol.minWidth = 50
        tableView.addTableColumn(kindCol)

        tableView.dataSource = self
        tableView.delegate = self
        browseTableView = tableView

        scrollView.documentView = tableView
        content.addSubview(scrollView)

        let selectButton = NSButton(title: "Add Selected", target: self, action: #selector(keychainBrowseSelect))
        selectButton.bezelStyle = .rounded
        selectButton.keyEquivalent = "\r"
        selectButton.frame = NSRect(x: content.frame.width - 112, y: 8, width: 100, height: 28)
        selectButton.autoresizingMask = [.minXMargin, .maxYMargin]
        content.addSubview(selectButton)

        let cancelButton = NSButton(title: "Cancel", target: self, action: #selector(keychainBrowseCancel))
        cancelButton.bezelStyle = .rounded
        cancelButton.keyEquivalent = "\u{1b}"
        cancelButton.frame = NSRect(x: content.frame.width - 200, y: 8, width: 80, height: 28)
        cancelButton.autoresizingMask = [.minXMargin, .maxYMargin]
        content.addSubview(cancelButton)

        let countLabel = NSTextField(labelWithString: "\(keychainEntries.count) entries found")
        countLabel.font = NSFont.systemFont(ofSize: 11)
        countLabel.textColor = .secondaryLabelColor
        countLabel.frame = NSRect(x: 16, y: 14, width: 200, height: 16)
        countLabel.autoresizingMask = [.maxXMargin, .maxYMargin]
        countLabel.tag = 99
        content.addSubview(countLabel)

        window.contentView = content
        browseWindow = window
        window.makeKeyAndOrderFront(nil)
    }

    @objc func keychainSearchChanged(_ sender: NSSearchField) {
        let query = sender.stringValue.lowercased()
        if query.isEmpty {
            filteredEntries = keychainEntries
        } else {
            filteredEntries = keychainEntries.filter {
                $0.service.lowercased().contains(query) || $0.account.lowercased().contains(query)
            }
        }
        browseTableView?.reloadData()

        if let countLabel = browseWindow?.contentView?.findView(withTag: 99) as? NSTextField {
            countLabel.stringValue = "\(filteredEntries.count) of \(keychainEntries.count) entries"
        }
    }

    @objc func keychainBrowseSelect() {
        guard let tableView = browseTableView else { return }
        let selectedRows = tableView.selectedRowIndexes
        guard !selectedRows.isEmpty else { return }

        for row in selectedRows {
            guard row < filteredEntries.count else { continue }
            let entry = filteredEntries[row]
            addPasswordEntry(service: entry.service, account: entry.account)
        }

        browseWindow?.close()
    }

    @objc func keychainBrowseCancel() {
        browseWindow?.close()
    }

    // MARK: - Create Password

    @objc func openCreatePassword() {
        NSApp.activate(ignoringOtherApps: true)

        let alert = NSAlert()
        alert.messageText = "Create Keychain Password"
        alert.informativeText = "This adds a new generic password to your login keychain."

        let container = NSStackView()
        container.orientation = .vertical
        container.alignment = .leading
        container.spacing = 8
        container.translatesAutoresizingMaskIntoConstraints = false

        let serviceLabel = NSTextField(labelWithString: "Service / Website:")
        serviceLabel.font = NSFont.systemFont(ofSize: 12)
        let serviceField = NSTextField(frame: .zero)
        serviceField.placeholderString = "e.g. example.com"
        serviceField.translatesAutoresizingMaskIntoConstraints = false
        serviceField.widthAnchor.constraint(equalToConstant: 280).isActive = true

        let accountLabel = NSTextField(labelWithString: "Username:")
        accountLabel.font = NSFont.systemFont(ofSize: 12)
        let accountField = NSTextField(frame: .zero)
        accountField.placeholderString = "e.g. user@example.com"
        accountField.translatesAutoresizingMaskIntoConstraints = false
        accountField.widthAnchor.constraint(equalToConstant: 280).isActive = true

        let passwordLabel = NSTextField(labelWithString: "Password:")
        passwordLabel.font = NSFont.systemFont(ofSize: 12)
        let passwordField = NSSecureTextField(frame: .zero)
        passwordField.placeholderString = "Enter password"
        passwordField.translatesAutoresizingMaskIntoConstraints = false
        passwordField.widthAnchor.constraint(equalToConstant: 280).isActive = true

        container.addArrangedSubview(serviceLabel)
        container.addArrangedSubview(serviceField)
        container.setCustomSpacing(12, after: serviceField)
        container.addArrangedSubview(accountLabel)
        container.addArrangedSubview(accountField)
        container.setCustomSpacing(12, after: accountField)
        container.addArrangedSubview(passwordLabel)
        container.addArrangedSubview(passwordField)

        alert.accessoryView = container
        alert.addButton(withTitle: "Create")
        alert.addButton(withTitle: "Cancel")

        container.layoutSubtreeIfNeeded()

        guard alert.runModal() == .alertFirstButtonReturn else { return }

        let service = serviceField.stringValue.trimmingCharacters(in: .whitespaces)
        let account = accountField.stringValue.trimmingCharacters(in: .whitespaces)
        let password = passwordField.stringValue

        guard !service.isEmpty else {
            showError("Service / Website is required.")
            return
        }
        guard !password.isEmpty else {
            showError("Password is required.")
            return
        }

        guard let passwordData = password.data(using: .utf8) else { return }

        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecValueData as String: passwordData
        ]
        if !account.isEmpty {
            query[kSecAttrAccount as String] = account
        }

        let status = SecItemAdd(query as CFDictionary, nil)
        if status == errSecSuccess {
            addPasswordEntry(service: service, account: account)
        } else if status == errSecDuplicateItem {
            showError("A keychain entry for \"\(service)\" with that username already exists.")
        } else {
            showError("Failed to create keychain entry.\nError code: \(status)")
        }
    }

    // MARK: - NSTableViewDataSource & NSTableViewDelegate

    func numberOfRows(in tableView: NSTableView) -> Int {
        if tableView === browseTableView {
            return filteredEntries.count
        }
        if tableView === savedPasswordsTableView {
            return savedPasswordsForSettings.count
        }
        return 0
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let id = tableColumn?.identifier.rawValue ?? ""

        if tableView === browseTableView {
            guard row < filteredEntries.count else { return nil }
            let entry = filteredEntries[row]
            let cell = NSTextField(labelWithString: "")
            cell.lineBreakMode = .byTruncatingTail
            switch id {
            case "service": cell.stringValue = entry.service
            case "account": cell.stringValue = entry.account
            case "kind": cell.stringValue = entry.kind
            default: break
            }
            return cell
        }

        if tableView === savedPasswordsTableView {
            guard row < savedPasswordsForSettings.count else { return nil }
            let entry = savedPasswordsForSettings[row]
            let cell = NSTextField(labelWithString: "")
            cell.lineBreakMode = .byTruncatingTail
            switch id {
            case "pw_service": cell.stringValue = entry["service"] ?? ""
            case "pw_account": cell.stringValue = entry["account"] ?? ""
            default: break
            }
            return cell
        }

        return nil
    }

    // MARK: - About Window

    @objc func openAbout() {
        if let existing = aboutWindow, existing.isVisible {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 300),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "About TypeAround"
        window.center()
        window.isReleasedWhenClosed = false

        let contentView = NSView(frame: window.contentView!.bounds)
        contentView.autoresizingMask = [.width, .height]

        var y: CGFloat = 260

        let iconView = NSImageView(frame: NSRect(x: 118, y: y - 64, width: 64, height: 64))
        if let iconImage = NSApp.applicationIconImage {
            iconView.image = iconImage
        }
        contentView.addSubview(iconView)
        y -= 80

        let nameLabel = NSTextField(labelWithString: "TypeAround")
        nameLabel.font = NSFont.systemFont(ofSize: 18, weight: .semibold)
        nameLabel.alignment = .center
        nameLabel.frame = NSRect(x: 0, y: y, width: 300, height: 24)
        contentView.addSubview(nameLabel)
        y -= 24

        let versionLabel = NSTextField(labelWithString: "Version \(appVersion)")
        versionLabel.font = NSFont.systemFont(ofSize: 12)
        versionLabel.textColor = .secondaryLabelColor
        versionLabel.alignment = .center
        versionLabel.frame = NSRect(x: 0, y: y, width: 300, height: 18)
        contentView.addSubview(versionLabel)
        y -= 28

        let descLabel = NSTextField(labelWithString: "Bypass paste restrictions by simulating\nkeyboard input, one keystroke at a time.")
        descLabel.font = NSFont.systemFont(ofSize: 11)
        descLabel.textColor = .secondaryLabelColor
        descLabel.alignment = .center
        descLabel.maximumNumberOfLines = 2
        descLabel.frame = NSRect(x: 20, y: y, width: 260, height: 32)
        contentView.addSubview(descLabel)
        y -= 40

        let copyrightLabel = NSTextField(labelWithString: "\u{00A9} 2026 Eric Pullen. MIT License.")
        copyrightLabel.font = NSFont.systemFont(ofSize: 10)
        copyrightLabel.textColor = .tertiaryLabelColor
        copyrightLabel.alignment = .center
        copyrightLabel.frame = NSRect(x: 0, y: y, width: 300, height: 14)
        contentView.addSubview(copyrightLabel)
        y -= 28

        let linkButton = NSButton(title: "View on GitHub", target: self, action: #selector(openGitHub))
        linkButton.bezelStyle = .rounded
        linkButton.frame = NSRect(x: 95, y: y, width: 110, height: 28)
        contentView.addSubview(linkButton)

        window.contentView = contentView
        aboutWindow = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc func openGitHub() {
        if let url = URL(string: githubURL) {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Utilities

    func makeLabel(_ text: String, bold: Bool = false) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        if bold {
            label.font = NSFont.boldSystemFont(ofSize: NSFont.systemFontSize)
        } else {
            label.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        }
        return label
    }

    func showError(_ message: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "TypeAround"
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.runModal()
    }

    func typeString(_ string: String, withDelay: Bool = false) {
        let delayMs = keystrokeDelayMs
        let jitterMs = keystrokeJitterMs
        let shouldDelay = withDelay && delayMs > 0

        var utf16 = Array(string.utf16)
        for i in utf16.indices {
            if let keyDown = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true) {
                keyDown.keyboardSetUnicodeString(stringLength: 1, unicodeString: &utf16[i])
                keyDown.post(tap: .cgSessionEventTap)
            }
            if let keyUp = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: false) {
                keyUp.keyboardSetUnicodeString(stringLength: 1, unicodeString: &utf16[i])
                keyUp.post(tap: .cgSessionEventTap)
            }
            if shouldDelay {
                let jitter = jitterMs > 0 ? Int.random(in: -jitterMs...jitterMs) : 0
                let sleepMs = max(0, delayMs + jitter)
                usleep(useconds_t(sleepMs * 1000))
            }
        }
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory) // No dock icon
let delegate = AppDelegate()
app.delegate = delegate
app.run()
