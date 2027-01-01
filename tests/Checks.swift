import Foundation

@main struct Checks {
    static func main() {
        setbuf(stdout,nil)
        do { try verify() } catch { print("FAILED",error); exit(1) }
    }
    static func verify() throws {
        guard CommandLine.arguments.count == 3 else { throw Failure("请运行 bash tests/run.sh") }
        let base = URL(fileURLWithPath:CommandLine.arguments[2]).child("AgentPort-Fixture-" + UUID().uuidString)
        try mkdirPrivate(base)
        defer { try? fm.removeItem(at: base) }
        let src = base.child("Alice"), dest = base.child("Bob"), out = base.child("USB")
        let app = URL(fileURLWithPath:CommandLine.arguments[1])
        for u in [src,dest,out] { try mkdirPrivate(u) }
        let pass = "样例迁移🪴2027", noop: ProgressSink = { _ in }
        var events = [TransferUpdate]()
        let track: ProgressSink = {
            if events.last?.phase != $0.phase { print("PHASE",$0.phase, $0.stats) }
            events.append($0)
        }
        func set(_ root: URL, _ path: String, _ data: Data) throws {
            let u = root.child(path)
            try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: u)
        }
        func expect(_ truth: @autoclosure () throws -> Bool, _ label: String) throws {
            guard try truth() else { throw Failure(label) }
            print("PASS",label)
        }
        func reject(_ label: String, _ reason: String = "", _ f: () throws -> Void) throws {
            do { try f() } catch {
                guard reason.isEmpty || error.localizedDescription.contains(reason) else { throw error }
                print("PASS",label); return
            }
            throw Failure("未拒绝："+label)
        }
        func trace(_ name: String, _ phases: [TransferUpdate.Phase]) throws {
            let values = events.map(\.fraction)
            for (a,b) in Swift.zip(values,values.dropFirst()) where a>b {print("BACKTRACK",a,b)}
            try expect(values.last == 1 && values.dropLast().allSatisfy { $0 >= 0 && $0 < 1 } && values == values.sorted(), name + "进度单调且仅完成时到 100%")
            try expect(phases.allSatisfy { stage in events.contains { $0.phase == stage } }, name + "阶段完整")
            print(name,events.count,"events",Set(events.map(\.percent)).count,"distinct percentages")
            events = []
        }
        let bytes = Data((0..<2300000).map { _ in UInt8.random(in: 0...255) }) + Data(repeating: 7, count: 32_000_000)
        let small = Data("中文任务 #1".utf8)
        try set(src,".dsh/sessions/中文 # 100%.json",small)
        try set(src,".dsh/profiles/desktop/node_modules/module/exec",small)
        try set(src,".dsh/.credentials.yaml",small)
        let exe = ".dsh/profiles/desktop/node_modules/module/exec"
        try fm.setAttributes([.posixPermissions:0o755],ofItemAtPath:src.child(exe).path)
        try fm.createSymbolicLink(atPath: src.child(".dsh/sessions/link").path, withDestinationPath: "../profiles/desktop/node_modules/module/exec")
        try fm.createSymbolicLink(atPath: src.child(".dsh/outside").path, withDestinationPath: "../../outside")
        try fm.createSymbolicLink(atPath: src.child(".dsh/indirect").path, withDestinationPath: "sessions/../outside")
        try set(src,".workbuddy/tasks/000.db",bytes)
        try set(src,support+"DoubaoWork/Default/IndexedDB/data",small)
        try set(src,".codex/skills/empty",Data())
        for i in 0..<512 { try set(src,".codex/sessions/\(i).jsonl",small) }
        try set(src,"Library/Preferences/com.openai.codex.plist", small)
        try set(src,"extra/data",small)
        try set(dest,".dsh/old",small)
        func install(_ user:URL,_ name:String,_ v:String,_ b:String) throws {
            let data = try PropertyListSerialization.data(fromPropertyList:["CFBundleShortVersionString":v,"CFBundleVersion":b],format:.binary,options:0)
            try set(user,"Applications/"+name+".app/Contents/Info.plist",data)
        }
        try install(src,"DeepSeek Harness","0.4.0-rc.2","118")
        try install(dest,"DeepSeek Harness","0.4.0-rc.3","124")
        try install(src,"WorkBuddy","2.4.7","228")
        try install(dest,"WorkBuddy","2.4.7","230")
        try install(src.child("MockSystem"),"豆包工作","1.6.0","79")
        try install(src,"Codex","26.110.12345","549")
        try install(dest,"Codex","26.110.12345","549")
        try install(src,"Cursor","3.5","44")
        let reader = ClientProbe(home:src)
        try expect(reader.snapshot(["WorkBuddy","Documents/Codex","Documents/deepseek-harness/default-workspace"]).count == 3,"仅选工作区也关联对应客户端")
        try set(src,".local/lib/node_modules/@google/gemini-cli/package.json",Data(#"{"name":"@google/gemini-cli","version":"2.13.0"}"#.utf8))
        try expect(reader.snapshot([".gemini"])["gemini"]?.text == "CLI 2.13.0","只读 npm 元数据获取 CLI 版本")
        let inputs = discover(src) + [Source(id:"extra:custom",url:src.child("extra"))]
        try expect(inputs.count == 6,"四款工具、偏好文件和扩展目录识别")
        try reject("密码太短") { _ = try makeKit(inputs,home:src,parent:out,app:app,password:"123",progress:noop) }
        try reject("递归输出") { try checkSources(inputs, output:src.child(".dsh")) }
        let (kit, report) = try makeKit(inputs,home:src,parent:out,app:app,password:pass,progress:track)
        let recorded = report.overview.clients ?? [:]
        try expect(recorded.count == 4 && recorded["cursor"] == nil && recorded["doubao"]?.version == "1.6.0","只收录所选客户端、去重并识别中文应用名")
        try expect(recorded["dsh"]?.text == "0.4.0-rc.2 (118)","保留预发布版本和构建号")
        let rows = ClientProbe(home:dest).compare(report.overview)
        try expect(rows.map(\.status) == [.changed,.build,.unknown,.same],"区分主版本变化、构建号变化、未安装及版本一致")
        try expect(rows.risk?.contains("可能不兼容") == true && reader.compare(report.overview).risk == nil,"不同版本显示风险，相同版本无误报")
        try reject("拒绝与备份范围无关的客户端版本") { try Overview(ids:[".dsh"],date:Date(),origin:"",clients:recorded).validate() }
        try reject("拒绝含控制字符的客户端版本") { try Overview(ids:[".dsh"],date:Date(),origin:"",clients:["dsh":ClientVersion(version:"1.2\n3")]).validate() }
        try expect(events.contains { $0.phase == .pack && $0.stats.bytes > 1048576 && $0.stats.bytes < bytes.count && $0.total == report.stats },"分块打包期间持续提供已处理量与总量")
        try trace("备份",[.scan,.pack,.verify,.copy,.done])
        let file = kit.child(kit.lastPathComponent + ".aport")
        try expect(report.stats.skipped == 3 && fm.fileExists(atPath:kit.child("AgentPort.app").path),"便携套件与跳过计数")
        if CommandLine.arguments.count > 1 {
            let check = Process(); check.executableURL = URL(fileURLWithPath:"/usr/bin/codesign")
            check.arguments = ["--verify","--strict","--all-architectures",kit.child("AgentPort.app").path]
            try check.run(); check.waitUntilExit()
            try expect(check.terminationStatus == 0 && fm.fileExists(atPath:kit.child("使用说明.txt").path),"真实随包 App 副本签名及说明")
            for name in ["AgentPort.icns","AgentPort-Logo.png","AgentPort-Logo-Dark.png"] {
                let rel = "Contents/Resources/"+name
                try expect(try Data(contentsOf:app.child(rel)) == Data(contentsOf:kit.child("AgentPort.app/"+rel)),"便携套件内置美术资源完整："+name)
            }
        }
        try reject("取消打包", "取消") { _ = try makeKit(inputs,home:src,parent:out,app:app,password:pass,progress:{ if $0.phase == .pack && $0.fraction > 0.2 { throw Failure("取消") } }) }
        try expect(try fm.contentsOfDirectory(atPath:out.path).count == 1,"取消后清理未完成的套件")
        try expect(try readPack(file,password:pass,progress:track) == report,"预览报告与源一致")
        try trace("预览",[.verify,.done])
        try reject("错误密码只提示首块认证失败","[A02]") { _ = try readPack(file,password:"wrong",progress:noop) }
        let damaged = out.child("broken.aport")
        var blob = try Data(contentsOf:file)
        try expect(blob.range(of:Data("0.4.0-rc.2".utf8)) == nil,"备份文件未明文暴露客户端版本")
        try expect(blob.range(of:small) == nil && blob.count < bytes.count,"加密与压缩")
        blob[320] ^= 1; try blob.write(to:damaged)
        try reject("篡改密文") { _ = try readPack(damaged,password:pass,progress:noop) }
        blob[320] ^= 1
        blob[blob.count-1] ^= 1;try blob.write(to:damaged)
        try reject("尾块认证失败不同于密码错误","[A03]") { _ = try readPack(damaged,password:pass,progress:noop) }
        blob[blob.count-1] ^= 1; try blob.dropLast(1).write(to:damaged)
        let bad = RestorePlan(home:dest,file:damaged,report:report,tag:timestamp())
        try reject("截断包还原","不完整") { _ = try bad.run(password:pass,app:app,beforeCommit:{},progress:noop) }
        try expect(try Data(contentsOf:dest.child(".dsh/old")) == small && !fm.fileExists(atPath:bad.work.path),"坏包不改原件，且清理暂存")
        let plan = RestorePlan(home:dest,file:file,report:report,tag:timestamp())
        try expect(try plan.inspect(app:app).count == inputs.count && URL(fileURLWithPath:"/private/tmp/test/missing").within(URL(fileURLWithPath:"/tmp/test")), "新旧目录混合及 /private/tmp 路径别名")
        try reject("还原中途取消","取消") { _ = try plan.run(password:pass,app:app,beforeCommit:{},progress:{ if $0.fraction > 0.2 { throw Failure("取消") } }) }
        try expect(try Data(contentsOf:dest.child(".dsh/old")) == small && !fm.fileExists(atPath:plan.work.path),"取消后原件未改且没有暂存残留")
        try reject("还原包在目标内","将被替换") { _ = try plan.inspect(app:dest.child(".dsh/app")) }
        try reject("故障注入：第二项切换失败","不能移动到") {
            _ = try plan.run(password:pass,app:app,beforeCommit:{ try fm.removeItem(at:plan.work.child("1")) },progress:noop)
        }
        try expect(try Data(contentsOf:dest.child(".dsh/old")) == small,"多目录失败自动回滚")
        guard let recovery = try plan.run(password:pass,app:app,beforeCommit:{},progress:track) else { throw Failure("旧副本丢失") }
        try trace("还原",[.extract,.commit,.done])
        try expect(try (0..<512).allSatisfy { try Data(contentsOf:dest.child(".codex/sessions/\($0).jsonl")) == small },"512 个会话文件逐一核对")
        try expect(try Data(contentsOf:src.child(".workbuddy/tasks/000.db")) == bytes && Data(contentsOf:src.child(".dsh/sessions/中文 # 100%.json")) == small,"测试源文件未被改变")
        try expect(try Data(contentsOf:recovery.child("0/old")) == small,"旧内容保留")
        try expect(try Data(contentsOf:dest.child(".workbuddy/tasks/000.db")) == bytes,"跨分块大文件逐字节还原")
        try expect(try Data(contentsOf:dest.child(".dsh/sessions/中文 # 100%.json")) == small,"跨用户与中文路径")
        try expect(try Data(contentsOf:dest.child(".dsh/sessions/link")) == small && fm.isExecutableFile(atPath:dest.child(exe).path),"插件内部链接与执行位")
        try expect(try info(dest.child(".dsh/outside")) == nil && info(dest.child(".dsh/.credentials.yaml")) == nil,"跳过越界链接及独立凭据")
        try expect(try Data(contentsOf:plan.targets.last!.child("data")) == small,"自选目录隔离导入")
        try reject("非法归档根路径") { try Overview(ids:["extra:../escape"],date:Date(),origin:"test").validate() }
        try reject("目标上层目录是符号链接","目标上层") {
            let linked = base.child("Linked"); try mkdirPrivate(linked)
            try fm.createSymbolicLink(at:linked.child("Library"),withDestinationURL:dest)
            _ = try RestorePlan(home:linked,file:file,report:report,tag:timestamp()).inspect(app:app)
        }
        try reject("伪造跨层文件名") { if !safeName("../escape") { throw corrupt } }
        let zero = base.child("Empty"); try mkdirPrivate(zero)
        try set(zero,"empty.txt",Data())
        _ = try makeKit([Source(id:"extra:Empty",url:zero)],home:src,parent:out,app:app,password:pass,progress:track)
        try trace("零字节文件",[.scan,.pack,.verify,.copy,.done])
        let work="Documents/deepseek-harness/default-workspace"
        try set(src,work+"/deliverables/交付物.pdf",small)
        try set(src,".dsh/profiles/desktop/cordis.patch.yml",small)
        try set(src,".dsh/attachments/archive",small)
        try set(src,".dsh/storages/schedule.json",small)
        try set(src,work+"/AgentPort_备份_2026_DSH.zip",small)
        let portable=base.child("Portable"); try mkdirPrivate(portable)
        let migrated=base.child("Migrated"); try mkdirPrivate(migrated)
        let selected=discover(src).filter { $0.group == "dsh" }
        try expect(selected.count == 2 && selected.contains(where:\.workspace),"只选 DSH 同时包含工作区且无其他产品")
        try reject("纯数据 ZIP 仍要求强度下限","8 个字符") { _=try makeDelivery(selected,home:src,parent:portable,app:app,password:"bad",progress:noop) }
        try reject("首次复制应用后、发布前取消","取消") { _=try makeDelivery(selected,home:src,parent:portable,app:app,password:pass,beforePublish:{ throw Failure("取消") },progress:noop) }
        try expect(try fm.contentsOfDirectory(atPath:portable.path).isEmpty,"首次发布前中断不留应用或压缩包")
        var trialSeen=false
        try reject("实际试还原中断不发布","停止试还原") {
            _=try makeDelivery(selected,home:src,parent:portable,app:app,password:pass,progress:{u in
                if u.label.hasPrefix("试还原"),u.stats.files>0 {
                    trialSeen=try fm.contentsOfDirectory(atPath:src.path).contains{$0.hasPrefix(".ap-t-")}
                    throw Failure("停止试还原")
                }
            })
        }
        try expect(try trialSeen && fm.contentsOfDirectory(atPath:portable.path).isEmpty && !fm.contentsOfDirectory(atPath:src.path).contains{$0.hasPrefix(".AgentPort-") || $0.hasPrefix(".ap-t-")},"明文只在本机私有目录短暂展开，中断后无残留")
        let (zip,summary)=try makeDelivery(selected,home:src,parent:portable,app:app,password:pass,progress:track)
        try expect(summary.overview.totals==summary.stats && events.contains{$0.label.hasPrefix("试还原") && $0.total==summary.stats},"最终 ZIP 试还原使用真实文件数和字节总量")
        try expect(events.contains { $0.label == "复制同行应用" },"第一次异目录保存时复制独立应用")
        try trace("ZIP 备份",[.scan,.pack,.verify,.copy,.done])
        let external=portable.child("AgentPort.app")
        let identity=try info(external)?.st_ino
        try expect(try Set(fm.contentsOfDirectory(atPath:portable.path)) == [zip.lastPathComponent,"AgentPort.app"] && zip.lastPathComponent.hasSuffix("_DSH+含工作区.zip") && zip.lastPathComponent == backupName(selected,at:summary.overview.date),"异目录只有一份应用和一个时间与内容明确的 ZIP")
        let verify=try readDelivery(zip,home:migrated,password:pass,progress:track)
        try trace("ZIP 预览",[.extract,.verify,.done])
        try expect(verify == summary,"ZIP 自动解包和预览一致")
        try reject("ZIP 错误密码") { _ = try readDelivery(zip,home:migrated,password:"bad",progress:noop) }
        try expect(try fm.contentsOfDirectory(atPath:migrated.path).isEmpty,"预览及失败后无 ZIP 暂存残留")
        let zp=RestorePlan(home:migrated,file:zip,report:verify,tag:timestamp())
        try reject("ZIP 初次解包取消后不写入目标","取消") { _=try zp.run(password:pass,app:app,beforeCommit:{},progress:{ if $0.fraction > 0.01 {throw Failure("取消")} }) }
        try expect(try fm.contentsOfDirectory(atPath:migrated.path).isEmpty,"取消后清理双层暂存")
        _=try zp.run(password:pass,app:app,beforeCommit:{},progress:track)
        try trace("ZIP 还原",[.extract,.commit,.done])
        for path in [work+"/deliverables/交付物.pdf",".dsh/profiles/desktop/cordis.patch.yml",".dsh/attachments/archive",".dsh/storages/schedule.json",exe,".dsh/sessions/中文 # 100%.json"] {
            try expect(try Data(contentsOf:migrated.child(path)) == small,"完整随迁 "+path)
        }
        try expect(try info(migrated.child(work+"/AgentPort_备份_2026_DSH.zip")) == nil && info(migrated.child(".workbuddy")) == nil && info(migrated.child(".dsh/.credentials.yaml")) == nil,"不递归打包迁移 ZIP，不夹带其他 App 或独立凭据")
        func command(_ path:String,_ args:[String]) throws -> Bool {
            let p=Process(); p.executableURL=URL(fileURLWithPath:path); p.arguments=args;try p.run();p.waitUntilExit();return p.terminationStatus == 0
        }
        let unpacked=base.child("FreshMac")
        let inner=zip.deletingPathExtension().lastPathComponent+".aport"
        try expect(try command("/usr/bin/ditto",["-x","-k",zip.path,unpacked.path]) && fm.contentsOfDirectory(atPath:unpacked.path)==[inner] && readPack(unpacked.child(inner),password:pass,progress:noop)==summary,"系统解压 1.93 新包只有同名加密 .aport，不含 App 或说明")
        try expect(try command("/usr/bin/codesign",["--verify","--strict","--all-architectures",external.path]) && fm.isExecutableFile(atPath:external.child("Contents/MacOS/AgentPort").path),"独立同行应用启动位和双架构签名完整")
        let renamed=base.child("手动改名.zip")
        try fm.copyItem(at:zip,to:renamed)
        try expect(try readDelivery(renamed,home:migrated,password:pass,progress:noop)==summary,"外部 ZIP 改名后仍可还原")
        let legacyZip=base.child("Legacy17.zip"), oldDest=base.child("Legacy17Home")
        try mkdirPrivate(oldDest)
        try zipKit(kit,output:legacyZip,progress:noop)
        let old=try readDelivery(legacyZip,home:oldDest,password:pass,progress:noop)
        _=try RestorePlan(home:oldDest,file:legacyZip,report:old,tag:timestamp()).run(password:pass,app:app,beforeCommit:{},progress:noop)
        try expect(try old==report && Data(contentsOf:oldDest.child(".workbuddy/tasks/000.db"))==bytes && info(oldDest.child("AgentPort.app"))==nil,"兼容 1.7 带应用和说明的旧版 ZIP，不执行、不解出旧应用")
        let missing=base.child("Incomplete");try mkdirPrivate(missing)
        try fm.copyItem(at:file,to:missing.child("legacy.aport"))
        try reject("缺少旧版应用的 ZIP 不被误认作新版纯数据包") { try zipKit(missing,output:base.child("incomplete.zip"),progress:noop) }
        try reject("缺件旧版不能以新格式封装") { try zipPayload(missing,output:base.child("incomplete.zip"),progress:noop) }
        try fm.copyItem(at:app,to:missing.child("AgentPort.app"))
        try reject("新版写入器拒绝附带应用或其他文件") { try zipPayload(missing,output:base.child("incomplete.zip"),progress:noop) }
        try reject("发布前重开客户端，拒绝交付","重开") { _=try makeDelivery(selected,home:src,parent:portable,app:app,password:pass,beforePublish:{throw Failure("重开")},progress:noop) }
        try reject("同大小文件在扫描后改动","变化") { _=try makeDelivery(selected,home:src,parent:portable,app:app,password:pass,progress:{ u in
            if u.phase == .pack && u.label == "准备加密" { try fm.setAttributes([.modificationDate:Date(timeIntervalSince1970:900000)],ofItemAtPath:src.child(exe).path) }
        }) }
        try expect(try Set(fm.contentsOfDirectory(atPath:portable.path)) == [zip.lastPathComponent,"AgentPort.app"],"失败不发布残包，不覆盖已有备份")
        let (another,_)=try makeDelivery(selected,home:src,parent:portable,app:app,password:pass,progress:track)
        try expect(try another != zip && info(external)?.st_ino == identity && !events.contains(where: { $0.label == "复制同行应用" }) && fm.contentsOfDirectory(atPath:portable.path).count==3,"同一外置目录连续备份复用一份原应用，保留两个 ZIP")
        events=[]
        let homeApp=portable.child("自定义名称.app")
        try moveNew(external,homeApp)
        _=try makeDelivery(selected,home:src,parent:portable,app:homeApp,password:pass,progress:track)
        try expect(try info(external)==nil && info(homeApp)?.st_ino==identity && !events.contains(where: { $0.label == "复制同行应用" }) && fm.contentsOfDirectory(atPath:portable.path).count==4,"应用原目录内只新增 ZIP，即使应用本身已重命名")
        let newSource=base.child("Nested"), redirected=base.child("Redirected")
        try mkdirPrivate(redirected);try set(newSource,".dsh/session",small)
        let appInSource=newSource.child(".dsh/迁移工具.app")
        try fm.copyItem(at:app,to:appInSource)
        let (_,excluded)=try makeDelivery(discover(newSource),home:newSource,parent:redirected,app:appInSource,password:pass,progress:noop)
        try expect(excluded.stats.files==1 && excluded.stats.skipped==1 && excluded.stats.bytes==small.count,"工作区内改名的运行应用也不会进入加密数据")
        events=[]
        let conflict=base.child("Collision"), alt=conflict.child("AgentPort 1.95b.app")
        try set(conflict,"AgentPort.app/Contents/Info.plist",small)
        _=try makeDelivery(selected,home:src,parent:conflict,app:app,password:pass,progress:noop)
        try expect(try Data(contentsOf:conflict.child("AgentPort.app/Contents/Info.plist"))==small && command("/usr/bin/codesign",["--verify","--strict","--all-architectures",alt.path]) && companionURL(for:app,in:conflict)==alt,"旧应用不改动，另存并复用有版本号的同行应用")
        let blocked=base.child("Occupied");try mkdirPrivate(blocked)
        try fm.createSymbolicLink(at:blocked.child("AgentPort.app"),withDestinationURL:app)
        try set(blocked,"AgentPort 1.95b.app",small)
        try reject("文件与符号链接同时占位时拒绝覆盖","占用") { _=try makeDelivery(selected,home:src,parent:blocked,app:app,password:pass,progress:noop) }
        try expect(try Data(contentsOf:blocked.child("AgentPort 1.95b.app"))==small && fm.destinationOfSymbolicLink(atPath:blocked.child("AgentPort.app").path)==app.path && fm.contentsOfDirectory(atPath:blocked.path).count==2,"占位文件和链接均未改变，未产生临时文件")
        let race=base.child("Race");try mkdirPrivate(race)
        try reject("发布时目标应用被抢占，禁止覆盖") { _=try makeDelivery(selected,home:src,parent:race,app:app,password:pass,beforePublish:{try set(race,"AgentPort.app",small)},progress:noop) }
        try expect(try Data(contentsOf:race.child("AgentPort.app"))==small && fm.contentsOfDirectory(atPath:race.path)==["AgentPort.app"],"并发写入的应用不被覆盖，未发布残缺压缩包")
        let dsh=base.child("Preflight"),carry=base.child("Carry"),freshDSH=base.child("Target"),emptyDSH=base.child("LightTarget")
        for dir in [dsh,carry,freshDSH,emptyDSH] {try mkdirPrivate(dir)}
        let desktop=".dsh/profiles/desktop/",mod="node_modules/example-plugin-192/"
        try set(dsh,desktop+"package.json",Data(#"{"dependencies":{"example-plugin-192":"^1.0.0"}}"#.utf8))
        try set(dsh,desktop+mod+"package.json",Data(#"{"name":"example-plugin-192","version":"1.0.0"}"#.utf8))
        try set(dsh,work+"/deliverables/proof.txt",small)
        try set(dsh,work+"/.venv/version",small)
        try set(dsh,".dsh/sessions/aa/bb/session.jsonl",small)
        for name in [".dsh/.ENV",work+"/.env.local",".dsh/.CREDENTIALS.yaml"] {try set(dsh,name,small)}
        let items=discover(dsh), ids=items.map(\.id), inventory=try DSHInventory.scan(home:dsh,ids:ids)
        let (env,rr)=try makeDelivery(items,home:dsh,parent:carry,app:app,password:pass,flavor:.environment,reviewedInventory:inventory,progress:track)
        try trace("环境迁移",[.scan,.pack,.verify,.copy,.done])
        let restored=try readDelivery(env,home:freshDSH,password:pass,progress:noop)
        try expect(restored==rr && rr.overview.inventory==inventory && inventory.packages.first?.installed=="1.0.0","解锁后环境清单与源机预检一致")
        let protected=try Data(contentsOf:env)
        try expect(protected.range(of:Data("example-plugin-192".utf8))==nil && protected.range(of:Data("APORT003".utf8)) != nil,"依赖名称不在 ZIP 中明文出现，旧读者不能忽略新保护规则")
        try reject("环境模式必须包含 DSH") { _=try pack(items.filter{$0.workspace},home:dsh,output:carry.child("missing.aport"),password:pass,flavor:.environment,progress:noop) }
        try reject("未声明环境模式不接受混入清单") { try Overview(ids:ids,date:Date(),origin:"",flavor:.light,inventory:inventory).validate() }
        let run=RestorePlan(home:freshDSH,file:env,report:rr,tag:timestamp())
        _=try run.run(password:pass,reviewed:run.policy(),app:app,beforeCommit:{},progress:noop)
        try expect(try DSHInventory.scan(home:freshDSH,ids:ids)==inventory && Data(contentsOf:freshDSH.child(work+"/deliverables/proof.txt"))==small,"环境包还原后核对本地依赖、会话和交付物")
        try expect(try info(freshDSH.child(".dsh/.ENV"))==nil && info(freshDSH.child(work+"/.env.local"))==nil && info(freshDSH.child(".dsh/.CREDENTIALS.yaml"))==nil,"已知授权及环境文件大小写变体不会进入归档")
        let (lite,lr)=try makeDelivery(items,home:dsh,parent:carry,app:app,password:pass,flavor:.light,progress:noop)
        try expect(lr.overview.inventory==nil && lr.stats.files<rr.stats.files && lr.overview.flavor == .light,"轻量包省略依赖目录和环境清单")
        try expect(try BackupItem.scan(carry).map(\.title).contains(where:{$0.hasPrefix("DSH")}) && lite.lastPathComponent.contains("自定义"),"默认包隐藏模式名，缩减范围显示自定义")
        try reject("轻量备份禁止直接替换已有 DSH 环境","轻量") {_=try RestorePlan(home:freshDSH,file:lite,report:lr,tag:timestamp()).inspect(app:app)}
        _=try RestorePlan(home:emptyDSH,file:lite,report:lr,tag:timestamp()).run(password:pass,app:app,beforeCommit:{},progress:noop)
        try expect(try info(emptyDSH.child(desktop+"node_modules"))==nil && info(emptyDSH.child(work+"/.venv"))==nil && Data(contentsOf:emptyDSH.child(work+"/deliverables/proof.txt"))==small,"空白目标可还原轻量包中的交付物，确实不含依赖")
        try set(dsh,desktop+mod+"package.json",Data(#"{"name":"example-plugin-192","version":"2.0.0"}"#.utf8))
        try reject("插件版本在预览后改变时禁止发布","预览") {_=try makeDelivery(items,home:dsh,parent:carry,app:app,password:pass,flavor:.environment,reviewedInventory:inventory,progress:noop)}
        for version in ["1.0","1.1","1.2","1.3","1.5","1.6","1.7","1.8","1.9","1.91","1.92","1.93","1.94","1.95"] {
            let legacy = base.deletingLastPathComponent().child(version+"/legacy.aport")
            if !fm.fileExists(atPath:legacy.path) { continue }
            let fresh = base.child("NewMac"+version); try mkdirPrivate(fresh)
            if version=="1.7" {
                let entries=try BackupItem.scan(legacy.deletingLastPathComponent())
                guard let oldZIP=entries.first(where:{$0.format=="旧版 ZIP" && $0.validHeader}) else {throw Failure("不能识别真实 1.7 ZIP")}
                try expect(entries.count==2 && oldZIP.title=="DSH","启动扫描同时识别由 1.7 源码生成的 ZIP 和 APORT")
                let parsed=try readDelivery(oldZIP.file,home:fresh,password:"fixture-only",progress:noop)
                try expect(parsed.overview.ids==[".dsh"],"1.7 原始 ZIP 在 1.93 直接解锁校验")
            }
            let oldReport = try readPack(legacy,password:"fixture-only",progress:noop)
            let oldRows = reader.compare(oldReport.overview)
            try expect(oldRows.first?.source == (["1.2","1.3","1.5","1.6","1.7","1.8","1.9","1.91","1.92","1.93","1.94","1.95"].contains(version) ? "未检测到" : "旧包未记录") && oldRows.risk != nil && oldReport.overview.inventory == nil,"\(version) 旧包不误判为版本一致")
            let oldPlan = RestorePlan(home:fresh,file:legacy,report:oldReport,tag:timestamp())
            let oldCopy = try oldPlan.run(password:"fixture-only",app:app,beforeCommit:{},progress:noop)
            try expect(try oldCopy == nil && Data(contentsOf:fresh.child(".dsh/sessions/example.json")) == Data("旧版模拟会话".utf8),"还原 \(version) 生成的旧版备份到空白主目录")
        }
        print("ALL PASSED")
    }
}
