// Original WindowNest filled file icons, MIT. No borrowed brand logos or
// third-party icon geometry. Render offline; the app only decodes cached PNGs.
// Run from project root: xcrun swift Scripts/render_file_icons.swift [output-dir]
import AppKit
import Foundation

let root=URL(fileURLWithPath:FileManager.default.currentDirectoryPath)
let output=CommandLine.arguments.count>1 ? URL(fileURLWithPath:CommandLine.arguments[1]) : root.appendingPathComponent("Resources/FileTypeIcons")
try FileManager.default.createDirectory(at:output,withIntermediateDirectories:true)
struct Style { let kind:String;let hex:Int }
func color(_ hex:Int)->NSColor { NSColor(srgbRed:CGFloat((hex>>16)&255)/255,green:CGFloat((hex>>8)&255)/255,blue:CGFloat(hex&255)/255,alpha:1) }
func rect(_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ h:CGFloat,_ radius:CGFloat=0)->NSBezierPath {
    NSBezierPath(roundedRect:NSRect(x:x,y:y,width:w,height:h),xRadius:radius,yRadius:radius)
}
func fill(_ path:NSBezierPath,_ color:NSColor) { color.setFill();path.fill() }
func polygon(_ points:[NSPoint])->NSBezierPath { let p=NSBezierPath();p.move(to:points[0]);for point in points.dropFirst(){p.line(to:point)};p.close();return p }
func shadow(_ draw:()->Void) {
    NSGraphicsContext.saveGraphicsState()
    let shadow=NSShadow();shadow.shadowColor=NSColor.black.withAlphaComponent(0.18);shadow.shadowBlurRadius=4;shadow.shadowOffset=NSSize(width:0,height:-2);shadow.set()
    draw();NSGraphicsContext.restoreGraphicsState()
}
func gradient(_ path:NSBezierPath,_ base:NSColor,_ light:CGFloat=0.13) {
    NSGradient(starting:base.blended(withFraction:0.08,of:.black)!,ending:base.blended(withFraction:light,of:.white)!)!.draw(in:path,angle:90)
}
func glyph(_ kind:String) {
    let white=NSColor.white.withAlphaComponent(0.96)
    switch kind {
    case "pdf": fill(polygon([NSPoint(x:35,y:34),NSPoint(x:61,y:34),NSPoint(x:61,y:58),NSPoint(x:52,y:68),NSPoint(x:35,y:68)]),white)
    case "text":
        fill(rect(31,59,34,4,2),white);fill(rect(31,49,28,4,2),white);fill(rect(31,39,34,4,2),white)
    case "sheet":
        for row in 0..<2 { for col in 0..<2 { fill(rect(31+CGFloat(col)*19,40+CGFloat(row)*15,15,11,1.7),white) } }
    case "slides":
        fill(rect(31,40,8,16,2),white);fill(rect(44,40,8,25,2),white);fill(rect(57,40,8,20,2),white)
    case "image":
        fill(NSBezierPath(ovalIn:NSRect(x:56,y:59,width:9,height:9)),white)
        fill(polygon([NSPoint(x:29,y:39),NSPoint(x:42,y:59),NSPoint(x:51,y:47),NSPoint(x:58,y:55),NSPoint(x:69,y:39)]),white)
    case "code":
        fill(polygon([NSPoint(x:42,y:65),NSPoint(x:29,y:52),NSPoint(x:42,y:39),NSPoint(x:47,y:44),NSPoint(x:39,y:52),NSPoint(x:47,y:60)]),white)
        fill(polygon([NSPoint(x:54,y:65),NSPoint(x:67,y:52),NSPoint(x:54,y:39),NSPoint(x:49,y:44),NSPoint(x:57,y:52),NSPoint(x:49,y:60)]),white)
    case "audio":
        fill(rect(37,44,5,23,1),white);fill(rect(59,47,5,24,1),white)
        fill(polygon([NSPoint(x:37,y:62),NSPoint(x:64,y:66),NSPoint(x:64,y:73),NSPoint(x:37,y:69)]),white)
        fill(NSBezierPath(ovalIn:NSRect(x:28,y:38,width:14,height:10)),white);fill(NSBezierPath(ovalIn:NSRect(x:50,y:41,width:14,height:10)),white)
    case "video": fill(polygon([NSPoint(x:38,y:38),NSPoint(x:38,y:68),NSPoint(x:64,y:53)]),white)
    case "archive":
        for i in 0..<5 { fill(rect(i%2==0 ? 43 : 49,43+CGFloat(i)*5,7,4,0.7),white) }
        fill(rect(44,34,10,7,2),white)
    case "book":
        fill(rect(29,40,17,26,3),white);fill(rect(49,40,17,26,3),white)
    case "design": fill(polygon([NSPoint(x:48,y:68),NSPoint(x:65,y:52),NSPoint(x:48,y:36),NSPoint(x:31,y:52)]),white)
    default: fill(rect(31,55,34,5,2.5),white);fill(rect(31,43,25,5,2.5),white)
    }
}
func style(_ ext:String)->Style {
    switch ext {
    case "pdf":return Style(kind:"pdf",hex:0xE34C4B)
    case "doc","docx":return Style(kind:"text",hex:0x3478EF)
    case "xls","xlsx","csv":return Style(kind:"sheet",hex:0x299C68)
    case "ppt","pptx","key":return Style(kind:"slides",hex:0xE68137)
    case "jpg","bmp","heic","tiff":return Style(kind:"image",hex:0xC8933C)
    case "png","image","svg":return Style(kind:"image",hex:0x279EAA)
    case "gif":return Style(kind:"image",hex:0x9771CB)
    case "mp3","wav":return Style(kind:"audio",hex:0xD95283)
    case "mov","mp4":return Style(kind:"video",hex:0x7764CD)
    case "7z","gz","rar","tar","zip":return Style(kind:"archive",hex:0xB58D4D)
    case "css","html","js","json","py","xml":return Style(kind:"code",hex:0x8062BA)
    case "ai":return Style(kind:"design",hex:0xCC842F)
    case "psd":return Style(kind:"design",hex:0x347FBA)
    case "epub","pages":return Style(kind:"book",hex:0x608DBB)
    case "md":return Style(kind:"text",hex:0x6774AF)
    case "rtf":return Style(kind:"text",hex:0x6F94AD)
    default:return Style(kind:"text",hex:0x78899B)
    }
}
let names=["7z","ai","bmp","css","csv","doc","docx","epub","gif","gz","heic","html","image","jpg","js","json","key","md","mov","mp3","mp4","pages","pdf","png","ppt","pptx","psd","py","rar","rtf","svg","tar","tiff","txt","wav","xls","xlsx","xml","zip","generic","folder"]
for name in names {
    guard let bitmap=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:96,pixelsHigh:96,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0),let context=NSGraphicsContext(bitmapImageRep:bitmap) else { fatalError("Cannot allocate icon") }
    NSGraphicsContext.saveGraphicsState();NSGraphicsContext.current=context
    NSColor.clear.setFill();NSRect(x:0,y:0,width:96,height:96).fill(using:.copy)
    if name=="folder" {
        let back=NSBezierPath();back.move(to:NSPoint(x:10,y:26));back.line(to:NSPoint(x:10,y:68));back.curve(to:NSPoint(x:17,y:75),controlPoint1:NSPoint(x:10,y:73),controlPoint2:NSPoint(x:12,y:75));back.line(to:NSPoint(x:37,y:75));back.line(to:NSPoint(x:47,y:66));back.line(to:NSPoint(x:79,y:66));back.curve(to:NSPoint(x:86,y:59),controlPoint1:NSPoint(x:84,y:66),controlPoint2:NSPoint(x:86,y:64));back.line(to:NSPoint(x:86,y:26));back.close()
        shadow { fill(back,color(0x378BDA)) }
        fill(rect(15,53,66,8,2),color(0xD1EDFF))
        let front=rect(9,17,78,43,7)
        shadow { fill(front,color(0x52ADF0)) };gradient(front,color(0x52ADF0),0.22)
    } else {
        let base=color(style(name).hex),page=NSBezierPath()
        page.move(to:NSPoint(x:25,y:8));page.line(to:NSPoint(x:71,y:8));page.curve(to:NSPoint(x:79,y:16),controlPoint1:NSPoint(x:76,y:8),controlPoint2:NSPoint(x:79,y:11))
        page.line(to:NSPoint(x:79,y:68));page.line(to:NSPoint(x:61,y:88));page.line(to:NSPoint(x:25,y:88));page.curve(to:NSPoint(x:17,y:80),controlPoint1:NSPoint(x:20,y:88),controlPoint2:NSPoint(x:17,y:85));page.line(to:NSPoint(x:17,y:16));page.curve(to:NSPoint(x:25,y:8),controlPoint1:NSPoint(x:17,y:11),controlPoint2:NSPoint(x:20,y:8));page.close()
        shadow { fill(page,base) };gradient(page,base)
        let fold=NSBezierPath();fold.move(to:NSPoint(x:61,y:88));fold.line(to:NSPoint(x:61,y:74));fold.curve(to:NSPoint(x:67,y:68),controlPoint1:NSPoint(x:61,y:70),controlPoint2:NSPoint(x:63,y:68));fold.line(to:NSPoint(x:79,y:68));fold.close()
        fill(fold,base.blended(withFraction:0.44,of:.white)!)
        glyph(style(name).kind)
    }
    NSGraphicsContext.restoreGraphicsState()
    try bitmap.representation(using:.png,properties:[:])!.write(to:output.appendingPathComponent("\(name).png"))
}
print("Generated 41 original colored filled file icons")
