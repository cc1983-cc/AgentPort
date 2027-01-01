import Foundation

@main
enum PortableChecks {
    static func main() throws {
        let root = URL(fileURLWithPath:CommandLine.arguments[1], isDirectory:true)
        let home = root.child("home"), kit = root.child("kit"), app = kit.child("AgentPort.app")
        let exec = app.child("Contents/MacOS/AgentPort"), packed = kit.child("0-测试.aport")
        let output = root.child("样本.zip"), bad = root.child("bad.ZIP")
        func check(_ test: @autoclosure () throws -> Bool, _ note: String) throws {
            guard try test() else { throw Failure("FAIL: " + note) }
            print("PASS " + note)
        }
        func rejected(_ note: String, _ body: () throws -> Void) throws {
            do { try body() } catch { print("PASS " + note); return }
            throw Failure("FAIL: " + note)
        }
        func empty() throws -> Bool { try fm.contentsOfDirectory(atPath:home.path).isEmpty }
        func save(_ data: Data, _ url: URL) throws {
            let handle = try createFile(url); try handle.write(contentsOf:data); try handle.close()
        }
        try mkdirPrivate(kit); try mkdirPrivate(app); try mkdirPrivate(app.child("Contents"))
        try mkdirPrivate(app.child("Contents/MacOS"))
        let appData = Data("APP_MARKER_DO_NOT_LOAD".utf8)
        try save(appData,exec); try save(Data("说明".utf8),kit.child("使用说明.txt"))
        let payload = Data("APORT001SYNTHETIC".utf8) + Data(repeating:0xb2,count:2200000)
        try save(payload,packed)
        let original = try OpenedPack(packed,home:home,progress:{_ in})
        original.close()
        try check(original.file == packed && (try Data(contentsOf:packed)) == payload,"raw pass-through")
        var progress = [Double]()
        try zipKit(kit,output:output) { event in guard event.phase == .copy else { throw Failure("phase") }; progress.append(event.fraction) }
        try check(progress.first == 0 && progress.last == 1 && progress.sorted() == progress,"writer progress")
        let zip = try Data(contentsOf:output)
        try rejected("existing file protected") { try zipKit(kit,output:output){_ in} }
        try check(try Data(contentsOf:output) == zip,"original ZIP unchanged")
        progress = []
        let opened = try OpenedPack(output,home:home) { event in guard event.phase == .extract else { throw Failure("phase") }; progress.append(event.fraction) }
        let staging = opened.file.deletingLastPathComponent()
        try check(progress.first == 0 && progress.last == 1 && progress.sorted() == progress,"reader progress")
        try check(try Data(contentsOf:opened.file) == payload && fm.contentsOfDirectory(atPath:staging.path) == ["payload.aport"],"only payload extracted")
        try check(try info(staging)!.st_mode & 0o777 == 0o700 && info(opened.file)!.st_mode & 0o777 == 0o600,"private staging")
        opened.close(); opened.close()
        try check(try empty(),"explicit cleanup idempotent")
        _ = try OpenedPack(output,home:home,progress:{_ in})
        try check(try empty(),"automatic cleanup")
        func tampered(_ data: Data, _ note: String) throws {
            try save(data,bad)
            try rejected(note) { _ = try OpenedPack(bad,home:home,progress:{_ in}) }
            try fm.removeItem(at:bad)
            guard try empty() else { throw Failure("temporary directory leak") }
        }
        let dataRange = zip.range(of:Data("APORT001".utf8))!, appRange = zip.range(of:appData)!
        var changed = zip; changed[dataRange.lowerBound] ^= 1
        try tampered(changed,"payload CRC")
        changed = zip; changed[appRange.lowerBound] ^= 1
        try tampered(changed,"app CRC without extracting the app")
        changed = zip; changed[zip.count-1] ^= 1
        try tampered(changed,"invalid end record")
        changed = zip; changed[zip.range(of:Data([80,75,1,2]))!.upperBound+2] ^= 1
        try tampered(changed,"central/local inconsistency")
        changed = zip; changed[8] = 8
        try tampered(changed,"unsupported compression method")
        changed = zip; changed.replaceSubrange(30..<38,with:Data("../other".utf8))
        try tampered(changed,"path traversal")
        try tampered(zip.prefix(dataRange.lowerBound + payload.count) + zip,"duplicate payload")
        try tampered(zip.dropLast(10),"truncated trailer")
        try tampered(zip.prefix(128),"out-of-bounds payload")
        try tampered(zip + Data([1]),"trailing garbage")
        try rejected("cancel import") { _ = try OpenedPack(output,home:home) { if $0.fraction > 0 { throw Failure("cancel") } } }
        try rejected("cancel export") { try zipKit(kit,output:bad) { if $0.fraction > 0 { throw Failure("cancel") } } }
        try check(try empty() && info(bad) == nil,"no partial output")
        try fm.createSymbolicLink(at:app.child("link"),withDestinationURL:packed)
        try rejected("symlinks rejected") { try zipKit(kit,output:bad){_ in} }
        try check(try Data(contentsOf:packed) == payload,"input unchanged")
    }
}
