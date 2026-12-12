import AppKit

@main struct FileTypeIconTests {
    @MainActor static func main() throws {
        let assets=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
        let icons=FileTypeIcons(assetDirectory:assets)
        // These paths do not exist: type rendering needs neither file data nor metadata.
        let prefix=URL(fileURLWithPath:"/WindowNest-Nonexistent-Icon-Fixture",isDirectory:true)
        for name in FileTypeIcons.assets {
            let path=assets.appendingPathComponent(name+".png")
            let representation=try NSBitmapImageRep(data:Data(contentsOf:path)).unwrap()
            precondition(representation.pixelsWide==96 && representation.pixelsHigh==96)
            let rendered=icons.image(for:prefix.appendingPathComponent("Sample."+name),directory:false)
            precondition(rendered.size==NSSize(width:48,height:48))
        }
        let pdf=icons.image(for:prefix.appendingPathComponent("Sample.PDF"),directory:false)
        let jpg=icons.image(for:prefix.appendingPathComponent("Sample.jpg"),directory:false)
        let jpeg=icons.image(for:prefix.appendingPathComponent("Sample.JPEG"),directory:false)
        precondition(jpg === jpeg,"Extension aliases should share the decoded icon")
        precondition(pdf !== jpg)
        let bitmap=try (pdf.representations.first as? NSBitmapImageRep).unwrap()
        precondition((bitmap.colorAt(x:0,y:0)?.alphaComponent ?? 1)<0.01,"Document margins must stay transparent")
        func filledPixels(_ image:NSImage,green:Bool=false)->Int {
            let pixels=image.representations.first as! NSBitmapImageRep
            return (0..<96).reduce(0) { sum,y in sum+(0..<96).filter { x in
                guard let c=pixels.colorAt(x:x,y:y)?.usingColorSpace(.deviceRGB),c.alphaComponent>0.9 else { return false }
                return green ? c.greenComponent>c.redComponent*1.4 : c.redComponent>c.greenComponent*1.4
            }.count }
        }
        let sheet=icons.image(for:prefix.appendingPathComponent("Sample.xlsx"),directory:false)
        precondition(filledPixels(pdf)>2500 && filledPixels(sheet,green:true)>2500,"Document bodies must be filled with their file-type color")
        precondition(!pdf.isTemplate && !jpg.isTemplate && !sheet.isTemplate,"Selection and appearance must preserve original asset colors")
        precondition(FileTypeIcons.assetName(for:"PDF",directory:true)==nil)
        precondition(FileTypeIcons.assetName(for:"unknown-extension-windownest",directory:false)==nil)
        _=icons.image(for:prefix.appendingPathComponent("Unknown.unknown-extension-windownest"),directory:false)
        _=icons.image(for:prefix.appendingPathComponent("Folder.pdf"),directory:true)
        let missing=FileTypeIcons(assetDirectory:prefix)
        _=missing.image(for:prefix.appendingPathComponent("Sample.pdf"),directory:false)
        for ext in ["txt","rtf","xml","docx","xlsx","pptx","md","py"] {
            let original=icons.image(for:prefix.appendingPathComponent("Sample.\(ext)"),directory:false)
            let size=original.size
            let menu=icons.menuImage(for:ext)
            precondition(menu.size==NSSize(width:16,height:16))
            precondition(!menu.isTemplate,"Menus must retain type colors")
            precondition(original.size==size && menu !== original,"Menu scaling must not shrink file-grid icons")
        }
        print("Passed 39 colored filled type icons, transparent margins, preserved colors, aliases, cache reuse, 16pt menus, folders and fallback without reading user files")
    }
}
private extension Optional {
    func unwrap() throws->Wrapped {
        guard let value=self else { throw CocoaError(.fileReadCorruptFile) };return value
    }
}
