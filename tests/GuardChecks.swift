import Foundation

@main struct GuardChecks {
    static func main() {
        setbuf(stdout,nil)
        do { try verify() } catch { print("FAILED",error);exit(1) }
    }
    static func verify() throws {
        let base=URL(fileURLWithPath:CommandLine.arguments[1])
        guard base.path.hasPrefix("/private/tmp/AgentPort-Guard.") else {throw Failure("fixture required")}
        let src=base.child("source"), dest=base.child("destination"), app=base.child("Mock.app")
        let file=base.child("sample.aport"), password="fixture-only"
        let noop:ProgressSink={_ in}
        func check(_ yes:@autoclosure () throws -> Bool,_ name:String) throws {
            guard try yes() else {throw Failure(name)};print("PASS",name)
        }
        func reject(_ name:String,_ expected:String,_ fn:() throws->Void) throws {
            do {try fn()} catch {
                guard error.localizedDescription.contains(expected) else {throw error}
                print("PASS",name);return
            }
            throw Failure(name)
        }
        // Synthetic marker files contain no credentials. Verify preservation only
        // by identity (inode) and POSIX permissions, never by opening the file.
        func make(_ url:URL,_ mode:Int=0o600) throws {
            try fm.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
            let h=try createFile(url);try h.close()
            try fm.setAttributes([.posixPermissions:mode],ofItemAtPath:url.path)
        }
        let ws="Documents/deepseek-harness/default-workspace"
        try make(src.child(".dsh/sessions/example"));try make(src.child(".codex/other"));try make(src.child(ws+"/project"))
        let inputs=discover(src),report=try pack(inputs,home:src,output:file,password:password,progress:noop)
        let plan=RestorePlan(home:dest,file:file,report:report,tag:timestamp())
        try mkdirPrivate(dest)
        let first=try plan.policy()
        try check(!first.needsConsent,"no consent needed for empty home")
        let marker=dest.child(".dsh/.credentials.yaml")
        try make(marker,0)
        let identity=try info(marker)!.st_ino
        let review=try plan.policy()
        try check(review.needsConsent && !review.lines.joined().contains(".credentials") && !review.lines.joined().contains(dest.path),"status-only review for unreadable marker")
        try reject("deny silent replacement","明确确认") { _=try plan.run(password:password,app:app,beforeCommit:{},progress:noop) }
        try reject("deny stale preview after local authorization appeared","变化") { _=try plan.run(password:password,reviewed:first,app:app,beforeCommit:{},progress:noop) }
        try reject("deny passing local authorization to imported code","不向迁入插件") { _=try plan.run(password:password,reviewed:review,keepLocal:true,app:app,beforeCommit:{},progress:noop) }
        try check(try info(marker)?.st_ino==identity && info(plan.work)==nil && info(plan.recovery)==nil,"denied review does not stage or write to original")
        try reject("recheck marker after user confirmation","变化") {
            _=try plan.run(password:password,reviewed:review,app:app,beforeCommit:{try make(dest.child(".dsh/.env.local"))},progress:noop)
        }
        let current=try plan.policy()
        try check(current != review && current.needsConsent,"detect additional local environment marker")
        try reject("reject incoming authorization at activation","回滚") {
            _=try plan.run(password:password,reviewed:current,app:app,beforeCommit:{try make(plan.work.child("0/.credentials.yaml"))},progress:noop)
        }
        try reject("reject incoming redirection of authorization","链接") {
            _=try plan.run(password:password,reviewed:current,app:app,beforeCommit:{
                try fm.createSymbolicLink(atPath:plan.work.child("0/.credentials.json").path,withDestinationPath:"sessions/example")
            },progress:noop)
        }
        try reject("roll back authorized swap on later failure","回滚") {
            _=try plan.run(password:password,reviewed:current,app:app,beforeCommit:{
                try moveNew(plan.work.child("1"),plan.work.child("intentional-fault"))
            },progress:noop)
        }
        try check(try info(marker)?.st_ino==identity && info(plan.recovery)==nil && info(plan.work)==nil,"original auth inode recovered, staging cleaned")
        guard let recovery=try plan.run(password:password,reviewed:plan.policy(),app:app,beforeCommit:{},progress:noop) else {throw Failure("missing recovery")}
        let old=recovery.child("0/.credentials.yaml")
        try check(try info(old)?.st_ino==identity && info(old)!.st_mode & 0o777 == 0 && info(recovery)!.st_mode & 0o777 == 0o700,"existing marker kept only in private original with unchanged permissions")
        try check(try info(marker)==nil && info(dest.child(".dsh/.env.local"))==nil && info(dest.child(".dsh/sessions/example")) != nil,"new environment does not receive target authorization")
        let next=RestorePlan(home:dest,file:file,report:report,tag:timestamp())
        let changed=try next.policy()
        var injected=false
        try reject("recheck later roots during swap and roll back","变化") {
            _=try next.run(password:password,reviewed:changed,app:app,beforeCommit:{},progress:{ event in
                if !injected && event.phase == .commit && event.fraction>0.96 {
                    injected=true;try make(dest.child(ws+"/.env"))
                }
            })
        }
        try check(try injected && info(dest.child(ws+"/.env")) != nil && info(dest.child(".dsh/sessions/example")) != nil,"new workspace marker survives rollback")
        let unsafe=base.child("Unsafe");try mkdirPrivate(unsafe)
        try fm.createSymbolicLink(at:unsafe.child(".dsh"),withDestinationURL:dest)
        try reject("deny linked root during preflight","链接") { _=try RestorePlan(home:unsafe,file:file,report:report,tag:timestamp()).policy() }
        let linked=base.child("Linked");try mkdirPrivate(linked);try mkdirPrivate(linked.child(".dsh"))
        try fm.createSymbolicLink(at:linked.child(".dsh/profiles"),withDestinationURL:dest)
        try reject("deny linked authorization parent","链接") { _=try RestorePlan(home:linked,file:file,report:report,tag:timestamp()).policy() }
        #if !GUARD_OLD_ENGINE
        let light=base.child("light.aport")
        let lightReport=try pack(inputs,home:src,output:light,password:password,flavor:.light,progress:noop)
        let blocked=RestorePlan(home:dest,file:light,report:lightReport,tag:timestamp())
        try reject("light archive cannot replace existing roots","轻量") { _=try blocked.inspect(app:app) }
        let clean=base.child("clean");try mkdirPrivate(clean)
        let empty=RestorePlan(home:clean,file:light,report:lightReport,tag:timestamp())
        try reject("light archive rechecks a newly occupied target at commit","轻量") {
            _=try empty.run(password:password,app:app,beforeCommit:{try make(clean.child(".codex/new"))},progress:noop)
        }
        try check(try info(clean.child(".codex/new")) != nil && info(clean.child(".dsh"))==nil,"no partial restore or replacement after light conflict")
        #endif
        print("ALL GUARD CHECKS PASSED")
    }
}
