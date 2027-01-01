import Foundation
import AVFoundation
import CoreGraphics
import CoreText
import CoreVideo

private let width = 1440, height = 810, fps: Int32 = 60, span = 240
private struct MovieError: Error, CustomStringConvertible {
    let description:String
    init(_ message:String) {description = message}
}

private func color(_ value:Int) -> CGColor {
    CGColor(red:CGFloat((value >> 16) & 255)/255,green:CGFloat((value >> 8) & 255)/255,
            blue:CGFloat(value & 255)/255,alpha:1)
}

// Core Text uses an upward baseline; restore the top-left drawing transform
// before rendering the same artwork as the native application.
private func label(_ ctx:CGContext, _ text:String, _ x:CGFloat, _ baseline:CGFloat,
                   _ size:CGFloat, _ rgb:Int, chinese:Bool = false) {
    let face = chinese ? "PingFangSC-Semibold":"AvenirNext-DemiBold"
    let font = CTFontCreateWithName(face as CFString,size,nil)
    let string = NSAttributedString(string:text,attributes:[
        NSAttributedString.Key(kCTFontAttributeName as String):font,
        NSAttributedString.Key(kCTForegroundColorAttributeName as String):color(rgb)])
    ctx.saveGState();defer {ctx.restoreGState()}
    ctx.translateBy(x:x,y:baseline);ctx.scaleBy(x:1,y:-1)
    ctx.textMatrix = .identity;ctx.textPosition = .zero
    CTLineDraw(CTLineCreateWithAttributedString(string),ctx)
}

private func render(_ buffer:CVPixelBuffer, _ frame:Int, _ modes:[MigrationMode]) throws {
    let mode=modes[frame/span]
    guard CVPixelBufferLockBaseAddress(buffer,[]) == kCVReturnSuccess else {throw MovieError("Pixel buffer lock")}
    defer {CVPixelBufferUnlockBaseAddress(buffer,[])}
    let flags = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
    guard let ctx=CGContext(data:CVPixelBufferGetBaseAddress(buffer),width:width,height:height,bitsPerComponent:8,
                            bytesPerRow:CVPixelBufferGetBytesPerRow(buffer),space:CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo:flags) else {throw MovieError("BGRA canvas")}
    ctx.translateBy(x:0,y:CGFloat(height));ctx.scaleBy(x:1,y:-1)
    ctx.setFillColor(color(0x153C46));ctx.fill(CGRect(x:0,y:0,width:width,height:height))
    label(ctx,"AgentPort",64,97,43,0x62E5D5)
    label(ctx,"/",298,97,41,0x77A8AA)
    label(ctx,String(format:"%02d · ",frame/span+1)+mode.title,352,97,41,0xF2FFFB,chinese:true)
    ctx.setFillColor(color(0x225059))
    ctx.addPath(CGPath(roundedRect:CGRect(x:1200,y:44,width:176,height:64),cornerWidth:32,cornerHeight:32,transform:nil));ctx.fillPath()
    label(ctx,"60 FPS",1238,87,30,0xFFE5A9)
    ctx.setFillColor(color(0x315B63));ctx.fill(CGRect(x:64,y:145,width:1312,height:2))
    let size = CGSize(width:1364,height:1364.0*105/236)
    ctx.translateBy(x:38,y:165)
    paintReel(ctx,size:size,mode:mode,previous:frame<span ? nil:modes[frame/span-1],phase:Double(frame%span)/Double(span),dark:true)
}

