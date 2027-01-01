import SwiftUI
import ImageIO
import Compression

// Deliberately no WebView, Quick Look providers, linked objects, attachment
// fetching, Office automation, or NSWorkspace. The preview consumes bytes only.
struct DocumentPreview:View {
    let file:URL
    @StateObject private var model=PreviewLoader()
    var body:some View {
        VStack(spacing:9) {
            if let result=model.result {
                if let image=result.image {
                    Image(decorative:image,scale:1).resizable().interpolation(.high).scaledToFit()
                        .accessibilityLabel("静态文档预览").frame(maxWidth:.infinity,maxHeight:.infinity)
                } else if let text=result.text {
                    ScrollView {
                        Text(verbatim:text).font(.system(size:13)).textSelection(.enabled).lineSpacing(4)
                            .frame(maxWidth:.infinity,alignment:.leading).padding(8)
                    }.id(file)
                } else {
                    Text("此文件暂不支持安全预览，请导出后使用可信应用查看。")
                        .foregroundStyle(.secondary).frame(maxWidth:.infinity,maxHeight:.infinity)
                }
                HStack {
                    Text(result.caption).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    if result.pages>1 {
                        Button("上一页") {model.load(file,page:result.page-1)}.disabled(result.page<=1)
                        Text("\(result.page) / \(result.pages)").font(.caption).monospacedDigit()
                        Button("下一页") {model.load(file,page:result.page+1)}.disabled(result.page>=result.pages)
                    }
                }
            } else {Text("正在生成本地预览…").foregroundStyle(.secondary).frame(maxWidth:.infinity,maxHeight:.infinity)}
        }.onAppear {model.load(file)}.onChange(of:file) {model.load($0)}.onDisappear {model.reset()}
    }
}

private final class PreviewLoader:ObservableObject {
    @Published var result:DocumentPage?
    private var token=UUID()
    func reset() {token=UUID();result=nil}
    func load(_ file:URL,page:Int=1) {
        reset();let id=token
        DispatchQueue.global(qos:.userInitiated).async { [weak self] in
            let page=DocumentPage.read(file,page:page)
            DispatchQueue.main.async { [weak self] in
                if self?.token==id {self?.result=page}
            }
        }
    }
}

