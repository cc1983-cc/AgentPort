import SwiftUI
import AppKit

struct LibraryView:View {
    @ObservedObject var m:Model
    var forMerge=false
    private var atApp:Bool { m.libraryFolder.path==bundle.deletingLastPathComponent().path }
    private var location:some View {
        HStack(spacing:13) {
            Text("\(m.backups.count) 份备份").font(.headline)
            Text(atApp ? "应用所在目录" : m.libraryFolder.lastPathComponent).lineLimit(1).truncationMode(.middle).foregroundStyle(muted).help(m.libraryFolder.path)
            Spacer(minLength:4)
            if !atApp { Button("回到应用目录") { m.reloadLibrary(bundle.deletingLastPathComponent()) } }
            Button { m.chooseLibraryFolder() } label: { Label("切换目录",systemImage:"folder") }
            Button { m.reloadLibrary() } label: { Label("刷新",systemImage:"arrow.clockwise") }.disabled(m.listing)
        }.buttonStyle(.plain).foregroundStyle(accent).font(.system(size:12,weight:.medium))
    }
    private func row(_ item:BackupItem) -> some View {
        let active = !forMerge && m.archive?.path==item.file.path
        let used = forMerge && m.flow.sources.contains { $0.file.path==item.file.path }
        return Button {
            if forMerge { m.useForMerge(item.file) }
            else if !active { m.choose(item.file) }
        } label: {
            HStack(spacing:13) {
                Image(systemName:item.validHeader ? "doc.zipper":"exclamationmark.triangle")
                    .font(.system(size:20,weight:.medium)).foregroundStyle(item.validHeader ? accent:caution)
                    .frame(width:40,height:40).enamel(.card,12,2)
                VStack(alignment:.leading,spacing:5) {
                    Text(item.title).font(.system(size:14,weight:.semibold)).lineLimit(1).truncationMode(.middle)
                    HStack(spacing:8) {
                        Text(item.timestamp).monospacedDigit()
                        Text("·");Text(item.size);Text("·");Text(item.format)
                    }.font(.system(size:11)).foregroundStyle(muted).lineLimit(1)
                }.frame(maxWidth:.infinity,alignment:.leading)
                if !item.validHeader { Text("无法识别").foregroundStyle(caution) }
                else if forMerge { Text(used ? "已添加":"选择").foregroundStyle(used ? muted:accent) }
                else { Tick(selected:active) }
            }.padding(.horizontal,14).frame(height:62).contentShape(Rectangle()).enamel(active ? .picked:.card,15,2)
        }.buttonStyle(.plain).disabled(!item.validHeader || used || m.listing).help(item.file.path).accessibilityValue(active ? "已选择":"")
    }
    private var empty:some View {
        VStack(spacing:12) {
            Image(systemName:"externaldrive").font(.system(size:32)).foregroundStyle(accent)
            Text(m.listing ? "正在查找备份…" : m.libraryError.isEmpty ? "这里还没有 AgentPort 备份" : m.libraryError).font(.headline)
            Text("把备份放在应用旁，或切换到存放备份的文件夹。").foregroundStyle(muted)
            if !forMerge { Button("创建备份") {m.reset();m.restore=false}.buttonStyle(SmallButton()) }
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            location
            if m.backups.isEmpty { empty }
            else {
                ScrollViewReader { reader in
                    ScrollView {
                        LazyVStack(spacing:10) { ForEach(m.backups) { item in row(item).id(item.file) } }.cellPadding()
                    }.onChange(of:m.archive) { file in if !forMerge,let file { reader.scrollTo(file) } }
                }
            }
            if !forMerge {
                if let selected=m.archive {
                    HStack(spacing:9) {
                        Image(systemName:"lock.fill").foregroundStyle(accent)
                        Text(selected.lastPathComponent).lineLimit(1).truncationMode(.middle).help(selected.path).font(.system(size:11)).foregroundStyle(muted)
                        Spacer(minLength:2)
                        Button("只校验") {m.verifyOnly()}.buttonStyle(SmallButton()).disabled(m.listing || m.pass.isEmpty).help("校验压缩包、密码、所有加密块和清单，不展开到客户端，也不比对本机")
                        Button("添加多个备份…") { let pass=m.pass;m.useForMerge(selected);m.flow.password=pass }.buttonStyle(SmallButton()).disabled(m.listing)
                    }
                }
                SecureField("输入密码，查看会话、任务和文件",text:$m.pass).input().disabled(m.archive == nil || m.listing).onSubmit { if m.step==0 && m.restore { m.advance() } }
                if m.checkedArchive != nil && m.checkedArchive==m.archive {
                    Label(m.checkSummary,systemImage:"checkmark.shield.fill").font(.caption).foregroundStyle(success)
                } else {
                    Text("浏览需临时展开整个包。若打不开，可先输密码点「只校验」，不写入客户端。").font(.caption).foregroundStyle(muted)
                }
            }
        }.foregroundStyle(ink)
    }
}
struct MergeLibrary:View {
    @ObservedObject var m:Model
    var body:some View {
        VStack(alignment:.leading,spacing:15) {
            HStack { Text("从备份库选择来源").font(.title2.bold());Spacer();Button("取消") {m.showLibrary=false}.keyboardShortcut(.cancelAction) }
            LibraryView(m:m,forMerge:true)
            Text("列表按包名和文件信息展示，解锁后才会校验真实内容。").font(.caption).foregroundStyle(muted)
        }.padding(24).frame(width:610,height:455).foregroundStyle(ink).background(surface)
    }
}
