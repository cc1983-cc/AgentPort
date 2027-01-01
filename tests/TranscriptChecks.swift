import Foundation

@main struct TranscriptChecks {
    static func main() throws {
        setbuf(stdout,nil)
        let root=URL(fileURLWithPath:CommandLine.arguments[1]),fm=FileManager.default
        guard root.path.hasPrefix("/private/tmp/AgentPort-Chat."),fm.currentDirectoryPath==root.path else {exit(2)}
        func check(_ condition:Bool,_ label:String) {
            if !condition {print("FAILED",label);exit(1)};print("PASS",label)
        }
        func file(_ path:String,_ data:Data) throws -> URL {
            let url=root.appendingPathComponent(path)
            try fm.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
            try data.write(to:url,options:.withoutOverwriting);return url
        }
        func log(_ path:String,_ records:[String]) throws -> URL {try file(path,Data(records.joined(separator:"\n").utf8))}
        let image=String(repeating:"b",count:64), object=String(repeating:"d",count:64), extra=String(repeating:"f",count:64)
        let dsh=try log("dsh/session.v4.jsonl",[
            #"{"version":4,"id":"test"}"#,
            #"{"type":"session/title","data":{"title":"Earlier"}}"#,
            #"{"type":"user/message","time":1700000000000,"data":{"role":"user","source":{"kind":"user"},"content":[{"type":"text","text":"找回提示词"},{"type":"image","attachment":{"attachmentId":"sha256:\#(image)"}},{"type":"file","attachment":{"attachmentId":"sha256:\#(object)"}}]}}"#,
            #"{"type":"user/message","data":{"role":"user","source":{"kind":"notice"},"content":[{"type":"text","text":"OMIT"}]}}"#,
            #"{"type":"assistant/attempt","data":{"stream":[{"type":"text","text":"OMIT"}]}}"#,
            #"{"type":"tool/result","data":{"message":{"role":"assistant","content":"OMIT"}}}"#,
            #"{"type":"assistant/message","time":1700000900000,"data":{"message":{"role":"assistant","source":{"kind":"model","replayState":"OMIT"},"content":[{"type":"reasoning","text":"OMIT"},{"type":"text","text":"答复"},{"type":"tool-call","arguments":"OMIT"}]}}}"#,
            #"{"type":"session/title","data":{"title":"会话标题"}}"#
        ])
        let dir=dsh.deletingLastPathComponent()
        _=try log("dsh/session.v3.jsonl",[#"{"role":"user","content":"OMIT"}"#])
        _=try log("dsh/session.v04.jsonl",[#"{"role":"user","content":"OMIT"}"#])
        let a=Transcript.read(dir)!
        check(a.title=="会话标题" && a.messages.map(\.role)==["user","assistant"] && a.warning==nil,"DSH latest canonical generation, title and roles")
        check(a.messages[0].text.contains("找回提示词") && a.messages[1].text=="答复" && !a.messages.contains(where:{$0.text.contains("OMIT")}),"DSH visible text only; no injected context, reasoning or tool messages")
        check(a.attachments==[image,object] && a.dates.contains("–"),"Explicit sha256 attachment IDs and event timestamps")
        let text=try log("links.jsonl",[#"{"role":"user","content":"\#(image) /x/attachments/v1/file-objects/dd/\#(object) /attachments/v1/objects/ff/\#(extra) /attachments/v1/objects/11/\#(image)"}"#])
        check(Transcript.read(text)?.attachments==[object,extra],"Object paths require matching digest directories, bare hashes ignored")
        let codex=try log("rollout.jsonl",[
            #"{"type":"event_msg","payload":{"type":"user_message","message":"重复"}}"#,
            #"{"type":"response_item","timestamp":"2026-01-01T00:30:00.100Z","payload":{"type":"message","role":"user","content":[{"type":"input_text","text":"编写文案"}]}}"#,
            #"{"type":"response_item","payload":{"type":"reasoning","role":"assistant","content":"OMIT"}}"#,
            #"{"type":"response_item","payload":{"type":"message","role":"assistant","content":[{"type":"output_text","text":"已完成"}]}}"#])
        let b=Transcript.read(codex)!
        check(b.messages.map(\.text)==["编写文案","已完成"] && !b.dates.isEmpty && b.warning==nil,"Codex response messages, ISO date and no duplicate event mirror")
        let ev=try log("event.jsonl",[#"{"type":"event_msg","payload":{"type":"agent_message","message":"legacy"}}"#])
        check(Transcript.read(ev)?.messages.first?.text=="legacy","Codex event-only conversations")
        let claude=try log("claude.jsonl",[
            #"{"type":"user","message":{"role":"user","content":"hi"}}"#,
            #"{"type":"user","message":{"role":"user","content":[{"type":"tool_result","content":"OMIT"}]}}"#,
            #"{"type":"assistant","message":{"role":"assistant","content":[{"type":"thinking","thinking":"OMIT"},{"type":"text","text":"answer"}]}}"#,
            #"{"type":"custom-title","customTitle":"人工命名"}"#])
        let c=Transcript.read(claude)!
        check(c.messages.map(\.text)==["hi","answer"] && c.title=="人工命名","Claude messages and custom title without internal blocks")
        let hidden=try log("secret.jsonl",[#"{"role":"user","content":"API_KEY=EXAMPLE_ONLY_123"}"#,#"{"role":"assistant","channel":"analysis","content":"OMIT"}"#,"{"])
        let d=Transcript.read(hidden)!
        check(d.messages.count==1 && !d.messages[0].text.contains("EXAMPLE_ONLY") && d.warning != nil,"Credential-pattern masking, analysis excluded, malformed record noted")
        let frame1=Data(base64Encoded:"KLUv/SR53QIAYkUSGJCpOahVtYmNpWXDH0mIffdCNJSRuSCcC8XuYH2jDiagaCZ8Zj1cBWdFV5SIbQsqGE6WkdJmk5aPMyoWm0/AzJ/Aeho+XyHURwUAqlFQoXxAZGc4C4R6Ak/rYek=")!
        let frame2=Data(base64Encoded:"KLUv/SR2rQIA8sQQF6BFHWD/O5csICs2pEgC6n/om2Hir/URwe4Wa4WM5gnoGrA1eML8xGcyfJwk5WVe5vshH+NxqqgMz7siqmczLoB7BQUAKgJ6wgDh4kd1SouYTyd2qv4=")!
        let z=try file("dsh/session.v10.jsonl.zstd",frame1+frame2)
        let e=Transcript.read(dir)!
        check(e.messages.map(\.text)==["zstd sample","zstd answer"] && e.warning != nil,"Zstandard concatenated checksummed frames, v10 above v4 with future-format notice")
        check(Transcript.read(z)?.warning==nil,"Standalone compressed JSONL")
        var corrupt=frame2;corrupt[corrupt.count-1] ^= 1
        let bad=try file("bad.jsonl.zstd",frame1+corrupt), torn=try file("torn.jsonl.zstd",frame1+frame2.dropLast(8))
        check(Transcript.read(bad)?.warning != nil && Transcript.read(torn)?.warning != nil,"Corrupt and truncated compressed streams report unavailable remainder")
        let long=try log("long.jsonl",[String(repeating:"x",count:9<<20),#"{"role":"user","content":"继续可见"}"#])
        let f=Transcript.read(long)!
        check(f.warning != nil && f.messages.first?.text=="继续可见","Oversize rows skipped without hiding following records")
        let alias=root.appendingPathComponent("alias.jsonl")
        try fm.createSymbolicLink(at:alias,withDestinationURL:claude)
        check(Transcript.read(alias)==nil,"Terminal link rejected")
        let linkedDir=root.appendingPathComponent("linked")
        try fm.createSymbolicLink(at:linkedDir,withDestinationURL:dir)
        check(Transcript.read(linkedDir.appendingPathComponent("session.v4.jsonl"))==nil,"Parent directory link rejected")
        print("ALL TRANSCRIPT CHECKS PASSED")
    }
}
