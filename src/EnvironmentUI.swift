import SwiftUI
import AppKit

// A failed audit cannot turn a successful directory swap into a failed restore.
struct HealthReport {
    let local:DSHInventory?, differences:[String], repair:PathRepair?, repairNote:String
    static func inspect(_ meta:Overview,home:URL) -> Self {
        guard meta.ids.contains(".dsh") else {return Self(local:nil,differences:[],repair:nil,repairNote:"")}
        let local=try? DSHInventory.scan(home:home,ids:meta.ids)
        let rows:[String]
        if let local { rows=meta.inventory?.compare(to:local) ?? ["此包未记录源机清单，以下仅为还原后本机情况。"]+local.lines }
        else {rows=["本机环境未能读取。文件还原已完成，请检查权限后重新核对。"]}
        let repair=try? PathRepair.plan(home:home,origin:meta.origin,ids:meta.ids)
        return Self(local:local,differences:rows,repair:repair,repairNote:repair == nil ? "配置无法安全解析，请手动核对工作区路径。" : "")
    }
}

extension Model {
    func refreshHealth() {
        guard let meta=restored,job==nil else {return}
        let page=environmentPage
        showEnvironment=false
        perform("重新核对本机环境") { [self] j in
            let next=HealthReport.inspect(meta,home:home)
            guard !j.cancel.isCancelled else {throw Failure("操作已取消。")}
            return {self.health=next;self.audit=postflight(meta.ids,home:home);self.showReport(page)}
        }
    }
    func fixPaths() {
        guard let meta=restored,let patch=health?.repair,patch.count>0,job==nil else {return}
        let alert=NSAlert();alert.messageText="修改 \(patch.count) 处 DSH 工作区路径？"
        alert.informativeText="请确认来源可信、已退出 DSH 并停止后台任务。只修改预览中的简单配置路径，先在主目录单独保留未加密原件。不会修改会话、任务或安装依赖。"
        alert.addButton(withTitle:"取消");alert.addButton(withTitle:"确认修复").hasDestructiveAction=true
        guard alert.runModal() == .alertSecondButtonReturn else {return}
        showEnvironment=false
        perform("复查路径与原件") { [self] j in
            try DispatchQueue.main.sync {
                try warning([".dsh"])
                guard !j.cancel.isCancelled else {throw Failure("操作已取消。")}
                self.committing=true
            }
            let receipt=try patch.apply()
            let next=HealthReport.inspect(meta,home:home)
            return {self.repairReceipt=receipt;self.health=next;self.showReport(2)}
        }
    }
}

struct FlavorPicker:View {
    @ObservedObject var m:Model
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            HStack(spacing:10) {
                ForEach(BackupFlavor.allCases,id:\.self) { kind in
                    let active=m.flavor==kind
                    Button { m.preferredFlavor=kind;m.inventory=nil } label:{
                        HStack(spacing:7) {
                            Image(systemName:kind == .environment ? "macbook.and.iphone" : kind == .light ? "hare" : "archivebox")
                            Text(kind.name)
                            if active {Image(systemName:"checkmark.circle.fill")}
                        }.font(.system(size:13,weight:.semibold)).foregroundStyle(active ? accent:muted).frame(maxWidth:.infinity).frame(height:39).contentShape(Rectangle()).enamel(active ? .picked:.card,13,2)
                    }.buttonStyle(.plain).disabled(kind == .environment && !m.supportsEnvironment).help(kind == .environment && !m.supportsEnvironment ? "需勾选 DSH 默认数据目录" : kind.hint)
                }
            }
            Text(m.flavor.hint).font(.system(size:12)).foregroundStyle(m.flavor == .light ? caution:muted).fixedSize(horizontal:false,vertical:true)
        }
    }
}

