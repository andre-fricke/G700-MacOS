import Cocoa
import IOKit.hid
import UniformTypeIdentifiers

final class BindingRow: NSObject {
    let label: NSTextField
    let function = NSPopUpButton(frame:.zero,pullsDown:false)
    let detail = NSPopUpButton(frame:.zero,pullsDown:false)
    let modifiers: [NSButton] = (0..<4).map { _ in NSButton(checkboxWithTitle:"",target:nil,action:nil) }
    var original: [UInt8] = [0x8f,0,0]
    init(index: Int) {
        let names = ["1 · Linksklick","2 · Rechtsklick","3 · Radklick","G4","G5","G6","G7","G8","G9","G10","G11","Taste 12","Taste 13"]
        label = NSTextField(labelWithString:names[index])
        super.init()
        function.addItems(withTitles:FunctionChoice.all.map(\.title));function.target = self;function.action = #selector(changed)
    }
    func render(_ raw: [UInt8]) {
        original = raw
        let assignment = FunctionChoice.describe(raw)
        function.selectItem(at:assignment.function);configureDetail()
        if assignment.detail < detail.numberOfItems { detail.selectItem(at:assignment.detail) }
        for i in 0..<4 { modifiers[i].state = assignment.modifiers & (1 << i) != 0 ? .on : .off }
    }
    @objc func changed() { configureDetail() }
    func configureDetail() {
        detail.removeAllItems()
        let choice = FunctionChoice.all[function.indexOfSelectedItem]
        switch choice.detail {
        case .key: detail.addItems(withTitles:KeyChoice.all.map(\.title))
        case .mouse: detail.addItems(withTitles:(1...16).map { n in
            let names = [1:"Links",2:"Rechts",3:"Radklick",4:"Zurück",5:"Vorwärts"]
            return names[n].map { "\(n) · \($0)" } ?? "Maustaste \(n)"
        })
        case .none: detail.addItem(withTitle:choice.raw == nil ? "Vorhandene Zuordnung" : "–")
        }
        detail.isEnabled = choice.detail != .none
        for modifier in modifiers { modifier.isEnabled = choice.detail == .key }
    }
    func binding() -> [UInt8] {
        let choice = FunctionChoice.all[function.indexOfSelectedItem]
        switch choice.detail {
        case .key:
            let flags = modifiers.enumerated().reduce(UInt8(0)) { $0 | ($1.element.state == .on ? UInt8(1 << $1.offset) : 0) }
            return [0x82,flags,KeyChoice.all[detail.indexOfSelectedItem].usage]
        case .mouse: return FunctionChoice.mouse(detail.indexOfSelectedItem+1)
        case .none: return choice.raw ?? original
        }
    }
    func setEnabled(_ enabled: Bool) {
        function.isEnabled = enabled
        let kind = FunctionChoice.all[function.indexOfSelectedItem].detail
        detail.isEnabled = enabled && kind != .none
        for button in modifiers { button.isEnabled = enabled && kind == .key }
    }
}

