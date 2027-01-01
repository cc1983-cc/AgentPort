import Foundation

@main struct PluginChecks {
    static func main() {
        do {try check()} catch {print("FAILED",error);exit(1)}
    }
    static func check() throws {
        let root=URL(fileURLWithPath:CommandLine.arguments[1]),home=root.child("NewMac")
        guard root.path.hasPrefix("/private/tmp/AgentPort-Plugins."),root.path==fm.currentDirectoryPath else {throw Failure("sandbox required")}
        func put(_ base:URL,_ key:String,_ value:String) throws {
            let url=base.child(key)
            try fm.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
            try Data(value.utf8).write(to:url)
        }
        func expect(_ value:@autoclosure () throws -> Bool,_ text:String) throws {
            guard try value() else {throw Failure(text)};print("PASS",text)
        }
        func fixture(_ folder:String) throws -> MergeSource {
            let dir=root.child(folder)
            try mkdirPrivate(dir)
            return MergeSource(file:root.child(folder+".zip"),dir:dir,report:Report(overview:Overview(ids:[".codex",".dsh"],date:Date(),origin:"/Users/test"),stats:Stats()))
        }
        let one=try fixture("One"),two=try fixture("Two")
        let metadata="1/profiles/desktop/",base=metadata+"node_modules/",mod=one.dir.child(base)
        let normal=".dsh/profiles/desktop/node_modules/",package="@demo/notes"
        let path=".pnpm/@demo+notes@1.0.0/node_modules/"+package
        try put(one.dir,metadata+"package.json",#"{"dependencies":{"@demo/notes":"^1.0.0","helper":"2.0.0","missing":"file:DO_NOT_SHOW","broken":"~1.0.0","../../traversal":"1.0.0","escape":"*","loop":"*","redirection":"*"},"optionalDependencies":{"optional":"*"}}"#)
        try put(mod,path+"/package.json",#"{"name":"@demo/notes","version":"1.0.0","scripts":{"postinstall":"DO_NOT_SHOW"},"dependencies":{"helper":"2.0.0","hidden":"https://example.invalid/DO_NOT_SHOW"},"peerDependencies":{"peer":"^2.0.0"},"optionalDependencies":{"optional":"*"}}"#)
        try put(mod,path+"/index.js","this is a non-executing sample")
        try put(mod,path+"/.npmrc","DO_NOT_SHOW")
        try put(mod,path+"/node_modules/sub/other","DO_NOT_SHOW")
        try put(mod,path+"/sub/credentials.json","DO_NOT_SHOW")
        try put(mod,"helper/package.json",#"{"name":"helper","version":"2.0.0"}"#)
        try put(mod,"helper/file.txt","separate component")
        try put(mod,"optional/package.json",#"{"name":"optional","version":"1.0.0"}"#)
        try put(mod,"broken/package.json",#"{"name":"unexpected","version":"1.0.0"}"#)
        try put(mod,".pnpm/escape@1.0.0/node_modules/escape/package.json",#"{"name":"escape","version":"1.0.0"}"#)
        try put(root,"outer/package.json",#"{"name":"escape","version":"1.0.0"}"#)
        try put(mod,"stub/package.json",#"{"name":"redirection","version":"1.0.0"}"#)
        try mkdirPrivate(mod.child("@demo"))
        try fm.createSymbolicLink(atPath:mod.child(package).path,withDestinationPath:"../"+path)
        try fm.createSymbolicLink(atPath:mod.child(path+"/link").path,withDestinationPath:"index.js")
        try fm.createSymbolicLink(atPath:mod.child("escape").path,withDestinationPath:"../../../../../outer")
        try fm.createSymbolicLink(atPath:mod.child("loop").path,withDestinationPath:"loop")
        try fm.createSymbolicLink(atPath:mod.child("redirection").path,withDestinationPath:"stub")
        try put(home,normal+package+"/package.json",#"{"name":"@demo/notes","version":"1.10.0"}"#)
        try put(two.dir,metadata+"package.json",#"{"dependencies":{"@demo/notes":"1.0.2","helper":"2.0.0"}}"#)
        try put(two.dir,base+package+"/package.json",#"{"name":"@demo/notes","version":"1.0.2"}"#)
        try put(two.dir,base+"helper/package.json",#"{"name":"helper","version":"2.0.0"}"#)
        try put(two.dir,base+"helper/file.txt","separate component")
        let sources=[one,two]
        let rows=try PluginShelf.rows(sources:sources,home:home,progress:{_ in})
        try expect(rows.count==8 && rows.allSatisfy{$0.separate && $0.root==".dsh" && $0.category=="插件" && $0.local==nil},"多来源插件按包名聚合，仅用于另存，不把本机插件加入迁移项")
        guard let notes=rows.first(where:{$0.name==package}),let v=notes.versions.first,let guidance=v.guidance else {throw Failure("缺少样例插件")}
        try expect(notes.conflict && notes.versions.count==2 && notes.key==normal+package,"同一插件不同版本进入冲突处理")
        try expect(rows.first(where:{$0.name=="helper"})?.duplicates==1,"相同版本与内容跨包自动去重")
        try expect(guidance.contains("本机 1.10.0 更新") && guidance.contains("建议保留本机"),"提示本机版本更新，避免降级")
        try expect(v.associatedKeys==[normal+"helper"] && guidance.contains("共享组件") && guidance.contains("可选组件"),"仅关联备份中确有实体的必需依赖，不自动关联可选或共享组件")
        try expect(try String(contentsOf:v.file.child("插件文件/index.js"),encoding:.utf8)=="this is a non-executing sample" && !fm.isExecutableFile(atPath:v.file.child("插件文件/index.js").path),"识别作用域 pnpm 内部链接，只导出普通非可执行副本")
        try expect(try info(v.file.child("插件文件/link"))==nil && info(v.file.child("插件文件/node_modules"))==nil && info(v.file.child("插件文件/sub/credentials.json"))==nil && info(v.file.child("插件文件/.npmrc"))==nil,"插件包内的链接、嵌套模块、独立凭证和隐藏项不随迁")
        try expect(try !String(contentsOf:v.file.child("插件文件/package.json"),encoding:.utf8).contains("DO_NOT_SHOW") && rows.flatMap(\.versions).allSatisfy{!($0.guidance ?? "").contains("DO_NOT_SHOW")},"未知声明、路径、脚本和仓库地址不进入重装说明或精简清单")
        for name in ["missing","broken","escape","loop","redirection"] {
            guard let folder=rows.first(where:{$0.name==name})?.versions.first?.file else {throw Failure("缺少仅说明行")}
            try expect(try fm.contentsOfDirectory(atPath:folder.path)==["重装说明.txt"],"仅提取说明："+name)
        }
        let mark=try fm.contentsOfDirectory(atPath:one.dir.path).sorted()
        var interrupted=false
        do {_=try PluginShelf.rows(sources:sources,home:home,progress:{_ in throw Failure("取消")})} catch {interrupted=error.localizedDescription=="取消"}
        try expect(try interrupted && fm.contentsOfDirectory(atPath:one.dir.path).sorted()==mark,"取消清理新暂存，不影响已解锁内容")
        let integrated=try LibraryExport.run([notes],into:root,sources:sources,progress:{_ in})
        try expect(try info(integrated.child("来源 1/插件/@demo/notes/插件文件/index.js")) != nil && info(integrated.child("来源 2/插件/@demo/notes/重装说明.txt")) != nil && info(integrated.child("来源 1/插件/helper"))==nil,"单独导出插件通过完整性校验，按来源分开且不附带未选插件")
        let three=try fixture("Three")
        try put(three.dir,base+package+"/package.json",#"{"name":"@demo/notes","version":"1.0.3"}"#)
        try put(three.dir,base+"bad/package.json",#"{"name":"other","version":"1.0.0"}"#)
        let partial=try PluginShelf.rows(sources:[three],home:home,progress:{_ in})
        try expect(partial.count==1 && partial.first?.name==package && partial.first?.versions.first?.guidance?.contains("未读到桌面共享清单")==true,"自定义包排除设置仍可提取同名顶层包，明确不代表已启用插件")
        try expect(try info(home.child(normal+"helper"))==nil && String(contentsOf:home.child(normal+package+"/package.json"),encoding:.utf8).contains("1.10.0"),"本机原有依赖未修改")
        print("ALL PLUGIN CHECKS PASSED")
    }
}