struct ReportBanner:View {
    @ObservedObject var m:Model
    var body:some View {
        let data=m.health?.local ?? m.inventory
        let count=data?.packages.count ?? 0
        let unverified=data?.packages.filter{$0.installed==nil}.count ?? 0
        Button {m.showReport()} label:{
            HStack(spacing:11) {
                Tile(icon:"list.bullet.clipboard.fill",style:.teal,size:36)
                VStack(alignment:.leading,spacing:4) {
                    Text(m.restored != nil ? "DSH 还原后体检" : m.restore ? "DSH 源机环境清单" : "DSH 迁移前清单").font(.headline)
                    Text(data?.manifest==true ? "桌面直接依赖 \(count) 项  ·  \(unverified) 项本地版本未核实" : "未核实桌面依赖清单，请查看详情").font(.system(size:12)).foregroundStyle(muted)
                }
                Spacer()
                Text(m.restored == nil ? "查看清单" : "查看差异与修复").foregroundStyle(accent)
                Image(systemName:"chevron.right").foregroundStyle(accent)
            }.padding(.horizontal,14).frame(height:62).contentShape(Rectangle()).enamel(.picked,15,2)
        }.buttonStyle(.plain)
    }
}

struct EnvironmentSheet:View {
    @ObservedObject var m:Model
    private var after:Bool {m.restored != nil}
    private var reference:DSHInventory? {m.inventory ?? m.health?.local}
    private var heading:String {after ? "还原后体检" : m.restore ? "源机环境清单" : "迁移前检查"}
    private var tabs:[String] {after ? ["环境对比","授权清单","路径修复"]:["环境清单","授权清单"]}
    private func item(_ text:String,_ sign:String="circle.fill", alert:Bool=false) -> some View {
        HStack(alignment:.top,spacing:10) {
            Image(systemName:sign).font(.system(size:sign=="circle.fill" ? 5:13)).frame(width:17,height:17).foregroundStyle(alert ? caution:accent)
            Text(verbatim:text).fixedSize(horizontal:false,vertical:true).textSelection(.enabled).lineSpacing(3).frame(maxWidth:.infinity,alignment:.leading)
        }.padding(.vertical,3)
    }
    private func counter(_ title:String,_ value:String,_ warn:Bool=false) -> some View {
        VStack(alignment:.leading,spacing:5) {
            Text(title).font(.system(size:11)).foregroundStyle(muted)
            Text(value).font(.system(size:17,weight:.bold,design:.rounded)).foregroundStyle(warn ? caution:accent).lineLimit(1)
        }.frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,13).frame(height:58).enamel(warn ? .alert:.note,13,1)
    }
    private var summary:some View {
        let data=m.health?.local ?? reference
        let known=data?.manifest==true && (m.health == nil || m.health?.local != nil)
        let total=data?.packages.count ?? 0, found=data?.packages.filter{$0.installed != nil}.count ?? 0
        return HStack(spacing:10) {
            counter(after ? "本机直接依赖":"桌面直接依赖",known ? "\(total) 项":"未核实",!known)
            counter("已识别本地版本",known ? "\(found) / \(total)":"—")
            counter("版本未核实",known ? "\(total-found) 项":"—",!known || found<total)
            counter("登录与系统授权","需人工核对",true)
        }
    }
    @ViewBuilder private var overview:some View {
        if let before=reference {
            let packages=before.packages
            let rows=m.health?.differences ?? before.lines
            if !packages.isEmpty {
                Text(after && m.inventory != nil ? "桌面依赖  ·  原机 → 本机" : "桌面依赖  ·  声明 → 本地").font(.headline)
                ForEach(packages,id:\.name) { p in
                    let comparing=after && m.inventory != nil
                    let lhs=comparing ? p.installed:p.declared
                    let rhs=comparing ? m.health?.local?.packages.first(where:{$0.name==p.name})?.installed:p.installed
                    HStack {
                        Text(verbatim:p.name).font(.system(size:12,weight:.medium,design:.monospaced)).lineLimit(1).truncationMode(.middle).help(p.name)
                        Spacer()
                        Text((lhs ?? "未核实")+"  →  "+(rhs ?? "未核实")).lineLimit(1).foregroundStyle(rhs==nil || (comparing && lhs != rhs) ? caution:accent)
                    }.padding(.horizontal,12).frame(height:34).enamel(.card,10,1)
                }
                Divider().padding(.vertical,3)
            }
            Text("设备与数据范围").font(.headline)
            ForEach(rows.indices,id:\.self) { i in
                let line=rows[i]
                if !packages.contains(where:{line.hasPrefix($0.name+" · ")}) {item(line,alert:line.contains("变化") || line.contains("未检测到"))}
            }
        } else {item("没有可用的 DSH 环境清单。","info.circle",alert:true)}
    }
    private var authorization:some View {
        VStack(alignment:.leading,spacing:11) {
            Text("让目标机继续使用原授权？").font(.headline)
            item("请用「选择迁移与合并」只导入需要的项目。整目录还原会移走旧目录，原授权文件只留在还原前副本里，不交给迁入的插件。","lock.shield",alert:true)
            Divider()
            Text("换机后逐项确认").font(.headline)
            item("在 DSH 的设置中核对模型提供商和密钥状态。若有缺项，在客户端重新授权，不要把密钥发给 Agent。","person.crop.circle")
            item("逐个核对插件、MCP 与设备配对。OAuth、钥匙串和系统隐私权限可能需要重新登录或批准。","key")
            item("确认插件来源与兼容性，必要时用客户端的插件管理功能重新安装。检查后台任务的路径与目标，再恢复运行。","puzzlepiece.extension")
            item("可选：两端若已安装并信任第三方 DSH Config Manager，可在其「设置 → 备份与迁移」内单独加密导出、预览导入。它并非内置功能，密码只在该插件里输入。","info.circle")
        }
    }
    private var repairs:some View {
        VStack(alignment:.leading,spacing:10) {
            if let url=m.repairReceipt {
                item("路径修改已提交并复查。原件未加密，请妥善保管。","checkmark.circle")
                Button("在访达中显示原件") {NSWorkspace.shared.activateFileViewerSelecting([url])}.buttonStyle(SmallButton())
            }
            Text("只修改 DSH 桌面配置里的简单工作区路径").font(.headline)
            item("需同时还原默认工作区和 DSH 主目录。仅在目标目录真实存在、路径没有链接且配置可安全识别时列出修改。","info.circle")
            if let patch=m.health?.repair {
                ForEach(patch.lines.indices,id:\.self) { i in item(patch.lines[i],"arrow.right.circle") }
            } else {item(m.health?.repairNote ?? "暂无自动修复方案。","exclamationmark.triangle",alert:true)}
            Divider()
            item("不会自动修改会话、任务指令、脚本或数据库。外部工具和第三方依赖请核实来源，使用受信任的安装方式。","hand.raised",alert:true)
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:13) {
            HStack {Text("DSH · "+heading).font(.system(size:21,weight:.bold));Spacer();Text("只读检查").versionTag()}
            summary
            HStack(spacing:17) {
                ForEach(tabs.indices,id:\.self) { i in
                    Button {m.environmentPage=i} label:{Text(tabs[i]).font(.system(size:13,weight:.semibold)).foregroundColor(i==m.environmentPage ? accent:muted).padding(.bottom,7).overlay(alignment:.bottom){Capsule().fill(i==m.environmentPage ? accent:.clear).frame(height:3)}}.buttonStyle(.plain)
                }
                Spacer()
                if after {Button {m.refreshHealth()} label:{Label("重新检查",systemImage:"arrow.clockwise")}.buttonStyle(.plain).foregroundStyle(accent)}
            }
            ScrollView {
                LazyVStack(alignment:.leading,spacing:8) {
                    if m.environmentPage==1 { authorization } else if m.environmentPage==2 { repairs } else {overview}
                }.cellPadding()
            }.id(m.environmentPage)
            Divider()
            HStack {
                if after && m.environmentPage==2,let patch=m.health?.repair,patch.count>0 {
                    Button("核对并修复 \(patch.count) 处路径") {m.fixPaths()}.buttonStyle(SmallButton())
                } else {Text("未运行插件或外部命令。未核实不代表缺失。").font(.system(size:12)).foregroundStyle(muted)}
                Spacer();Button("完成") {m.showEnvironment=false}.buttonStyle(SmallButton()).keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width:660,height:526).foregroundStyle(ink).background(surface)
    }
}
