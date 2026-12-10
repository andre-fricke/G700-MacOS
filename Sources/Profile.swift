import Foundation

struct EditorError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct G700Profile: Equatable {
    static let size = 512
    static let buttonCount = 13
    private(set) var bytes: [UInt8]
    init(_ bytes: [UInt8]) throws {
        guard bytes.count == Self.size, Self.crc(Array(bytes.prefix(510))) == (UInt16(bytes[510]) << 8 | UInt16(bytes[511])) else {
            throw EditorError("Ungültiges Profil oder falsche Prüfsumme. Es wird nichts geschrieben.")
        }
        self.bytes = bytes
    }
    static func crc(_ bytes: [UInt8]) -> UInt16 {
        var result: UInt16 = 0xffff
        for byte in bytes {
            result ^= UInt16(byte) << 8
            for _ in 0..<8 { result = result & 0x8000 != 0 ? (result &<< 1) ^ 0x1021 : result &<< 1 }
        }
        return result
    }
    private mutating func updateCRC() {
        let value = Self.crc(Array(bytes.prefix(510)))
        bytes[510] = UInt8(value >> 8);bytes[511] = UInt8(value & 255)
    }
    func binding(_ slot: Int) -> [UInt8] { Array(bytes[35+slot*3..<38+slot*3]) }
    mutating func setBinding(_ slot: Int, _ value: [UInt8]) throws {
        guard (0..<13).contains(slot), value.count == 3 else { throw EditorError("Ungültige Tastenzuordnung.") }
        bytes.replaceSubrange(35+slot*3..<38+slot*3,with:value);updateCRC()
    }
    // G700 wireless calibration from libratbag's c531 device definition:
    // DpiRange=0:5700@23.53, rounded to the nearest 25 DPI.
    static func dpi(for raw: UInt8) -> Int { Int((Double(raw) * 23.53 / 25).rounded()) * 25 }
    static func raw(for dpi: Int) throws -> UInt8 {
        guard dpi == 0 || (25...5700).contains(dpi) else { throw EditorError("DPI müssen zwischen 25 und 5700 liegen. 0 schaltet eine Stufe aus.") }
        if dpi == 0 { return 0 }
        return (UInt8(1)...UInt8(242)).min(by: { abs(Self.dpi(for:$0)-dpi) < abs(Self.dpi(for:$1)-dpi) })!
    }
    func dpi(_ slot: Int) -> (x: Int,y: Int) { (Self.dpi(for:bytes[slot*4]),Self.dpi(for:bytes[slot*4+1])) }
    mutating func setDPI(_ slot: Int, x: Int, y: Int) throws {
        guard (0..<5).contains(slot), (x == 0) == (y == 0) else { throw EditorError("Eine DPI-Stufe benötigt zwei Werte oder zweimal 0.") }
        // Preserve the original raw code for unchanged displayed DPI, including
        // devices with two raw codes rounded to the same visible value.
        let nextX = x == dpi(slot).x ? bytes[slot*4] : try Self.raw(for:x)
        let nextY = y == dpi(slot).y ? bytes[slot*4+1] : try Self.raw(for:y)
        bytes[slot*4] = nextX;bytes[slot*4+1] = nextY
        updateCRC()
    }
    func validateForSave() throws {
        let enabled = (0..<5).filter { bytes[$0*4] != 0 && bytes[$0*4+1] != 0 }
        guard !enabled.isEmpty else { throw EditorError("Mindestens eine DPI-Stufe muss aktiv bleiben.") }
        let originalDefault = Int(bytes[20] & 0x7f)
        if originalDefault < 5 && !enabled.contains(originalDefault) {
            throw EditorError("Die bisherige Start-DPI-Stufe \(originalDefault+1) muss aktiv bleiben.")
        }
    }
}

