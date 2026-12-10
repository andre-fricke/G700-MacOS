import Foundation
import IOKit.hid

final class HIDConnection: ProfileDevice {
    private var device: IOHIDDevice!
    private var incoming: [[UInt8]] = []
    private let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity:64)
    deinit { buffer.deallocate() }
    func withReceiver<T>(_ operation: (HIDConnection) throws -> T) throws -> T {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault,IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(manager,[kIOHIDVendorIDKey:1133,kIOHIDProductIDKey:50481] as CFDictionary)
        let candidates = (IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> ?? []).filter {
            (IOHIDDeviceGetProperty($0,kIOHIDPrimaryUsageKey as CFString) as? NSNumber)?.intValue == 6 &&
            ((IOHIDDeviceGetProperty($0,kIOHIDMaxOutputReportSizeKey as CFString) as? NSNumber)?.intValue ?? 0) >= 20
        }
        guard candidates.count == 1, let found = candidates.first else {
            throw EditorError(candidates.isEmpty ? "G700-Empfänger nicht direkt am Mac gefunden. Den Logitech-G700-USB-Empfänger direkt am Mac anschließen." : "Mehrere G700-Empfänger erkannt. Bitte nur den gewünschten Empfänger anschließen.")
        }
        device = found
        let result = IOHIDDeviceOpen(device,IOOptionBits(kIOHIDOptionsTypeNone))
        guard result == kIOReturnSuccess else {
            if UInt32(bitPattern:result) == 0xe00002c5 {
                throw EditorError("Empfänger wird von einer anderen App belegt. In Karabiner-Elements → Devices beim USB Receiver (Keyboard) vorübergehend Modify events ausschalten. Nach dem Bearbeiten wieder einschalten.")
            }
            throw EditorError(String(format:"Empfängerzugriff fehlgeschlagen (0x%08x). Input Monitoring für G700 Mac erlauben und App neu öffnen.",result))
        }
        IOHIDDeviceRegisterInputReportCallback(device,buffer,64,{ context,_,_,_,reportID,report,length in
            guard let context = context, reportID == 0x10 || reportID == 0x11 else { return }
            let connection = Unmanaged<HIDConnection>.fromOpaque(context).takeUnretainedValue()
            var bytes = Array(UnsafeBufferPointer(start:report,count:length))
            if bytes.first != UInt8(reportID) { bytes.insert(UInt8(reportID),at:0) }
            if bytes.count >= 7 && bytes[1] == 1 { connection.incoming.append(bytes) }
        },Unmanaged.passUnretained(self).toOpaque())
        IOHIDDeviceScheduleWithRunLoop(device,CFRunLoopGetCurrent(),CFRunLoopMode.defaultMode.rawValue)
        defer {
            IOHIDDeviceUnscheduleFromRunLoop(device,CFRunLoopGetCurrent(),CFRunLoopMode.defaultMode.rawValue)
            IOHIDDeviceClose(device,IOOptionBits(kIOHIDOptionsTypeNone))
            device = nil
            withExtendedLifetime(manager) {}
        }
        // Retry only this read, so a recently awakened mouse can answer.
        var response: [UInt8]?
        for _ in 0..<3 {
            if let reply = try? transaction(0x81,0x0f) { response = reply;break }
        }
        guard response != nil else { throw EditorError("Die G700 antwortet nicht. Maus bewegen, während du auf Einlesen klickst, und noch einige Sekunden weiterbewegen.") }
        return try operation(self)
    }
    private func send(_ packet: [UInt8]) throws {
        incoming.removeAll()
        let result = IOHIDDeviceSetReport(device,kIOHIDReportTypeOutput,CFIndex(packet[0]),packet,packet.count)
        guard result == kIOReturnSuccess else { throw EditorError(String(format:"USB-Übertragung fehlgeschlagen (0x%08x).",result)) }
    }
    private func wait(for match: ([UInt8]) -> Bool, timeout: TimeInterval) throws -> [UInt8] {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            RunLoop.current.run(until:Date().addingTimeInterval(0.005))
            if let reply = incoming.first(where:match) { return reply }
        }
        throw EditorError("Keine Antwort der Maus. Empfänger angeschlossen lassen und Maus bewegen, dann erneut versuchen.")
    }
    private func transaction(_ command: UInt8, _ register: UInt8, _ parameters: [UInt8] = []) throws -> [UInt8] {
        let allowed = (command == 0x81 && register == 0x0f) || (command == 0x83 && register == 0xa2) ||
            (command == 0x80 && [UInt8(0x0f),0xa1].contains(register)) || (command == 0x82 && register == 0xa0)
        guard allowed else { throw EditorError("Nicht erlaubter Gerätebefehl.") }
        var packet = [UInt8](repeating:0,count:command == 0x82 ? 20 : 7)
        packet[0] = command == 0x82 ? 0x11 : 0x10;packet[1] = 1;packet[2] = command;packet[3] = register
        for (i,p) in parameters.prefix(packet.count-4).enumerated() { packet[i+4] = p }
        try send(packet)
        let reply = try wait(for:{ bytes in
            (bytes[2] == command && bytes[3] == register) ||
            (bytes[2] == 0x8f && bytes[3] == command && bytes[4] == register)
        },timeout:command == 0x82 ? 3 : 1.5)
        guard reply[2] == command else { throw EditorError(String(format:"Die G700 hat den Befehl abgelehnt (HID++ 0x%02x).",reply[5])) }
        return reply
    }
    func activeSelection() throws -> [UInt8] { Array(try transaction(0x81,0x0f)[4...6]) }
    func select(_ selection: [UInt8]) throws {
        guard selection.count == 3 else { throw EditorError("Ungültige Profilauswahl.") }
        _ = try transaction(0x80,0x0f,selection)
    }
    private func memory(_ page: UInt8, count: Int) throws -> [UInt8] {
        guard page <= 31, count > 0, count <= 512, count % 16 == 0 else { throw EditorError("Ungültiger Speicherbereich.") }
        var result: [UInt8] = []
        for offset in stride(from:0,to:count,by:16) {
            let reply = try transaction(0x83,0xa2,[page,UInt8(offset/2),0])
            guard reply.count >= 20 else { throw EditorError("Unvollständige Profilantwort.") }
            result += reply[4..<20]
        }
        return result
    }
    func readPage(_ page: UInt8) throws -> [UInt8] { try memory(page,count:512) }
    func readRAM(_ count: Int) throws -> [UInt8] { try memory(0,count:count) }
    func uploadRAM(_ bytes: [UInt8]) throws {
        guard bytes.count == 256 else { throw EditorError("Ungültiger RAM-Block.") }
        _ = try transaction(0x80,0xa1,[1,0,0])
        var offset = 0;var chunk: UInt8 = 0
        while offset < bytes.count {
            var packet: [UInt8] = [0x11,1,offset == 0 ? 0x92 : 0x93,chunk]
            if offset == 0 { packet += [1,0,0,0,0,1,0,0,0] }
            let count = min(20-packet.count,bytes.count-offset)
            packet += bytes[offset..<offset+count];packet += [UInt8](repeating:0,count:20-packet.count)
            try send(packet)
            _ = try wait(for:{$0.count >= 5 && $0[2] == 0x50 && $0[4] == chunk},timeout:1.5)
            offset += count;chunk &+= 1
        }
    }
    func erase(_ page: UInt8) throws {
        guard (2...31).contains(page) else { throw EditorError("Profilverzeichnis und Firmware dürfen nicht überschrieben werden.") }
        _ = try transaction(0x82,0xa0,[2,0,0,0,0,0,page,0,0,0,0,0])
    }
    func copyRAM(to page: UInt8, offset: Int) throws {
        guard (2...31).contains(page), [0,256].contains(offset) else { throw EditorError("Ungültiges Profilziel.") }
        _ = try transaction(0x82,0xa0,[3,0,0,0,0,0,page,UInt8(offset/2),0,0,1,0])
    }
}