struct DocumentPage {
    var image:CGImage?=nil, text:String?=nil
    var caption:String="只读预览 · 不支持此格式、已加密或超过预览限制"
    var page:Int=1, pages:Int=1
    static func read(_ file:URL,page:Int=1) -> Self {
        let ext=file.pathExtension.lowercased()
        let text=["txt","md","csv","tsv","rst","log","swift","py","js","ts","json","jsonl","toml","yml","yaml","xml","html","css","sql","sh"].contains(ext)
        let image=["jpg","jpeg","png","gif","webp","bmp","heic","heif","tif","tiff"].contains(ext)
        // Attachments are sometimes stored by content id without a suffix.
        let attachment=ext.isEmpty && file.lastPathComponent.count==64 && file.lastPathComponent.allSatisfy(\.isHexDigit)
        let office=["docx","xlsx","pptx"].contains(ext)
        guard file.isFileURL,text || image || office || attachment || ext=="pdf",!file.lastPathComponent.lowercased().hasPrefix(".env"),
              !["auth.json","oauth_creds.json",".credentials.json",".credentials.yaml","relay-device-credentials.json"].contains(file.lastPathComponent.lowercased()) else {return Self()}
        let fd=open(file.path,O_RDONLY|O_NONBLOCK|O_NOFOLLOW_ANY|O_CLOEXEC)
        guard fd>=0 else {return Self()}
        let handle=FileHandle(fileDescriptor:fd,closeOnDealloc:true);defer {try? handle.close()}
        var st=stat()
        guard fstat(fd,&st)==0,st.st_mode & S_IFMT==S_IFREG,st.st_nlink==1,st.st_size>0,text || st.st_size<=48*1024*1024 else {return Self()}
        let amount=text ? min(128*1024,Int(st.st_size)):Int(st.st_size)
        guard let bytes=try? handle.read(upToCount:amount),bytes.count==amount else {return Self()}
        if text {
            guard !bytes.contains(0) else {return Self()}
            return Self(text:String(decoding:bytes,as:UTF8.self),caption:st.st_size>amount ? "文本节选 · 前 128 KiB":"纯文本 · 只读")
        }
        let pdfHeader=bytes.starts(with:"%PDF-".utf8),zipHeader=bytes.starts(with:[80,75,3,4])
        if image || (attachment && !pdfHeader && !zipHeader) {
            guard let source=CGImageSourceCreateWithData(bytes as CFData,nil),
                  let props=CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [String:Any],
                  let w=props[kCGImagePropertyPixelWidth as String] as? Int,let h=props[kCGImagePropertyPixelHeight as String] as? Int,
                  w>0,h>0,w<=32000,h<=32000,w*h<=80_000_000 else {return Self()}
            let options=[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:1800] as CFDictionary
            guard let cg=CGImageSourceCreateThumbnailAtIndex(source,0,options) else {return Self()}
            return Self(image:cg,caption:"静态图片 · \(w) × \(h)")
        }
        if ext=="pdf" || (attachment && pdfHeader) {
            guard let provider=CGDataProvider(data:bytes as CFData),let pdf=CGPDFDocument(provider),!pdf.isEncrypted,
                  page>0,page<=pdf.numberOfPages,let item=pdf.page(at:page) else {return Self()}
            let box=item.getBoxRect(.cropBox)
            guard box.width.isFinite,box.height.isFinite,box.width>0,box.height>0,box.width<100000,box.height<100000 else {return Self()}
            let target=CGRect(x:0,y:0,width:1400,height:900)
            guard let context=CGContext(data:nil,width:1400,height:900,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else {return Self()}
            context.setFillColor(CGColor(gray:1,alpha:1));context.fill(target)
            context.concatenate(item.getDrawingTransform(.cropBox,rect:target,rotate:0,preserveAspectRatio:true));context.drawPDFPage(item)
            guard let cg=context.makeImage() else {return Self()}
            return Self(image:cg,caption:"PDF · 仅绘制页面，不打开链接",page:page,pages:pdf.numberOfPages)
        }
        guard let xml=OfficeContent(bytes) else {return Self()}
        for format in attachment ? ["docx","xlsx","pptx"]:[ext] {
            if let result=xml.preview(ext:format,page:page) {return result}
        }
        return Self()
    }
}

// Read only the requested XML members, without materializing any ZIP paths.
// Ignore all formulas, relationships, external targets and executable content.
private struct OfficeContent {
    private struct Part {let at:Int,packed:Int,raw:Int,method:Int}
    private var parts=[String:Part]()
    private let bytes:Data
    init?(_ bytes:Data) {
        self.bytes=bytes
        func u16(_ i:Int)->Int {Int(bytes[i]) | (Int(bytes[i+1])<<8)}
        func u32(_ i:Int)->Int {u16(i) | (u16(i+2)<<16)}
        guard bytes.count>=22,let end=bytes.range(of:Data([80,75,5,6]),options:.backwards, in:max(0,bytes.count-65557)..<bytes.count)?.lowerBound,
              end+22<=bytes.count,end+22+u16(end+20)==bytes.count,u16(end+4)==0,u16(end+6)==0 else {return nil}
        let count=u16(end+10);var p=u32(end+16)
        guard (1...8192).contains(count),u16(end+8)==count,p+u32(end+12)==end else {return nil}
        for _ in 0..<count {
            guard p+46<=end,u32(p)==0x02014b50 else {return nil}
            let n=u16(p+28),next=p+46+n+u16(p+30)+u16(p+32)
            guard next<=end else {return nil}
            defer {p=next}
            guard n<=260,let key=String(data:bytes[(p+46)..<(p+46+n)],encoding:.utf8),key.hasSuffix(".xml"),
                  key=="word/document.xml" || key=="xl/sharedStrings.xml" || key.hasPrefix("xl/worksheets/sheet") || key.hasPrefix("ppt/slides/slide") else {continue}
            let off=u32(p+42),packed=u32(p+20),raw=u32(p+24),method=u16(p+10)
            guard parts[key]==nil,off+30+n<=end,u32(off)==0x04034b50,u16(off+26)==n,
                  bytes[(off+30)..<(off+30+n)]==bytes[(p+46)..<(p+46+n)],method==u16(off+8),u16(off+6)&1==0 else {return nil}
            let start=off+30+n+u16(off+28)
            guard start+packed<=end else {return nil}
            parts[key]=Part(at:start,packed:packed,raw:raw,method:method)
        }
        guard p==end else {return nil}
    }
    private func read(_ name:String) -> Data? {
        guard let part=parts[name],part.raw>0,part.raw<=8*1024*1024,part.packed>0 else {return nil}
        let source=bytes.subdata(in:part.at..<(part.at+part.packed))
        if part.method==0 {return part.packed==part.raw ? source:nil}
        guard part.method==8 else {return nil}
        var output=Data(count:part.raw+1)
        let count=output.withUnsafeMutableBytes {dst in source.withUnsafeBytes {src in
            compression_decode_buffer(dst.bindMemory(to:UInt8.self).baseAddress!,dst.count,src.bindMemory(to:UInt8.self).baseAddress!,src.count,nil,COMPRESSION_ZLIB)
        }}
        guard count==part.raw else {return nil}
        output.count=count;return output
    }
    func preview(ext:String,page:Int) -> DocumentPage? {
        let names:[String]
        if ext=="docx" {names=["word/document.xml"]}
        else {
            let prefix=ext=="xlsx" ? "xl/worksheets/sheet":"ppt/slides/slide"
            names=parts.keys.filter { $0.hasPrefix(prefix) && Int($0.dropFirst(prefix.count).dropLast(4)) != nil }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        }
        guard page>=1,page<=names.count,let data=read(names[page-1]) else {return nil}
        var strings=[String]()
        if ext=="xlsx",parts["xl/sharedStrings.xml"] != nil {
            guard let data=read("xl/sharedStrings.xml"),let parsed=OfficeText.parse(data,format:"shared") else {return nil}
            strings=parsed.entries
        }
        guard let parsed=OfficeText.parse(data,format:ext,strings:strings),!parsed.content.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {return nil}
        let kind=ext=="docx" ? "Word 正文" : ext=="xlsx" ? "Excel 单元格":"幻灯片文字"
        return DocumentPage(text:String(decoding:parsed.content.utf8.prefix(128*1024),as:UTF8.self),caption:kind+" · 仅文字节选，非原版式；不运行宏或公式",page:page,pages:names.count)
    }
}

private final class OfficeText:NSObject,XMLParserDelegate {
    private let format:String,strings:[String]
    private var capture:String?,text="",cellType="",entry="",storedBytes=0,full=false
    private(set) var content="",entries=[String]()
    private init(_ format:String,_ strings:[String]) {self.format=format;self.strings=strings}
    static func parse(_ data:Data,format:String,strings:[String]=[]) -> OfficeText? {
        guard !data.contains(0),!data.contains(0xff),!data.contains(0xfe),String(data:data,encoding:.utf8) != nil,
              data.range(of:Data("<!DOCTYPE".utf8))==nil,data.range(of:Data("<!ENTITY".utf8))==nil else {return nil}
        let reader=OfficeText(format,strings),parser=XMLParser(data:data)
        parser.shouldResolveExternalEntities=false;parser.externalEntityResolvingPolicy = .never
        parser.shouldProcessNamespaces=true;parser.delegate=reader
        return parser.parse() || reader.full ? reader:nil
    }
    func parser(_ parser:XMLParser,didStartElement name:String,namespaceURI:String?,qualifiedName:String?,attributes attrs:[String:String]) {
        if name=="c" {cellType=attrs["t"] ?? ""}
        if name=="si" {entry=""}
        if name=="t" || (format=="xlsx" && name=="v") {capture=name;text=""}
    }
    func parser(_ parser:XMLParser,foundCharacters string:String) {
        if capture != nil {text+=string}
    }
    func parser(_ parser:XMLParser,didEndElement name:String,namespaceURI:String?,qualifiedName:String?) {
        if name==capture {
            if format=="shared" {entry+=text}
            else if name=="v" && cellType=="s" {
                if let index=Int(text),strings.indices.contains(index) {content+=strings[index]} else {content+="[…]"}
            } else {content+=text}
            capture=nil;text=""
        }
        if format=="shared" && name=="si" {entries.append(entry);storedBytes+=entry.utf8.count}
        if name=="p" || name=="row" || name=="br" {content+="\n"}
        if name=="c" || name=="tab" {content+="\t"}
        if content.utf8.count>128*1024 || entries.count>50_000 || storedBytes>4*1024*1024 {full=true;parser.abortParsing()}
    }
}
