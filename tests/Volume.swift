import Foundation
import CryptoKit

@main struct VolumeTests {
    static func main() throws {
        setbuf(stdout,nil)
        let root=URL(fileURLWithPath:fm.currentDirectoryPath)
        guard root.path.hasPrefix("/private/tmp/AgentPort-Volume."),ProcessInfo.processInfo.environment["HOME"]==root.child("home").path else {throw Failure("fixture only")}
        let source=root.child("source"), dest=root.child("destination"), password="测试 é🪴 123 ", folder="Documents/deepseek-harness/default-workspace/混合 # 100%/"
        let app=root.child("AgentPort.app")
        let noop:ProgressSink={_ in}
        let deep=".dsh/"+String(repeating:String(repeating:"z",count:150)+"/",count:6)+"proof.txt"
        #if WRITE_OLD
        try mkdirPrivate(app);try mkdirPrivate(dest)
        try fm.createDirectory(at:source.child(folder),withIntermediateDirectories:true)
        try fm.createDirectory(at:source.child(".dsh/sessions/01/demo"),withIntermediateDirectories:true)
        try Data(#"{"type":"user/message","data":{"role":"user","content":[{"type":"text","text":"样例"}]}}"#.utf8).write(to:source.child(".dsh/sessions/01/demo/session.v4.jsonl"))
        try fm.createSymbolicLink(atPath:source.child(".dsh/link").path,withDestinationPath:"sessions/01/demo")
        try fm.createDirectory(at:source.child(deep).deletingLastPathComponent(),withIntermediateDirectories:true)
        try Data("deep".utf8).write(to:source.child(deep))
        #if MIXED
        try mkdirPrivate(source.child(".workbuddy"))
        try Data("sample".utf8).write(to:source.child(".workbuddy/settings.json"))
        #endif
        for i in 0..<12000 {try autoreleasepool{try Data("row \(i)".utf8).write(to:source.child(folder+"记录\(i).txt"))}}
        let big=try createFile(source.child(folder+"data.bin"))
        var block=Data(count:1<<20);block.withUnsafeMutableBytes{arc4random_buf($0.baseAddress!,$0.count)}
        for _ in 0..<2070 {try big.write(contentsOf:block)};try big.close()
        let (zip,report)=try makeDelivery(discover(source),home:source,parent:root,app:app,password:password,flavor:.environment,progress:noop)
        guard let length=try info(zip)?.st_size,length>Int64(Int32.max) else {throw Failure("small zip")}
        print("PASS legacy writer",length,report.stats)
        #else
        let first=try BackupItem.scan(root).first!
        let expected=try readDelivery(first.file,home:dest,password:password.decomposedStringWithCanonicalMapping,progress:noop)
        guard expected.overview.totals==nil,expected.stats.files>=12003 else {throw Failure("not legacy")}
        print("PASS full authentication of old ZIP and Unicode password",first.bytes)
        let legacyPath=dest.child(".AgentPort-merge-"+UUID().uuidString).child(UUID().uuidString).child("0").child(String(deep.dropFirst(5)))
        guard legacyPath.path.utf8.count>=Int(PATH_MAX) else {throw Failure("fixture path too short")}
        let lab=try MergeLab(home:dest);defer{lab.close()}
        try lab.add(file:first.file,password:password,progress:noop)
        let plan=try lab.analyze(progress:noop)
        guard plan.rows.contains(where:{$0.category=="会话"}),plan.rows.count>=12002 else {throw Failure("analysis")}
        print("PASS old ZIP extracted and compared",plan.rows.count)
        lab.close()
        _=try RestorePlan(home:dest,file:first.file,report:expected,tag:timestamp()).run(password:password,app:app,beforeCommit:{},progress:noop)
        guard fm.contentsEqual(atPath:source.child(folder+"data.bin").path,andPath:dest.child(folder+"data.bin").path),try String(contentsOf:dest.child(folder+"记录11999.txt"),encoding:.utf8)=="row 11999" else {throw Failure("restore")}
        print("PASS old ZIP restored 2+ GiB byte-for-byte and last tiny file")
        guard try String(contentsOf:dest.child(deep),encoding:.utf8)=="deep" else {throw Failure("long path")}
        print("PASS deep file: previous temporary path",legacyPath.path.utf8.count,"bytes; restored",dest.child(deep).path.utf8.count,"bytes")
        #endif
    }
}
