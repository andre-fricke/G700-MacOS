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
        let names = ["1 · Left Click","2 · Right Click","3 · Middle Click","G4","G5","G6","G7","G8","G9","G10","G11","Button 12","Button 13"]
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
            let names = [1:"Left",2:"Right",3:"Middle Click",4:"Back",5:"Forward"]
            return names[n].map { "\(n) · \($0)" } ?? "Mouse Button \(n)"
        })
        case .none: detail.addItem(withTitle:choice.raw == nil ? "Existing Assignment" : "–")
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
    let readButton = NSButton(title:"Read from Mouse",target:nil,action:nil)
    let saveButton = NSButton(title:"Save to Mouse",target:nil,action:nil)
    let restoreButton = NSButton(title:"Load Backup…",target:nil,action:nil)
    let backupButton = NSButton(title:"Backups",target:nil,action:nil)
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
        let recovery = NSMenuItem(title:"Restore Backup Directly…",action:#selector(recoverBackup),keyEquivalent:"")
        recovery.target = self;fileMenu.addItem(recovery);fileItem.submenu = fileMenu;menu.addItem(fileItem);NSApp.mainMenu = menu
        window = NSWindow(contentRect:NSRect(x:0,y:0,width:920,height:720),styleMask:[.titled,.closable,.miniaturizable,.resizable],backing:.buffered,defer:false)
        window.title = "G700 Mac — Buttons & DPI";window.minSize = NSSize(width:920,height:680);window.delegate = self
        let content = window.contentView!
        func place(_ view: NSView,_ rect: NSRect,_ resize: NSView.AutoresizingMask = [.minYMargin]) {
            view.frame = rect;view.autoresizingMask = resize;content.addSubview(view)
        }
        let title = NSTextField(labelWithString:"Logitech G700");title.font = .systemFont(ofSize:23,weight:.semibold)
        place(title,NSRect(x:18,y:674,width:650,height:30))
        let hint = NSTextField(wrappingLabelWithString:"Connect the receiver directly to your Mac to edit settings. Keep the mouse awake while reading or saving. Settings are stored on the mouse; this app does not need to stay open.")
        place(hint,NSRect(x:18,y:628,width:880,height:40),[.width,.minYMargin])
        for (button,selector) in [(readButton,#selector(readMouse)),(saveButton,#selector(saveMouse)),(restoreButton,#selector(loadBackup)),(backupButton,#selector(showBackups))] { button.target = self;button.action = selector }
        place(readButton,NSRect(x:16,y:586,width:155,height:32))
        profilePicker.target = self;profilePicker.action = #selector(changeProfile)
        profilePicker.addItem(withTitle:"Read a Profile First")
        place(profilePicker,NSRect(x:180,y:586,width:205,height:32))
        place(saveButton,NSRect(x:396,y:586,width:180,height:32))
        place(restoreButton,NSRect(x:586,y:586,width:155,height:32))
        place(backupButton,NSRect(x:752,y:586,width:150,height:32))
        let tabs = NSTabView(frame:NSRect(x:16,y:112,width:888,height:464));tabs.autoresizingMask = [.width,.height]
        let buttonsTab = NSTabViewItem(identifier:"buttons");buttonsTab.label = "Buttons"
        let buttonContent = NSView(frame:NSRect(x:0,y:0,width:860,height:420))
        func label(_ text: String,x: CGFloat,y: CGFloat,w: CGFloat,in parent: NSView) {
            let field = NSTextField(labelWithString:text);field.frame = NSRect(x:x,y:y,width:w,height:20);field.font = .systemFont(ofSize:12,weight:.medium);parent.addSubview(field)
        }
        label("Mouse Button",x:12,y:396,w:100,in:buttonContent)
        label("Function",x:125,y:396,w:210,in:buttonContent)
        label("Key / Value",x:350,y:396,w:200,in:buttonContent)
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
        label("Stage",x:24,y:378,w:100,in:dpiContent);label("DPI X",x:160,y:378,w:140,in:dpiContent);label("DPI Y",x:330,y:378,w:140,in:dpiContent)
        for i in 0..<5 {
            let y = CGFloat(320-i*48)
            label("Stage \(i+1)",x:24,y:y+4,w:100,in:dpiContent)
            dpiX[i].frame = NSRect(x:160,y:y,width:135,height:28);dpiY[i].frame = NSRect(x:330,y:y,width:135,height:28)
            for field in [dpiX[i],dpiY[i]] { field.alignment = .right;field.placeholderString = "DPI";dpiContent.addSubview(field) }
        }
        let dpiHint = NSTextField(wrappingLabelWithString:"25–5700 DPI. Set both values to 0 to disable a stage. Use equal X and Y values for equal sensitivity in both directions. The nearest supported setting will be used.\n\nTo switch DPI on the mouse, assign a button to Cycle DPI, Increase DPI, or Decrease DPI.")
        dpiHint.frame = NSRect(x:24,y:18,width:790,height:92);dpiContent.addSubview(dpiHint)
        dpiTab.view = dpiContent;tabs.addTabViewItem(dpiTab);content.addSubview(tabs)
        place(status,NSRect(x:18,y:45,width:880,height:58),[.width,.maxYMargin]);status.font = .systemFont(ofSize:12)
        progress.isIndeterminate = true;progress.style = .bar;progress.isDisplayedWhenStopped = false
        place(progress,NSRect(x:18,y:18,width:780,height:16),[.width,.maxYMargin])
        let help = NSButton(title:"Help",target:self,action:#selector(showHelp));place(help,NSRect(x:816,y:10,width:86,height:30),[.minXMargin,.maxYMargin])
        setStatus("Ready. Read from Mouse loads the existing button assignments and DPI stages without changing the mouse.")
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
            setStatus("Permission required: enable G700 Mac in System Settings → Privacy & Security → Input Monitoring, then quit and reopen the app.")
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
        setStatus("Reading mouse profiles and backing up the current settings. Keep the mouse awake…")
        run({ try $0.read() }) { result in
            self.snapshot = result;self.drafts = result.profiles
            self.profilePicker.removeAllItems()
            for location in result.directory.locations { self.profilePicker.addItem(withTitle:"Profile \(location.index+1)\(location.index == result.activeIndex ? " · active" : "")") }
            let index = result.directory.locations.firstIndex(where:{$0.index == result.activeIndex}) ?? 0
            self.profilePicker.selectItem(at:index);self.selectedPage = result.directory.locations[index].page
            self.render();self.setStatus("Profiles loaded and backed up. Click Save to Mouse to apply your changes permanently. The mouse can then be used without this app.")
        }
    }
    func render() {
        guard let page = selectedPage, let profile = drafts[page] else { return }
        for i in 0..<13 { bindings[i].render(profile.binding(i)) }
        for i in 0..<5 { dpiX[i].integerValue = profile.dpi(i).x;dpiY[i].integerValue = profile.dpi(i).y }
    }
    func collect() throws -> G700Profile {
        guard let page = selectedPage, var profile = drafts[page] else { throw EditorError("Please read a mouse profile first.") }
        for i in 0..<13 { try profile.setBinding(i,bindings[i].binding()) }
        for i in 0..<5 {
            guard let x = Int(dpiX[i].stringValue.trimmingCharacters(in:.whitespacesAndNewlines)),
                  let y = Int(dpiY[i].stringValue.trimmingCharacters(in:.whitespacesAndNewlines)) else { throw EditorError("DPI stage \(i+1): please enter whole numbers.") }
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
            setStatus("Saving profile \(location.index+1). Keep the receiver connected and the mouse awake…")
            run({ store in try store.save(edited,location:location,expected:expected,directory:current.directory.bytes) }) { url in
                var profiles = current.profiles;profiles[page] = edited
                self.snapshot = ProfileSnapshot(directory:current.directory,profiles:profiles,activeIndex:current.activeIndex)
                self.setStatus("Profile \(location.index+1) saved and verified. Backup: \(url.lastPathComponent). You can now close the app.")
            }
        } catch { setStatus(error.localizedDescription) }
    }
    @objc func loadBackup() {
        guard !busy,let current = snapshot else { return }
        let panel = NSOpenPanel();panel.allowedContentTypes = [.json];panel.directoryURL = backupDirectory
        panel.canChooseDirectories = false;panel.allowsMultipleSelection = false;panel.prompt = "Load Backup"
        panel.beginSheetModal(for:window) { response in
            guard response == .OK,let url = panel.url else { return }
            do {
                let decoder = JSONDecoder();decoder.dateDecodingStrategy = .iso8601
                let backup = try decoder.decode(ProfileBackup.self,from:Data(contentsOf:url))
                let profile = try backup.validatedProfile()
                guard current.directory.bytes == Array(backup.directory), let index = current.directory.locations.firstIndex(of:backup.location) else { throw EditorError("The backup does not match the loaded profile directory.") }
                self.drafts[backup.location.page] = profile;self.selectedPage = backup.location.page
                self.profilePicker.selectItem(at:index);self.render()
                self.setStatus("Backup loaded. Review the buttons and DPI settings, then click Save to Mouse to apply them.")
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
                let alert = NSAlert();alert.messageText = "Restore profile \(record.location.index+1)?"
                alert.informativeText = "The backup \(url.lastPathComponent) will be written directly to the mouse. Keep the receiver connected and the mouse awake."
                alert.addButton(withTitle:"Restore");alert.addButton(withTitle:"Cancel")
                alert.beginSheetModal(for:self.window) { response in
                    guard response == .alertFirstButtonReturn else { return }
                    self.run({ try $0.recover(record) }) { _ in
                        self.snapshot = nil;self.drafts = [:];self.selectedPage = nil
                        self.profilePicker.removeAllItems();self.profilePicker.addItem(withTitle:"Read Again")
                        self.setStatus("Backup restored and verified. Click Read from Mouse to load the restored settings.")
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
        alert.informativeText = "1. Connect the G700 receiver directly to your Mac.\n2. Enable G700 Mac in System Settings → Privacy & Security → Input Monitoring, then reopen the app.\n3. If the receiver is busy: in Karabiner-Elements → Devices, temporarily turn off Modify events for USB Receiver (Keyboard). Turn it back on after editing.\n4. Move the mouse while reading or saving.\n\nSave to Mouse updates the stored profile. Backups are created automatically; Load Backup opens a backup in the editor for review first. Keep Existing preserves existing macros. Creating new action-sequence macros is not supported."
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
