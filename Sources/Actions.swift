import Foundation

struct KeyChoice {
    let title: String
    let usage: UInt8
    static let all: [KeyChoice] = {
        var result = (1...24).map { KeyChoice(title:"F\($0)",usage:UInt8($0 <= 12 ? 57+$0 : 91+$0)) }
        result += (0..<26).map { KeyChoice(title:String(UnicodeScalar(65+$0)!),usage:UInt8(4+$0)) }
        result += (1...9).map { KeyChoice(title:String($0),usage:UInt8(29+$0)) }
        result += [KeyChoice(title:"0",usage:39)]
        let named: [(String,UInt8)] = [("Enter",40),("Escape",41),("Backspace",42),("Tab",43),("Leertaste",44),("Minus",45),("Plus / Gleich",46),("Komma",54),("Punkt",55),("Caps Lock",57),("Insert",73),("Home",74),("Page Up",75),("Delete",76),("End",77),("Page Down",78),("Pfeil rechts",79),("Pfeil links",80),("Pfeil unten",81),("Pfeil oben",82)]
        result += named.map { KeyChoice(title:$0.0,usage:$0.1) }
        return result
    }()
}
struct FunctionChoice {
    enum Detail { case none,key,mouse }
    let title: String
    let detail: Detail
    let raw: [UInt8]?
    static let all: [FunctionChoice] = {
        var result: [FunctionChoice] = [
            .init(title:"Unverändert",detail:.none,raw:nil),
            .init(title:"Taste / Tastenkombi",detail:.key,raw:nil),
            .init(title:"Maustaste",detail:.mouse,raw:nil)
        ]
        let specials: [(String,UInt8)] = [("DPI wechseln",5),("DPI erhöhen",4),("DPI verringern",8),("Batteriestand",3),("Scroll links",1),("Scroll rechts",2),("Profil wechseln",0x11),("Profil vor",0x10),("Profil zurück",0x20)]
        result += specials.map { .init(title:$0.0,detail:.none,raw:[0x83,$0.1,0]) }
        let media: [(String,UInt16)] = [("Wiedergabe / Pause",0xcd),("Nächster Titel",0xb5),("Vorheriger Titel",0xb6),("Lauter",0xe9),("Leiser",0xea),("Stumm",0xe2)]
        result += media.map { .init(title:$0.0,detail:.none,raw:[0x84,UInt8($0.1 >> 8),UInt8($0.1 & 255)]) }
        result.append(.init(title:"Deaktiviert",detail:.none,raw:[0x8f,0,0]))
        return result
    }()
    static func mouse(_ number: Int) -> [UInt8] {
        let bits = UInt16(1) << (number-1)
        return [0x81,UInt8(bits & 255),UInt8(bits >> 8)]
    }
    static func describe(_ raw: [UInt8]) -> (function: Int,detail: Int,modifiers: UInt8) {
        if let index = all.firstIndex(where:{$0.raw == raw}) { return (index,0,0) }
        if raw[0] == 0x82, raw[1] & 0xf0 == 0, let index = KeyChoice.all.firstIndex(where:{$0.usage == raw[2]}) { return (1,index,raw[1]) }
        if raw[0] == 0x81, let number = (1...16).first(where:{mouse($0) == raw}) { return (2,number-1,0) }
        return (0,0,0)
    }
}