struct ProfileLocation: Codable, Equatable {
    let index: Int
    let page: UInt8
}
struct ProfileDirectory {
    let bytes: [UInt8]
    let locations: [ProfileLocation]
    init(_ bytes: [UInt8]) throws {
        _ = try G700Profile(bytes) // Directory uses the same page CRC.
        var entries: [ProfileLocation] = []
        for i in 0..<5 {
            let page = bytes[i*3]
            if page == 0xff { break }
            guard (2...31).contains(page), bytes[i*3+1] == 0,
                  !entries.contains(where:{$0.page == page}) else { throw EditorError("Dieses Profilverzeichnis wird nicht unterstützt. Es wird nichts geschrieben.") }
            entries.append(ProfileLocation(index:i,page:page))
        }
        guard !entries.isEmpty else { throw EditorError("Keine gespeicherten G700-Profile gefunden.") }
        self.bytes = bytes;locations = entries
    }
    func index(for active: [UInt8]) throws -> Int {
        guard active.count == 3 else { throw EditorError("Ungültige Profilantwort.") }
        if active[0] == 0, locations.contains(where:{$0.index == Int(active[1])}) { return Int(active[1]) }
        if active[0] == 1, active[2] == 0, let entry = locations.first(where:{$0.page == active[1]}) { return entry.index }
        throw EditorError("Kein gespeichertes Profil aktiv. Bitte an der Maus ein gespeichertes Profil wählen und erneut einlesen.")
    }
}

struct ProfileSnapshot {
    let directory: ProfileDirectory
    let profiles: [UInt8: G700Profile]
    let activeIndex: Int
}
struct ProfileBackup: Codable {
    let format: String
    let version: Int
    let date: Date
    let vendorID: Int
    let productID: Int
    let location: ProfileLocation
    let directory: Data
    let profile: Data
    init(location: ProfileLocation, directory: [UInt8], profile: G700Profile) {
        format = "G700-MacOS Profile Backup";version = 1;date = Date()
        vendorID = 1133;productID = 50481
        self.location = location;self.directory = Data(directory);self.profile = Data(profile.bytes)
    }
    func validatedProfile() throws -> G700Profile {
        guard format == "G700-MacOS Profile Backup", version == 1, vendorID == 1133,productID == 50481 else { throw EditorError("Diese Datei ist keine unterstützte G700-Sicherung.") }
        let dir = try ProfileDirectory(Array(directory))
        guard dir.locations.contains(location) else { throw EditorError("Profilposition der Sicherung ist ungültig.") }
        return try G700Profile(Array(profile))
    }
}

protocol ProfileDevice: AnyObject {
    func readPage(_ page: UInt8) throws -> [UInt8]
    func activeSelection() throws -> [UInt8]
    func select(_ selection: [UInt8]) throws
    func uploadRAM(_ bytes: [UInt8]) throws
    func readRAM(_ count: Int) throws -> [UInt8]
    func erase(_ page: UInt8) throws
    func copyRAM(to page: UInt8, offset: Int) throws
}

