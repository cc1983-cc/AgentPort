import Foundation

// Discovery is only a hint. Never trust a filename, ZIP header, or metadata for
// restore: the chosen file goes through full ZIP validation and authenticated read.
struct BackupItem: Identifiable, Equatable {
    let file:URL, bytes:Int64, modified:Date, date:Date, title:String, timestamp:String, format:String
    let validHeader:Bool
    var id:URL { file }
    var size:String { ByteCountFormatter.string(fromByteCount:bytes,countStyle:.file) }
    private static func payload(_ file:URL, zip:Bool) -> String? {
        let fd = open(file.path,O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var s=stat();guard fstat(fd,&s)==0,s.st_mode & S_IFMT == S_IFREG else { return nil }
        var prefix=[UInt8](repeating:0,count:1100)
        let n=read(fd,&prefix,1100)
        let magic=Array("APORT001".utf8)
        if !zip { return n>=40 && prefix.starts(with:magic) ? file.lastPathComponent:nil }
        guard n>=30, prefix.starts(with:[80,75,3,4]),prefix[8]==0,prefix[9]==0 else { return nil }
        let length=Int(prefix[26])+Int(prefix[27])*256, extra=Int(prefix[28])+Int(prefix[29])*256
        let offset=30+length+extra
        guard length>0,length<=1024,offset+40<=n,prefix[offset...].starts(with:magic),
              let name=String(bytes:prefix[30..<(30+length)],encoding:.utf8),safeName(name),name.hasSuffix(".aport") else { return nil }
        return name
    }
    static func scan(_ folder:URL) throws -> [BackupItem] {
        let files=try fm.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil,options:.skipsHiddenFiles)
        let fmt=DateFormatter();fmt.locale=Locale(identifier:"en_US_POSIX");fmt.dateFormat="yyyy-MM-dd_HH-mm-ss";fmt.isLenient=false
        let display=DateFormatter();display.locale=fmt.locale;display.dateFormat="yyyy-MM-dd  HH:mm:ss"
        let tag="AgentPort_备份_"
        let known=Set(products.map { $0.id=="dsh" ? "DSH":$0.name.replacingOccurrences(of:" ",with:"") } + ["含工作区","附加目录"])
        var list=[BackupItem]()
        for file in files {
            let ext=file.pathExtension.lowercased(), zip=ext=="zip"
            guard (zip || ext=="aport"), let st=try? info(file),st.st_mode & S_IFMT == S_IFREG else { continue }
            let inner=payload(file,zip:zip)
            guard inner != nil || file.lastPathComponent.hasPrefix(tag) else { continue }
            let modified=Date(timeIntervalSince1970:Double(st.st_mtimespec.tv_sec)+Double(st.st_mtimespec.tv_nsec)/1e9)
            var date=modified, timestamp="修改于 "+display.string(from:modified), title=file.deletingPathExtension().lastPathComponent
            let original=inner?.hasPrefix(tag)==true ? String(inner!.dropLast(6)) : title
            if original.hasPrefix(tag) {
                let suffix=original.dropFirst(tag.count), stamp=String(suffix.prefix(19))
                let labels=suffix.dropFirst(20).split(separator:"_").first?.split(separator:"+").map(String.init) ?? []
                if suffix.dropFirst(19).first=="_",let parsed=fmt.date(from:stamp),fmt.string(from:parsed)==stamp,!labels.isEmpty,labels.allSatisfy(known.contains) {
                    date=parsed; timestamp=display.string(from:parsed); title=labels.joined(separator:" · ")
                }
            }
            let clean=String(title.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) && !(0x202A...0x202E).contains($0.value) && !(0x2066...0x2069).contains($0.value) })
            let kind = !zip ? "APORT" : inner?.hasPrefix(tag)==true ? "ZIP" : "旧版 ZIP"
            list.append(BackupItem(file:file,bytes:st.st_size,modified:modified,date:date,title:clean,timestamp:timestamp,format:kind,validHeader:inner != nil))
        }
        return list.sorted { a,b in
            if a.date != b.date { return a.date>b.date }
            if a.modified != b.modified { return a.modified>b.modified }
            return a.file.path>b.file.path
        }
    }
}
