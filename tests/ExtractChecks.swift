import Foundation
import ImageIO
import CoreGraphics

@main struct ExtractChecks {
    static func main() {
        setbuf(stdout,nil)
        do { try test() } catch { print("FAILED",error);exit(1) }
    }
    static func test() throws {
        let root=URL(fileURLWithPath:CommandLine.arguments[1])
        guard root.lastPathComponent.hasPrefix("AgentPort-Extract."),root.deletingLastPathComponent().path=="/private/tmp",
              fm.currentDirectoryPath==root.path,ProcessInfo.processInfo.environment["HOME"]==root.child("home").path else {throw Failure("必须在沙盒内运行。")}
        let output=root.child("Output"),home=root.child("home")
        try mkdirPrivate(output)
        let lab=try MergeLab(home:home);defer {lab.close()}
        let noop:ProgressSink={_ in}
        func expect(_ test:@autoclosure () throws -> Bool,_ note:String) throws {
            guard try test() else {throw Failure(note)};print("PASS",note)
        }
        func reject(_ label:String,_ action:() throws -> Void) throws {
            do {try action()} catch {print("PASS",label);return};throw Failure("未拦截："+label)
        }
        func put(_ url:URL,_ text:String) throws {
            try fm.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
            try Data(text.utf8).write(to:url)
        }
        func read(_ url:URL) throws -> String {try String(contentsOf:url,encoding:.utf8)}
        let key="Documents/Codex/项目/中文 #100%.txt",session=".dsh/sessions/project/ID",schedule=".dsh/storages/schedule.json"
        let taskID="../single #"
        for origin in ["A","B"] {
            let src=root.child(origin),archive=root.child(origin+".aport")
            try put(src.child(key),origin)
            try put(src.child(session+"/session.v2.jsonl"),origin+" chat")
            try put(src.child(session+"/notes/extra.md"),origin+" note")
            try put(src.child("Documents/Codex/未选择.txt"),"unselected")
            var records=[String:Any]()
            for id in [taskID,"NEVER_EXPORT_OTHER_TASK"] {
                let record=["id":id,"title":"标题","kind":"at","scheduledAt":"2099-05-03","prompt":"Sample "+origin]
                records[id]=["record":record,"status":"active","pendingDelivery":true] as [String:Any]
            }
            let value:[String:Any]=["unit":["name":"schedule","version":3] as [String:Any],"global":NSNull(),"tables":["tasks":records]]
            try fm.createDirectory(at:src.child(schedule).deletingLastPathComponent(),withIntermediateDirectories:true)
            try JSONSerialization.data(withJSONObject:value).write(to:src.child(schedule))
            _=try pack(discover(src),home:src,output:archive,password:"extract-only",progress:noop)
            try lab.add(file:archive,password:"extract-only",progress:noop)
        }
        try put(home.child(key),"local-only")
        let plan=try lab.analyze(progress:noop)
        guard let row=plan.rows.first(where:{$0.key==key}),let folder=plan.rows.first(where:{$0.key==session}),
              let task=plan.rows.first(where:{$0.taskID==taskID}) else {throw Failure("缺少合成项目")}
        func run(_ rows:[MergeRow],folder:URL?=nil) throws -> URL {
            try LibraryExport.run(rows,into:folder ?? output,sources:plan.sources,progress:noop)
        }
        var trace=[Double]()
        let result=try LibraryExport.run([row,folder,task],into:output,sources:plan.sources,progress:{trace.append($0.fraction)})
        try expect(trace==trace.sorted() && trace.last==1 && trace.dropLast().allSatisfy{$0<1},"进度单调且只在发布成功后到 100%")
        try expect(try info(result)!.st_mode & 0o777==0o700 && info(result.child("来源 1/"+key))!.st_mode & 0o777==0o600,"导出目录私有，导出文件无执行权限")
        try expect(try read(result.child("来源 1/"+key))=="A" && read(result.child("来源 2/"+key))=="B" && read(home.child(key))=="local-only","同名文件分来源保留，既不覆盖也不导出本机版本")
        try expect(try read(result.child("来源 1/应用数据 - dsh/sessions/project/ID/notes/extra.md"))=="A note","会话文件夹保留相对结构，隐藏应用根改为可见名称")
        try expect(try info(result.child("来源 1/Documents/Codex/未选择.txt"))==nil,"不导出未选文件")
        let taskDir=result.child("来源 1/定时任务")
        let files=try fm.contentsOfDirectory(atPath:taskDir.path)
        guard files.count==1,let name=files.first else {throw Failure("任务导出数量")}
        let subset=try read(taskDir.child(name))
        try expect(!name.contains("..") && !subset.contains("NEVER_EXPORT_OTHER_TASK") && subset.contains("paused") && !subset.contains("pendingDelivery"),"仅导出所选任务，暂停且不带投递，任务 ID 不参与目录选择")
        var one=row;one.versions=one.versions.filter{$0.source==1}
        let another=try run([one])
        try expect(try another != result && info(another.child("来源 1"))==nil && read(another.child("来源 2/"+key))=="B","仅导出所选版本，连续操作不覆盖上一次结果")
        let src=plan.sources[0].dir
        let synthetic=src.child("lib-plugin-"+UUID().uuidString+"/0")
        try put(synthetic.child("重装说明.txt"),"sample")
        let plugin=MergeRow(key:".dsh/profiles/desktop/node_modules/@demo/plug",root:".dsh",category:"插件",name:"@demo/plug",separate:true,versions:[try variant(0,synthetic,{})])
        let settings=src.child("lib-settings-"+UUID().uuidString+"/settings.json")
        try put(settings,"{}")
        let slice=MergeRow(key:"settings",root:".dsh",category:"界面设置",name:"Theme",separate:true,versions:[try variant(0,settings,{})])
        let extras=try run([plugin,slice])
        try expect(try read(extras.child("来源 1/插件/@demo/plug/重装说明.txt"))=="sample" && fm.contentsOfDirectory(atPath:extras.child("来源 1/软件设置").path).count==1,"兼容独立生成的插件目录与设置 JSON 分项")
        let before=try fm.contentsOfDirectory(atPath:output.path).sorted()
        try reject("没有选择时拒绝空导出") {_=try run([])}
        try reject("同名目标绝不覆盖") {_=try run([row,row])}
        try reject("拒绝导出到解密暂存") {_=try run([row],folder:src)}
        try reject("拒绝导出到本机工作区") {_=try run([row],folder:home.child("Documents/Codex"))}
        let alias=root.child("alias")
        try fm.createSymbolicLink(at:alias,withDestinationURL:output)
        try reject("拒绝符号链接导出目标") {_=try run([row],folder:alias)}
        try reject("途中取消后放弃整批导出") {
            _=try LibraryExport.run([row,folder],into:output,sources:plan.sources) {u in if u.stats.files>0 {throw Failure("cancel")}}
        }
        var outside=one;outside.versions=[try variant(1,home.child(key),{})]
        try reject("拒绝伪造的暂存区外部文件") {_=try run([outside])}
        guard let selected=one.versions.first else {throw Failure("selection")}
        try put(selected.file,"X")
        try reject("同大小内容变化不发布") {_=try run([one])}
        let backup=root.child("old.txt");try fm.moveItem(at:selected.file,to:backup)
        try fm.createSymbolicLink(at:selected.file,withDestinationURL:root.child("B/"+key))
        try reject("即使内容相同也拒绝链接") {_=try run([one])}
        try expect(try fm.contentsOfDirectory(atPath:output.path).sorted()==before,"导出失败不留残缺结果或临时目录")
        try expect(DocumentPage.read(selected.file).text==nil,"预览不跟随链接")
        try expect(DocumentPage.read(home.child(key)).text=="local-only","只读文本预览")
        let plain=root.child("text.txt");try put(plain,String(repeating:"abc",count:200000))
        try expect(DocumentPage.read(plain).text?.utf8.count==128*1024,"大段文本按上限节选")
        let pdf=root.child("fixture.pdf");var bounds=CGRect(x:0,y:0,width:100,height:120)
        guard let document=CGContext(pdf as CFURL,mediaBox:&bounds,nil) else {throw Failure("PDF fixture")}
        for _ in 0..<2 {document.beginPDFPage(nil);document.fill(bounds);document.endPDFPage()};document.closePDF()
        let page=DocumentPage.read(pdf,page:2)
        try expect(page.image != nil && page.pages==2 && page.page==2 && DocumentPage.read(pdf,page:3).image==nil,"PDF 静态分页预览与越界页保护")
        let png=root.child("page.png")
        guard let picture=page.image,let writer=CGImageDestinationCreateWithURL(png as CFURL,"public.png" as CFString,1,nil) else {throw Failure("PNG fixture")}
        CGImageDestinationAddImage(writer,picture,nil)
        try expect(CGImageDestinationFinalize(writer) && DocumentPage.read(png).image != nil,"静态图片缩略预览")
        let asset=root.child(String(repeating:"e",count:64));try fm.copyItem(at:png,to:asset)
        try expect(DocumentPage.read(asset).image != nil,"无扩展名的图片附件可静态查看")
        func zip(_ file:String,_ entries:[String:String]) throws -> URL {
            let dest=root.child(file)
            for (name,value) in entries {try put(root.child(name),value)}
            let p=Process();p.executableURL=URL(fileURLWithPath:"/usr/bin/zip");p.arguments=["-q","-X",dest.path]+entries.keys.sorted();try p.run();p.waitUntilExit()
            guard p.terminationStatus==0 else {throw Failure("zip fixture")};return dest
        }
        let word=try zip("example.docx",["word/document.xml":"<w:document xmlns:w=\"urn:word\"><w:p><w:t>"+String(repeating:"文稿",count:500)+"</w:t></w:p></w:document>"])
        try expect(DocumentPage.read(word).text?.hasPrefix("文稿")==true,"Office 压缩 Word 正文可预览")
        let xls=try zip("example.xlsx",["xl/sharedStrings.xml":"<sst><si><t>价格</t></si></sst>","xl/worksheets/sheet1.xml":"<sheet><row><c t=\"s\"><v>0</v></c><c><f>DO_NOT_EXECUTE</f><v>42</v></c></row></sheet>"])
        try expect(DocumentPage.read(xls).text=="价格\t42\t\n","读取共享单元格与缓存值，不运行或呈现公式")
        let ppt=try zip("example.pptx",["ppt/slides/slide1.xml":"<p><t>前页</t></p>","ppt/slides/slide2.xml":"<p><t>次页</t></p>"])
        try expect(DocumentPage.read(ppt,page:2).text=="次页\n","幻灯片分页文字")
        let dtd=try zip("invalid.docx",["word/document.xml":"<!DOCTYPE doc [<!ENTITY demo 'abc'>]><doc><t>&demo;</t></doc>"])
        try expect(DocumentPage.read(dtd).text==nil,"拒绝 Office 外部实体与 DTD")
        let broken=root.child("broken.xlsx");try put(broken,"not a ZIP")
        try expect(DocumentPage.read(broken).text==nil,"损坏的 Office 文档仅提示，不能执行")
        print("ALL EXTRACT CHECKS PASSED")
    }
}