final class ProfileStore {
    let device: ProfileDevice
    let backupDirectory: URL
    var log: (String) -> Void = { _ in }
    init(device: ProfileDevice, backupDirectory: URL) { self.device = device;self.backupDirectory = backupDirectory }
    @discardableResult func backup(_ profile: G700Profile, at location: ProfileLocation, directory: [UInt8]) throws -> URL {
        try FileManager.default.createDirectory(at:backupDirectory,withIntermediateDirectories:true)
        let record = ProfileBackup(location:location,directory:directory,profile:profile)
        let encoder = JSONEncoder();encoder.outputFormatting = [.prettyPrinted,.sortedKeys];encoder.dateEncodingStrategy = .iso8601
        let stamp = ISO8601DateFormatter().string(from:Date()).replacingOccurrences(of:":",with:"-")
        let url = backupDirectory.appendingPathComponent("G700-Profil-\(location.index+1)-\(stamp)-\(UUID().uuidString.prefix(8)).json")
        try encoder.encode(record).write(to:url,options:.atomic)
        // A failed backup must prevent a hardware write.
        let decoder = JSONDecoder();decoder.dateDecodingStrategy = .iso8601
        let verified = try decoder.decode(ProfileBackup.self,from:Data(contentsOf:url)).validatedProfile()
        guard verified == profile else { throw EditorError("Die Sicherung konnte nicht geprüft werden.") }
        return url
    }
    func read() throws -> ProfileSnapshot {
        let directory = try ProfileDirectory(device.readPage(1))
        let active = try directory.index(for:device.activeSelection())
        var profiles: [UInt8:G700Profile] = [:]
        for location in directory.locations {
            let profile = try G700Profile(device.readPage(location.page))
            _ = try backup(profile,at:location,directory:directory.bytes)
            profiles[location.page] = profile
        }
        return ProfileSnapshot(directory:directory,profiles:profiles,activeIndex:active)
    }
    private func write(_ profile: G700Profile, to page: UInt8, restoring selection: [UInt8], flashTouched: inout Bool) throws {
        // Two-stage RAM-to-flash transfer used by the previously verified setup.
        try device.select([0xff,0,0])
        let first = Array(profile.bytes.prefix(256)), second = Array(profile.bytes.suffix(256))
        try device.uploadRAM(first)
        guard try device.readRAM(256) == first else { throw EditorError("RAM-Prüfung fehlgeschlagen; Profil noch nicht gelöscht.") }
        flashTouched = true
        try device.erase(page)
        try device.copyRAM(to:page,offset:0)
        try device.uploadRAM(second)
        guard try device.readRAM(256) == second else { throw EditorError("RAM-Prüfung der zweiten Profilhälfte fehlgeschlagen.") }
        try device.copyRAM(to:page,offset:256)
        guard try G700Profile(device.readPage(page)) == profile else { throw EditorError("Gespeichertes Profil stimmt nicht mit den Änderungen überein.") }
        try device.select(selection)
        let directory = try ProfileDirectory(device.readPage(1))
        guard try directory.index(for:device.activeSelection()) == directory.index(for:selection) else { throw EditorError("Das aktive Profil konnte nicht wiederhergestellt werden.") }
    }
    func recover(_ record: ProfileBackup) throws {
        let profile = try record.validatedProfile()
        let directory = try ProfileDirectory(device.readPage(1))
        guard directory.bytes == Array(record.directory), directory.locations.contains(record.location) else {
            throw EditorError("Sicherung passt nicht zum aktuellen Profilverzeichnis.")
        }
        _ = try backup(profile,at:record.location,directory:directory.bytes)
        if let current = try? G700Profile(device.readPage(record.location.page)) {
            _ = try backup(current,at:record.location,directory:directory.bytes)
        }
        let currentSelection = try? device.activeSelection()
        let selection: [UInt8]
        if let currentSelection = currentSelection, (try? directory.index(for:currentSelection)) != nil { selection = currentSelection }
        else { selection = [0,UInt8(record.location.index),0] }
        var touched = false
        try write(profile,to:record.location.page,restoring:selection,flashTouched:&touched)
        log("Sicherung wiederhergestellt und vollständig geprüft.")
    }
    @discardableResult func save(_ edited: G700Profile, location: ProfileLocation, expected: G700Profile, directory expectedDirectory: [UInt8]) throws -> URL {
        try edited.validateForSave()
        let directory = try ProfileDirectory(device.readPage(1))
        guard directory.bytes == expectedDirectory, directory.locations.contains(location) else { throw EditorError("Die Profile wurden zwischenzeitlich geändert. Bitte neu einlesen.") }
        let active = try device.activeSelection();_ = try directory.index(for:active)
        let original = try G700Profile(device.readPage(location.page))
        guard original == expected else { throw EditorError("Dieses Mausprofil wurde zwischenzeitlich geändert. Bitte neu einlesen, bevor du speicherst.") }
        let url = try backup(original,at:location,directory:directory.bytes)
        guard original != edited else { log("Keine Änderungen – das Mausprofil bleibt unverändert.");return url }
        log("Speichere Profil \(location.index+1). Empfänger angeschlossen lassen und Maus wach halten …")
        var flashTouched = false
        do { try write(edited,to:location.page,restoring:active,flashTouched:&flashTouched) }
        catch {
            if !flashTouched {
                try device.select(active)
                throw EditorError("Nicht gespeichert; das Profil wurde nicht überschrieben. \(error.localizedDescription)")
            }
            log("Speichern fehlgeschlagen. Stelle die gerade angelegte Sicherung wieder her …")
            do { try write(original,to:location.page,restoring:active,flashTouched:&flashTouched);log("Vorheriges Profil vollständig wiederhergestellt.") }
            catch { throw EditorError("Wiederherstellung nicht bestätigt. Empfänger angeschlossen lassen. Sicherung: \(url.path). Fehler: \(error.localizedDescription)") }
            throw EditorError("Speichern fehlgeschlagen; die vorherige Belegung wurde wiederhergestellt.")
        }
        log("Profil gespeichert und vollständig zurückgelesen; Prüfsumme stimmt.")
        return url
    }
}