final class Editor: NSObject, NSApplicationDelegate, NSWindowDelegate {
    var window: NSWindow!
    let readButton = NSButton(title:"Von Maus lesen",target:nil,action:nil)
    let saveButton = NSButton(title:"Auf Maus speichern",target:nil,action:nil)
    let restoreButton = NSButton(title:"Backup laden…",target:nil,action:nil)
    let backupButton = NSButton(title:"Sicherungen",target:nil,action:nil)
    let profilePicker = NSPopUpButton(frame:.zero,pullsDown:false)
    let status = NSTextField(wrappingLabelWithString:"")
    let progress = NSProgressIndicator()
    let bindings = (0..<13).map { BindingRow(index:$0) }
    let dpiX = (0..<5).map { _ in NSTextField(string:"") }
    let dpiY = (0..<5).map { _ in NSTextField(string:"") }
    var snapshot: ProfileSnapshot?
    var drafts: [UInt8:G700Profile] = [:]
    var selectedPage: UInt8?
    var busy = false
    var backupDirectory: URL {
        FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
            .appendingPathComponent("G700 Mac/Backups",isDirectory:true)
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu(), appItem = NSMenuItem(), submenu = NSMenu()
        submenu.addItem(withTitle:"Quit G700 Mac",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        appItem.submenu = submenu;menu.addItem(appItem)
        let fileItem = NSMenuItem(), fileMenu = NSMenu(title:"File")
        let recovery = NSMenuItem(title:"Backup direkt wiederherstellen…",action:#selector(recoverBackup),keyEquivalent:"")
        recovery.target = self;fileMenu.addItem(recovery);fileItem.submenu = fileMenu;menu.addItem(fileItem);NSApp.mainMenu = menu
        window = NSWindow(contentRect:NSRect(x:0,y:0,width:920,height:720),styleMask:[.titled,.closable,.miniaturizable,.resizable],backing:.buffered,defer:false)
        window.title = "G700 Mac — Tasten & DPI";window.minSize = NSSize(width:920,height:680);window.delegate = self
        let content = window.contentView!
        func place(_ view: NSView,_ rect: NSRect,_ resize: NSView.AutoresizingMask = [.minYMargin]) {
            view.frame = rect;view.autoresizingMask = resize;content.addSubview(view)
        }
        let title = NSTextField(labelWithString:"Logitech G700");title.font = .systemFont(ofSize:23,weight:.semibold)
        place(title,NSRect(x:18,y:674,width:650,height:30))
        let hint = NSTextField(wrappingLabelWithString:"Empfänger zum Bearbeiten direkt am Mac anschließen. Maus beim Lesen und Speichern bewegen. Änderungen bleiben in der Maus gespeichert; diese App muss danach nicht laufen.")
        place(hint,NSRect(x:18,y:628,width:880,height:40),[.width,.minYMargin])
        for (button,selector) in [(readButton,#selector(readMouse)),(saveButton,#selector(saveMouse)),(restoreButton,#selector(loadBackup)),(backupButton,#selector(showBackups))] { button.target = self;button.action = selector }
        place(readButton,NSRect(x:16,y:586,width:155,height:32))
        profilePicker.target = self;profilePicker.action = #selector(changeProfile)
        profilePicker.addItem(withTitle:"Zuerst einlesen")
        place(profilePicker,NSRect(x:180,y:586,width:205,height:32))
        place(saveButton,NSRect(x:396,y:586,width:180,height:32))
        place(restoreButton,NSRect(x:586,y:586,width:155,height:32))
        place(backupButton,NSRect(x:752,y:586,width:150,height:32))
        let tabs = NSTabView(frame:NSRect(x:16,y:112,width:888,height:464));tabs.autoresizingMask = [.width,.height]
        let buttonsTab = NSTabViewItem(identifier:"buttons");buttonsTab.label = "Tasten"
        let buttonContent = NSView(frame:NSRect(x:0,y:0,width:860,height:420))
        func label(_ text: String,x: CGFloat,y: CGFloat,w: CGFloat,in parent: NSView) {
            let field = NSTextField(labelWithString:text);field.frame = NSRect(x:x,y:y,width:w,height:20);field.font = .systemFont(ofSize:12,weight:.medium);parent.addSubview(field)
        }
        label("Maustaste",x:12,y:396,w:100,in:buttonContent)
        label("Funktion",x:125,y:396,w:210,in:buttonContent)
        label("Taste / Wert",x:350,y:396,w:200,in:buttonContent)
        for (i,name) in ["Ctrl","Shift","Option","Cmd"].enumerated() { label(name,x:568+CGFloat(i)*62,y:396,w:60,in:buttonContent) }
        for (i,row) in bindings.enumerated() {
            let y = CGFloat(363-i*28)
            row.label.frame = NSRect(x:12,y:y+4,width:110,height:22);buttonContent.addSubview(row.label)
            row.function.frame = NSRect(x:120,y:y,width:224,height:27);buttonContent.addSubview(row.function)
            row.detail.frame = NSRect(x:348,y:y,width:208,height:27);buttonContent.addSubview(row.detail)
            for (j,button) in row.modifiers.enumerated() { button.frame = NSRect(x:578+CGFloat(j)*62,y:y+2,width:24,height:24);buttonContent.addSubview(button) }
            row.render([0x8f,0,0])
        }
        buttonsTab.view = buttonContent;tabs.addTabViewItem(buttonsTab)
        let dpiTab = NSTabViewItem(identifier:"dpi");dpiTab.label = "DPI"
        let dpiContent = NSView(frame:buttonContent.frame)
        label("Stufe",x:24,y:378,w:100,in:dpiContent);label("DPI X",x:160,y:378,w:140,in:dpiContent);label("DPI Y",x:330,y:378,w:140,in:dpiContent)
        for i in 0..<5 {
            let y = CGFloat(320-i*48)
            label("Stufe \(i+1)",x:24,y:y+4,w:100,in:dpiContent)
            dpiX[i].frame = NSRect(x:160,y:y,width:135,height:28);dpiY[i].frame = NSRect(x:330,y:y,width:135,height:28)
            for field in [dpiX[i],dpiY[i]] { field.alignment = .right;field.placeholderString = "DPI";dpiContent.addSubview(field) }
        }
        let dpiHint = NSTextField(wrappingLabelWithString:"25–5700 DPI. Zweimal 0 schaltet eine Stufe aus. Gleiche Werte für X und Y ergeben dieselbe Empfindlichkeit in beide Richtungen. Die Maus verwendet die nächstliegende unterstützte Stufe.\n\nZum Wechseln an der Maus einer Taste „DPI wechseln“, „DPI erhöhen“ oder „DPI verringern“ zuweisen.")
        dpiHint.frame = NSRect(x:24,y:18,width:790,height:92);dpiContent.addSubview(dpiHint)
        dpiTab.view = dpiContent;tabs.addTabViewItem(dpiTab);content.addSubview(tabs)
        place(status,NSRect(x:18,y:45,width:880,height:58),[.width,.maxYMargin]);status.font = .systemFont(ofSize:12)
        progress.isIndeterminate = true;progress.style = .bar;progress.isDisplayedWhenStopped = false
        place(progress,NSRect(x:18,y:18,width:780,height:16),[.width,.maxYMargin])
        let help = NSButton(title:"Hilfe",target:self,action:#selector(showHelp));place(help,NSRect(x:816,y:10,width:86,height:30),[.minXMargin,.maxYMargin])
        setStatus("Bereit. Von Maus lesen lädt die vorhandenen Tasten und DPI-Stufen. Es wird dabei nichts an der Maus geändert.")
        setBusy(false);window.center();window.makeKeyAndOrderFront(nil);NSApp.activate(ignoringOtherApps:true)
    }
    func setStatus(_ text: String) { status.stringValue = text }
    func setBusy(_ value: Bool) {
        busy = value;readButton.isEnabled = !value;saveButton.isEnabled = !value && snapshot != nil
        profilePicker.isEnabled = !value && snapshot != nil;restoreButton.isEnabled = !value && snapshot != nil
        backupButton.isEnabled = !value
        for row in bindings { row.setEnabled(!value && snapshot != nil) }
        for field in dpiX+dpiY { field.isEnabled = !value && snapshot != nil }
        if value { progress.startAnimation(nil) } else { progress.stopAnimation(nil) }
    }
    func permission() -> Bool {
        guard IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted else {
            setStatus("Freigabe erforderlich: System Settings → Privacy & Security → Input Monitoring → G700 Mac erlauben. Danach die App beenden und neu öffnen.")
            _ = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
            return false
        }
        return true
    }
    func run<T>(_ operation: @escaping (ProfileStore) throws -> T, completion: @escaping (T) -> Void) {
        guard !busy,permission() else { return }
        setBusy(true)
        let directory = backupDirectory
        DispatchQueue.global(qos:.userInitiated).async {
            do {
                let connection = HIDConnection()
                let result = try connection.withReceiver { device -> T in
                    let store = ProfileStore(device:device,backupDirectory:directory)
                    store.log = { line in DispatchQueue.main.async { self.setStatus(line) } }
                    return try operation(store)
                }
                DispatchQueue.main.async { completion(result);self.setBusy(false) }
            } catch { DispatchQueue.main.async { self.setStatus(error.localizedDescription);self.setBusy(false) } }
        }
    }
    @objc func readMouse() {
        guard !busy else { return }
        window.makeFirstResponder(nil)
        setStatus("Lese Mausprofile und sichere den aktuellen Stand. Maus bitte wach halten …")
        run({ try $0.read() }) { result in
            self.snapshot = result;self.drafts = result.profiles
            self.profilePicker.removeAllItems()
            for location in result.directory.locations { self.profilePicker.addItem(withTitle:"Profil \(location.index+1)\(location.index == result.activeIndex ? " · aktiv" : "")") }
            let index = result.directory.locations.firstIndex(where:{$0.index == result.activeIndex}) ?? 0
            self.profilePicker.selectItem(at:index);self.selectedPage = result.directory.locations[index].page
            self.render();self.setStatus("Eingelesen und gesichert. Änderungen mit Auf Maus speichern dauerhaft übernehmen. Die Maus kann danach ohne diese App verwendet werden.")
        }
    }
    func render() {
        guard let page = selectedPage, let profile = drafts[page] else { return }
        for i in 0..<13 { bindings[i].render(profile.binding(i)) }
        for i in 0..<5 { dpiX[i].integerValue = profile.dpi(i).x;dpiY[i].integerValue = profile.dpi(i).y }
    }
    func collect() throws -> G700Profile {
        guard let page = selectedPage, var profile = drafts[page] else { throw EditorError("Bitte zuerst ein Mausprofil einlesen.") }
        for i in 0..<13 { try profile.setBinding(i,bindings[i].binding()) }
        for i in 0..<5 {
            guard let x = Int(dpiX[i].stringValue.trimmingCharacters(in:.whitespacesAndNewlines)),
                  let y = Int(dpiY[i].stringValue.trimmingCharacters(in:.whitespacesAndNewlines)) else { throw EditorError("DPI-Stufe \(i+1): Bitte ganze Zahlen eingeben.") }
            try profile.setDPI(i,x:x,y:y)
        }
        try profile.validateForSave();return profile
    }
    @objc func changeProfile() {
        guard let snapshot = snapshot else { return }
        window.makeFirstResponder(nil)
        do {
            let previous = selectedPage!
            drafts[previous] = try collect()
            selectedPage = snapshot.directory.locations[profilePicker.indexOfSelectedItem].page
            render()
        } catch {
            if let index = snapshot.directory.locations.firstIndex(where:{$0.page == selectedPage}) { profilePicker.selectItem(at:index) }
            setStatus(error.localizedDescription)
        }
    }
    @objc func saveMouse() {
        guard !busy, let current = snapshot,let page = selectedPage,
              let location = current.directory.locations.first(where:{$0.page == page}), let expected = current.profiles[page] else { return }
        window.makeFirstResponder(nil)
        do {
            let edited = try collect();drafts[page] = edited;render()
            setStatus("Speichere Profil \(location.index+1). Empfänger nicht abziehen; Maus wach halten …")
            run({ store in try store.save(edited,location:location,expected:expected,directory:current.directory.bytes) }) { url in
                var profiles = current.profiles;profiles[page] = edited
                self.snapshot = ProfileSnapshot(directory:current.directory,profiles:profiles,activeIndex:current.activeIndex)
                self.setStatus("Profil \(location.index+1) gespeichert und geprüft. Sicherung: \(url.lastPathComponent). Die App kann jetzt geschlossen werden.")
            }
        } catch { setStatus(error.localizedDescription) }
    }
    @objc func loadBackup() {
        guard !busy,let current = snapshot else { return }
        let panel = NSOpenPanel();panel.allowedContentTypes = [.json];panel.directoryURL = backupDirectory
        panel.canChooseDirectories = false;panel.allowsMultipleSelection = false;panel.prompt = "Backup laden"
        panel.beginSheetModal(for:window) { response in
            guard response == .OK,let url = panel.url else { return }
            do {
                let decoder = JSONDecoder();decoder.dateDecodingStrategy = .iso8601
                let backup = try decoder.decode(ProfileBackup.self,from:Data(contentsOf:url))
                let profile = try backup.validatedProfile()
                guard current.directory.bytes == Array(backup.directory), let index = current.directory.locations.firstIndex(of:backup.location) else { throw EditorError("Die Sicherung passt nicht zum eingelesenen Profilverzeichnis.") }
                self.drafts[backup.location.page] = profile;self.selectedPage = backup.location.page
                self.profilePicker.selectItem(at:index);self.render()
                self.setStatus("Sicherung geladen. Prüfe Tasten und DPI; erst Auf Maus speichern übernimmt sie in die Maus.")
            } catch { self.setStatus(error.localizedDescription) }
        }
    }
    @objc func recoverBackup() {
        guard !busy else { return }
        let panel = NSOpenPanel();panel.allowedContentTypes = [.json];panel.directoryURL = backupDirectory
        panel.canChooseDirectories = false;panel.allowsMultipleSelection = false
        panel.beginSheetModal(for:window) { response in
            guard response == .OK,let url = panel.url else { return }
            do {
                let decoder = JSONDecoder();decoder.dateDecodingStrategy = .iso8601
                let record = try decoder.decode(ProfileBackup.self,from:Data(contentsOf:url))
                _ = try record.validatedProfile()
                let alert = NSAlert();alert.messageText = "Profil \(record.location.index+1) wiederherstellen?"
                alert.informativeText = "Die Sicherung \(url.lastPathComponent) wird direkt in die Maus geschrieben. Empfänger angeschlossen lassen und Maus wach halten."
                alert.addButton(withTitle:"Wiederherstellen");alert.addButton(withTitle:"Cancel")
                alert.beginSheetModal(for:self.window) { response in
                    guard response == .alertFirstButtonReturn else { return }
                    self.run({ try $0.recover(record) }) { _ in
                        self.snapshot = nil;self.drafts = [:];self.selectedPage = nil
                        self.profilePicker.removeAllItems();self.profilePicker.addItem(withTitle:"Erneut einlesen")
                        self.setStatus("Sicherung wiederhergestellt und geprüft. Von Maus lesen lädt den wiederhergestellten Stand.")
                    }
                }
            } catch { self.setStatus(error.localizedDescription) }
        }
    }
    @objc func showBackups() {
        do { try FileManager.default.createDirectory(at:backupDirectory,withIntermediateDirectories:true);NSWorkspace.shared.open(backupDirectory) }
        catch { setStatus(error.localizedDescription) }
    }
    @objc func showHelp() {
        let alert = NSAlert();alert.messageText = "G700 Mac"
        alert.informativeText = "1. G700-Empfänger direkt am Mac anschließen.\n2. Unter System Settings → Privacy & Security → Input Monitoring G700 Mac erlauben und App neu öffnen.\n3. Falls der Empfänger belegt ist: Karabiner-Elements → Devices → USB Receiver (Keyboard) → Modify events vorübergehend ausschalten. Danach wieder einschalten.\n4. Maus beim Lesen und Speichern bewegen.\n\nAuf Maus speichern ändert das gespeicherte Profil. Sicherungen entstehen automatisch; Backup laden lädt sie zuerst zur Prüfung in den Editor. Bestehende Makros bleiben mit Unverändert erhalten. Neue Ablaufmakros werden nicht erstellt."
        alert.addButton(withTitle:"OK");alert.beginSheetModal(for:window)
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool { !busy }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply { busy ? .terminateCancel : .terminateNow }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
@main struct Main {
    static func main() {
        let app = NSApplication.shared;let delegate = Editor();app.delegate = delegate;app.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) { app.run() }
    }
}