private func encode(_ output:URL, _ modes:[MigrationMode]) async throws {
    let writer=try AVAssetWriter(outputURL:output,fileType:.mp4)
    writer.shouldOptimizeForNetworkUse=true
    let compression:[String:Any]=[AVVideoProfileLevelKey:AVVideoProfileLevelH264HighAutoLevel,
        AVVideoAverageBitRateKey:8_000_000,AVVideoExpectedSourceFrameRateKey:fps,
        AVVideoMaxKeyFrameIntervalKey:60, AVVideoAllowFrameReorderingKey:false]
    let input=AVAssetWriterInput(mediaType:.video,outputSettings:[AVVideoCodecKey:AVVideoCodecType.h264,
        AVVideoWidthKey:width,AVVideoHeightKey:height,AVVideoCompressionPropertiesKey:compression])
    input.expectsMediaDataInRealTime=false
    input.mediaTimeScale=fps
    let adapter=AVAssetWriterInputPixelBufferAdaptor(assetWriterInput:input,sourcePixelBufferAttributes:[
        kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String:width,kCVPixelBufferHeightKey as String:height,
        kCVPixelBufferCGImageCompatibilityKey as String:true,kCVPixelBufferCGBitmapContextCompatibilityKey as String:true])
    guard writer.canAdd(input) else {throw MovieError("H.264 encoder unavailable")}
    writer.add(input)
    guard writer.startWriting() else {throw writer.error ?? MovieError("Writer failed to start")}
    writer.startSession(atSourceTime:.zero)
    guard let pool=adapter.pixelBufferPool else {throw MovieError("No output pixel buffer pool")}
    let count=modes.count*span
    for frame in 0..<count {
        let deadline=Date(timeIntervalSinceNow:20)
        while !input.isReadyForMoreMediaData {
            guard writer.status == .writing && Date()<deadline else {throw writer.error ?? MovieError("Encoder stalled")}
            try await Task.sleep(nanoseconds:1_000_000)
        }
        try autoreleasepool {
            var scratch:CVPixelBuffer?
            guard CVPixelBufferPoolCreatePixelBuffer(nil,pool,&scratch)==kCVReturnSuccess,let buffer=scratch else {throw MovieError("Pixel buffer allocation")}
            try render(buffer,frame,modes)
            guard adapter.append(buffer,withPresentationTime:CMTime(value:Int64(frame),timescale:fps)) else {throw writer.error ?? MovieError("Append failed at frame \(frame)")}
        }
    }
    input.markAsFinished();writer.endSession(atSourceTime:CMTime(value:Int64(count),timescale:fps))
    await writer.finishWriting()
    guard writer.status == .completed else {throw writer.error ?? MovieError("Writer did not finish")}
}

private func verify(_ url:URL) async throws {
    let asset=AVURLAsset(url:url)
    let tracks=try await asset.loadTracks(withMediaType:.video)
    guard tracks.count==1,let track=tracks.first,try await asset.loadTracks(withMediaType:.audio).isEmpty else {throw MovieError("Track count")}
    let rate=try await track.load(.nominalFrameRate),duration=try await asset.load(.duration)
    guard abs(rate-60)<0.001, abs(duration.seconds-20)<0.0001 else {throw MovieError("Duration or frame rate: \(duration.seconds) / \(rate)")}
    let reader=try AVAssetReader(asset:asset)
    let output=AVAssetReaderTrackOutput(track:track,outputSettings:[kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA])
    output.alwaysCopiesSampleData=false
    guard reader.canAdd(output) else {throw MovieError("Decoder unavailable")}
    reader.add(output)
    guard reader.startReading() else {throw reader.error ?? MovieError("Reader failed to start")}
    var count=0
    while let sample=output.copyNextSampleBuffer() {
        guard let image=CMSampleBufferGetImageBuffer(sample),CVPixelBufferGetWidth(image)==width,CVPixelBufferGetHeight(image)==height,
              CMTimeCompare(CMSampleBufferGetPresentationTimeStamp(sample),CMTime(value:Int64(count),timescale:fps))==0 else {throw MovieError("Unexpected resolution or time at frame \(count)")}
        count += 1
    }
    guard reader.status == .completed,count==1200 else {throw reader.error ?? MovieError("Incomplete decode: \(count)")}
    print("PASS H.264 MP4 \(width)×\(height) · 60 fps · 20 s · \(count) decoded frames at exact 1/60 s intervals · no audio")
}

@main struct Movie {
    static func main() async {
        do {
            guard CommandLine.arguments.count==2 else {throw MovieError("Usage: Movie OUTPUT.mp4")}
            var reel=Reel()
            let modes=(0..<5).map { i in reel.advance(to:Double(i)*4);return reel.current }
            guard modes.count==5 else {throw MovieError("Expected five migration modes")}
            let path=URL(fileURLWithPath:CommandLine.arguments[1]);let fm=FileManager.default
            let tmp=path.deletingLastPathComponent().appendingPathComponent(".AgentPort-movie-"+UUID().uuidString+".mp4")
            defer {if tmp.lastPathComponent.hasPrefix(".AgentPort-movie-") {try? fm.removeItem(at:tmp)}}
            try encodeAndVerifyMessage(modes)
            try await encode(tmp,modes);try await verify(tmp)
            if fm.fileExists(atPath:path.path) { _=try fm.replaceItemAt(path,withItemAt:tmp) }
            else {try fm.moveItem(at:tmp,to:path)}
        } catch {print("FAILED",error);exit(1)}
    }
    static func encodeAndVerifyMessage(_ modes:[MigrationMode]) throws {
        print("4s × 5:",modes.map(\.title).joined(separator:" / "))
    }
}
