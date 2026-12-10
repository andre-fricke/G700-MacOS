import Foundation
func page(_ content:[UInt8]) -> [UInt8] {
 var bytes=content;let crc=G700Profile.crc(Array(bytes.prefix(510)));bytes[510]=UInt8(crc>>8);bytes[511]=UInt8(crc&255);return bytes
}
final class Fake: ProfileDevice {
 var pages:[UInt8:[UInt8]];var ram:[UInt8]=[];var active:[UInt8]=[0,0,0];var erases=0;var failSecondCopy=false
 init(_ original:[UInt8],_ directory:[UInt8]) { pages=[1:directory,2:original] }
 func readPage(_ p:UInt8)throws->[UInt8] { pages[p]! }
 func activeSelection()throws->[UInt8] { active }
 func select(_ s:[UInt8])throws { active=s }
 func uploadRAM(_ b:[UInt8])throws { ram=b }
 func readRAM(_ count:Int)throws->[UInt8] { Array(ram.prefix(count)) }
 func erase(_ p:UInt8)throws { erases+=1;pages[p]=[UInt8](repeating:255,count:512) }
 func copyRAM(to p:UInt8,offset:Int)throws {
  if failSecondCopy && offset==256 { failSecondCopy=false;throw EditorError("Simulated transfer interruption") }
  pages[p]!.replaceSubrange(offset..<offset+256,with:ram)
 }
}
@main struct Tests {
 static func main()throws {
  var raw=(0..<512).map{UInt8($0%251)}
  for i in 0..<5 { raw[i*4]=i<3 ? [34,65,102][i]:0;raw[i*4+1]=raw[i*4] }
  raw[20]=0x82
  for i in 0..<13 {raw.replaceSubrange(35+i*3..<38+i*3,with:[0x81,UInt8(1 << (i%5)),0])}
  raw=page(raw);let original=try G700Profile(raw)
  precondition(original.dpi(0).x==800 && original.dpi(1).x==1525 && original.dpi(2).x==2400)
  var same=original
  for i in 0..<5 {try same.setDPI(i,x:original.dpi(i).x,y:original.dpi(i).y)}
  precondition(same==original)
  var edited=original;try edited.setDPI(0,x:1200,y:1600);try edited.setBinding(5,[0x82,3,58])
  try edited.validateForSave();let allowed=Set([0,1,50,51,52,510,511])
  for i in 0..<512 where !allowed.contains(i) {precondition(edited.bytes[i]==raw[i])}
  let decoded=try G700Profile(edited.bytes);precondition(decoded==edited)
  for n in 1...16 { let a=FunctionChoice.describe(FunctionChoice.mouse(n));precondition(a.function==2 && a.detail==n-1) }
  precondition(KeyChoice.all.first(where:{$0.title=="F24"})!.usage==115)
  var dir=[UInt8](repeating:255,count:512);dir[0]=2;dir[1]=0;dir[2]=1;dir=page(dir)
  let fake=Fake(raw,dir),root=FileManager.default.temporaryDirectory.appendingPathComponent("g700-editor-tests-\(UUID().uuidString)")
  defer {try? FileManager.default.removeItem(at:root)}
  let store=ProfileStore(device:fake,backupDirectory:root);let snapshot=try store.read();let location=snapshot.directory.locations[0]
  _=try store.save(edited,location:location,expected:original,directory:dir)
  precondition(fake.pages[2]==edited.bytes && fake.active==[0,0,0])
  fake.failSecondCopy=true
  do {_=try store.save(original,location:location,expected:edited,directory:dir);fatalError("Failure not raised")}catch{}
  precondition(fake.pages[2]==edited.bytes && fake.active==[0,0,0])
  let count=fake.erases
  do {_=try store.save(original,location:location,expected:original,directory:dir);fatalError("Stale profile accepted")}catch{}
  precondition(fake.erases==count)
  let backup=ProfileBackup(location:location,directory:dir,profile:original)
  fake.pages[2]=[UInt8](repeating:0,count:512);fake.active=[255,0,0]
  try store.recover(backup)
  precondition(fake.pages[2]==raw && fake.active==[0,0,0])
  print("PASS: DPI conversion, unchanged raw values, all reserved bytes preserved, 16 mouse buttons, F24, backup/readback, interrupted-save rollback, stale-data rejection and damaged-profile recovery. No hardware commands sent.")
 }
}
