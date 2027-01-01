import SwiftUI

struct MotionDeck:View {
    @ObservedObject var m:Model
    private var mode:MigrationMode {m.motionMode}
    private func stepper(_ delta:Int) -> some View {
        Button {
            let count=MigrationMode.allCases.count
            m.illustration=MigrationMode(rawValue:(mode.rawValue+count+delta)%count)
        } label: {
            Image(systemName:delta<0 ? "chevron.left":"chevron.right").font(.system(size:11,weight:.bold))
                .frame(width:26,height:26).enamel(.card,13,1.4).contentShape(Circle())
        }.buttonStyle(.plain).foregroundStyle(accent).help(delta<0 ? "上一种迁移动画":"下一种迁移动画")
    }
    var body:some View {
        VStack(spacing:0) {
            Divider().padding(.horizontal,21).padding(.bottom,8)
            HStack {
                stepper(-1); Spacer()
                Menu {
                    Button("跟随当前步骤") { m.illustration=nil }
                    Divider()
                    ForEach(MigrationMode.allCases,id:\.rawValue) { choice in
                        Button {m.illustration=choice} label: {
                            if choice == mode { Label(choice.title,systemImage:"checkmark") } else {Text(choice.title)}
                        }
                    }
                } label: { Text(mode.title).font(.system(size:13,weight:.semibold)).foregroundStyle(ink) }
                .menuStyle(.borderlessButton).fixedSize().help("选择演示动画，不改变备份设置")
                Spacer();stepper(1)
            }.padding(.horizontal,19)
            MotionView(mode:mode,previewPhase:m.motionPhase).frame(width:222,height:99).accessibilityLabel(mode.caption)
            HStack(spacing:5) {
                ForEach(MigrationMode.allCases,id:\.rawValue) { item in
                    Capsule().fill(item==mode ? accent:muted.opacity(0.36)).frame(width:item==mode ? 14:5,height:5)
                }
            }.padding(.top,5)
        }.padding(.bottom,15).frame(width:236)
    }
}
