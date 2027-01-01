import Foundation

// Build this helper against an older engine only, not the release binary.
@main struct LegacyFixture {
    static func main() throws {
        let root = URL(fileURLWithPath:CommandLine.arguments[1])
        let src = root.child("Original")
        try fm.createDirectory(at:src.child(".dsh/sessions"),withIntermediateDirectories:true)
        try Data("旧版模拟会话".utf8).write(to:src.child(".dsh/sessions/example.json"))
        #if OLD11
        _ = try pack(discover(src),home:src,output:root.child("legacy.aport"),password:"fixture-only",progress:{ _ in })
        #if OLD17
        let app=root.child("AgentPort.app")
        try mkdirPrivate(app)
        _=try makeDelivery(discover(src),home:src,parent:root,app:app,password:"fixture-only",progress:{_ in})
        #endif
        #else
        _ = try pack(discover(src),home:src,output:root.child("legacy.aport"),password:"fixture-only",progress:{ _,_ in })
        #endif
    }
}
