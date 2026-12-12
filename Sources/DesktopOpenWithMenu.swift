import AppKit
import UniformTypeIdentifiers

/// The item owns its immutable action, rather than looking up a reusable row
/// when the user eventually chooses a menu command.
final class DesktopBoxMenuItem:NSMenuItem {
    private let perform:()->Void
    init(_ title:String,key:String="",modifiers:NSEvent.ModifierFlags=[],enabled:Bool=true,perform:@escaping ()->Void) {
        self.perform=perform;super.init(title:title,action:nil,keyEquivalent:key)
        target=self;action=#selector(invoke(_:));keyEquivalentModifierMask=modifiers;isEnabled=enabled
    }
    required init(coder:NSCoder) { fatalError("init(coder:) has not been implemented") }
    @objc private func invoke(_ sender:Any?) { perform() }
}

final class DesktopOpenWithMenu:NSMenu,NSMenuDelegate {
    typealias Provider=(URL)->[URL]
    typealias Opener=([URL],URL,@escaping (Error?)->Void)->Void
    private let documents:[URL]
    private let applications:Provider
    private let defaultApplication:(URL)->URL?
    private let icon:(URL)->NSImage?
    private let opener:Opener
    private let other:([URL])->Void
    private let failure:(String)->Void
    private var loaded=false
    init(documents:[URL],parentWindow:NSWindow?=nil,
         applications:@escaping Provider={NSWorkspace.shared.urlsForApplications(toOpen:$0)},
         defaultApplication:@escaping (URL)->URL?={NSWorkspace.shared.urlForApplication(toOpen:$0)},
         icon:@escaping (URL)->NSImage?=DesktopOpenWithMenu.smallIcon,
         opener:@escaping Opener=DesktopOpenWithMenu.open,
         other:(([URL])->Void)?=nil,failure:@escaping (String)->Void={_ in}) {
        self.documents=documents;self.applications=applications;self.defaultApplication=defaultApplication
        self.icon=icon;self.opener=opener;self.failure=failure
        self.other=other ?? { [weak parentWindow] urls in Self.chooseOther(documents:urls,parent:parentWindow,failure:failure) }
        super.init(title:"打开方式");autoenablesItems=false;delegate=self
        let placeholder=NSMenuItem(title:"正在查找应用…",action:nil,keyEquivalent:"");placeholder.isEnabled=false;addItem(placeholder)
    }
    required init(coder:NSCoder) { fatalError("init(coder:) has not been implemented") }
    func menuNeedsUpdate(_ menu:NSMenu) { populate() }
    func populate() {
        guard !loaded else { return };loaded=true;removeAllItems()
        var seen=Set<String>(),samples:[URL]=[]
        for url in documents {
            let ext=url.pathExtension.lowercased(),key=ext.isEmpty ? url.path : ext
            if seen.insert(key).inserted { samples.append(url) }
        }
        var common:Set<URL>?
        if samples.count<=32 {
            for url in samples {
                let candidates=Set(applications(url).filter(\.isFileURL).map(\.standardizedFileURL))
                common=common.map{$0.intersection(candidates)} ?? candidates
                if common?.isEmpty==true { break }
            }
        }
        let defaultURL=documents.count==1 ? documents.first.flatMap(defaultApplication)?.standardizedFileURL : nil
        let candidates=(common ?? []).sorted {
            if ($0==defaultURL) != ($1==defaultURL) {return $0==defaultURL}
            return $0.deletingPathExtension().lastPathComponent.localizedStandardCompare($1.deletingPathExtension().lastPathComponent) == .orderedAscending
        }
        let urls=documents,open=opener,report=failure
        for application in candidates.prefix(64) {
            let title=application.deletingPathExtension().lastPathComponent+(application==defaultURL ? "（默认）" : "")
            let item=DesktopBoxMenuItem(title) {
                open(urls,application) { error in if let error { DispatchQueue.main.async { report("无法使用所选应用打开：\(error.localizedDescription)") } } }
            }
            item.image=icon(application);addItem(item)
        }
        if candidates.isEmpty {
            let empty=NSMenuItem(title:"没有共同推荐的应用",action:nil,keyEquivalent:"");empty.isEnabled=false;addItem(empty)
        }
        addItem(.separator());let choose=other
        addItem(DesktopBoxMenuItem("其他…") { choose(urls) })
    }
    static func smallIcon(_ url:URL)->NSImage? {
        let source=NSWorkspace.shared.icon(forFile:url.path)
        guard let bitmap=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:32,pixelsHigh:32,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0),let context=NSGraphicsContext(bitmapImageRep:bitmap) else {return nil}
        NSGraphicsContext.saveGraphicsState();NSGraphicsContext.current=context
        NSColor.clear.setFill();NSRect(x:0,y:0,width:32,height:32).fill(using:.copy)
        source.draw(in:NSRect(x:0,y:0,width:32,height:32));NSGraphicsContext.restoreGraphicsState()
        let image=NSImage(size:NSSize(width:16,height:16));image.addRepresentation(bitmap);return image
    }
    static func open(_ documents:[URL],_ application:URL,_ completion:@escaping (Error?)->Void) {
        let config=NSWorkspace.OpenConfiguration();config.activates=true
        NSWorkspace.shared.open(documents,withApplicationAt:application,configuration:config) { _,error in completion(error) }
    }
    private static func chooseOther(documents:[URL],parent:NSWindow?,failure:@escaping (String)->Void) {
        let panel=NSOpenPanel();panel.title="选择打开文件的应用";panel.prompt="打开"
        panel.canChooseFiles=true;panel.canChooseDirectories=false;panel.allowsMultipleSelection=false
        panel.treatsFilePackagesAsDirectories=false;panel.allowedContentTypes=[.applicationBundle]
        panel.directoryURL=URL(fileURLWithPath:"/Applications",isDirectory:true)
        let oldLevel=parent?.level;parent?.level = .normal;NSApp.activate();parent?.makeKeyAndOrderFront(nil)
        let finished:(NSApplication.ModalResponse)->Void={ [weak parent] response in
            if let oldLevel { parent?.level=oldLevel }
            guard response == .OK,let app=panel.url else {return}
            Self.open(documents,app) { error in if let error { DispatchQueue.main.async {failure("无法使用所选应用打开：\(error.localizedDescription)")} } }
        }
        if let parent,parent.isVisible {panel.beginSheetModal(for:parent,completionHandler:finished)} else {panel.begin(completionHandler:finished)}
    }
}
