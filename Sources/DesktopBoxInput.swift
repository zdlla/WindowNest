import AppKit
import SwiftUI

final class DesktopBoxContextRequest {
    let menu:NSMenu
    let point:NSPoint
    let itemID:URL?
    private var release:(()->Void)?
    init(menu:NSMenu,point:NSPoint,itemID:URL?=nil,release:@escaping ()->Void={}) {
        self.menu=menu;self.point=point;self.itemID=itemID;self.release=release
    }
    func finish() { let action=release;release=nil;action?() }
    deinit { release?() }
}

/// A local monitor scoped to the visible file area of one owned window.
/// It never posts events, installs a global tap, or handles a text editor's keys.
struct DesktopBoxInput:NSViewRepresentable {
    let enabled:Bool
    let folderAvailable:Bool
    let busy:Bool
    let canGoUp:Bool
    let columns:Int
    let command:(DesktopBoxCommand)->Void
    let addFolder:()->Void
    let newFile:(DesktopNewFileKind)->Void
    let fromTemplate:()->Void
    var contextCommand:((DesktopBoxCommand)->Void)?=nil
    func makeNSView(context:Context)->DesktopBoxInputHost { DesktopBoxInputHost() }
    func updateNSView(_ view:DesktopBoxInputHost,context:Context) {
        view.enabled=enabled;view.folderAvailable=folderAvailable;view.busy=busy;view.canGoUp=canGoUp;view.columns=columns
        view.command=command;view.addFolder=addFolder;view.newFile=newFile;view.fromTemplate=fromTemplate;view.contextCommand=contextCommand
    }
    static func dismantleNSView(_ view:DesktopBoxInputHost,coordinator:()) { view.stop() }
}
final class DesktopBoxInputHost:NSView {
    var enabled=true { didSet { if !enabled { cancelGesture() } } }
    var folderAvailable=false,busy=false,canGoUp=false
    var columns=1
    var command:(DesktopBoxCommand)->Void={_ in}
    var contextCommand:((DesktopBoxCommand)->Void)?
    var addFolder:()->Void={}
    var newFile:(DesktopNewFileKind)->Void={_ in}
    var fromTemplate:()->Void={}
    private var monitor:Any?
    private var chord=DesktopBoxMouseChord()
    private var pendingMenu:DispatchWorkItem?
    private var rightContext:DesktopBoxContextRequest?
    private var observers:[NSObjectProtocol]=[]
    override var acceptsFirstResponder:Bool { true }
    override func hitTest(_ point:NSPoint)->NSView? { nil }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow();stop()
        guard let window else { return }
        monitor=NSEvent.addLocalMonitorForEvents(matching:[.keyDown,.leftMouseDown,.rightMouseDown,.leftMouseUp,.rightMouseUp,.leftMouseDragged,.rightMouseDragged]) { [weak self] event in
            guard let self else { return event };return self.route(event)
        }
        observers.append(NotificationCenter.default.addObserver(forName:NSWindow.didResignKeyNotification,object:window,queue:.main) { [weak self] _ in self?.cancelGesture() })
        observers.append(NotificationCenter.default.addObserver(forName:NSApplication.didResignActiveNotification,object:NSApp,queue:.main) { [weak self] _ in self?.cancelGesture() })
    }
    private var visible:Bool {
        guard enabled,!isHiddenOrHasHiddenAncestor,let window,window.isVisible,!visibleRect.isEmpty else { return false }
        return convert(bounds,to:nil).intersects(window.contentView?.bounds ?? .zero)
    }
    static func isTextInput(_ responder:NSResponder?)->Bool { responder is NSTextView || responder is NSTextField }
    func route(_ event:NSEvent)->NSEvent? {
        guard let window else { return event }
        guard event.window === window else {
            if event.type == .leftMouseUp || event.type == .rightMouseUp { cancelGesture() };return event
        }
        guard visible,window.attachedSheet==nil else { return event }
        if event.type == .keyDown {
            guard window.isKeyWindow,!Self.isTextInput(window.firstResponder),let action=DesktopBoxCommand.key(event.keyCode,event.modifierFlags,columns:columns) else { return event }
            command(action);return nil
        }
        let inside=bounds.contains(convert(event.locationInWindow,from:nil))
        let point=event.locationInWindow
        if event.type == .leftMouseDragged || event.type == .rightMouseDragged { chord.moved(point);pendingMenu?.cancel();pendingMenu=nil;rightContext?.finish();rightContext=nil;return event }
        let button=event.type == .leftMouseDown || event.type == .leftMouseUp ? 0 : 1
        if event.type == .leftMouseUp || event.type == .rightMouseUp {
            chord.moved(point)
            let result=chord.up(button)
            if result.suppress {
                if result.open { cancelGesture();command(.openFinder) };return nil
            }
            if button==1,let request=rightContext {
                pendingMenu?.cancel();pendingMenu=nil;rightContext=nil
                if inside { showMenu(request) } else {request.finish()};return nil
            }
            return event
        }
        guard inside else { cancelGesture();return event }
        let hit=hitView(at:point)
        if Self.isTextInput(hit) { cancelGesture();return event }
        let plain=event.modifierFlags.intersection([.command,.option,.control,.shift]).isEmpty
        if chord.down(button,time:event.timestamp,point:point,plain:plain) {
            pendingMenu?.cancel();pendingMenu=nil;rightContext?.finish();rightContext=nil
            var target=hit
            while let view=target { if let row=view as? DesktopBoxItemRow { row.cancelPointerAction();break };target=view.superview }
            return nil
        }
        if button==1 {
            rightContext?.finish();rightContext=prepareContext(for:event);pendingMenu?.cancel()
            let work=DispatchWorkItem { [weak self] in
                guard let self,let request=self.rightContext,self.visible else { return }
                self.rightContext=nil;self.pendingMenu=nil;self.chord.reset();self.showMenu(request)
            }
            pendingMenu=work;DispatchQueue.main.asyncAfter(deadline:.now()+0.22,execute:work)
            return nil
        }
        if !(hit is NSControl) {
            window.makeKey()
            if !(hit is DesktopBoxItemRow) { window.makeFirstResponder(self) }
        }
        return event
    }
    /// NSView.hitTest expects a point in its superview's coordinates, not
    /// contentView-local coordinates (NSHostingView is often flipped).
    func hitView(at point:NSPoint)->NSView? {
        guard let content=window?.contentView else {return nil}
        let parentPoint=content.superview?.convert(point,from:nil) ?? point
        return content.hitTest(parentPoint)
    }
    func prepareContext(for event:NSEvent)->DesktopBoxContextRequest? {
        window?.makeKey()
        var target=hitView(at:event.locationInWindow)
        while let view=target {
            if let row=view as? DesktopBoxItemRow { return row.beginContextMenu(for:event) }
            target=view.superview
        }
        window?.makeFirstResponder(self)
        return DesktopBoxContextRequest(menu:directoryMenu(),point:event.locationInWindow)
    }
    private func showMenu(_ request:DesktopBoxContextRequest) {
        defer {request.finish()}
        guard visible,let content=window?.contentView else {return}
        request.menu.popUp(positioning:nil,at:content.convert(request.point,from:nil),in:content)
    }
    @objc func copy(_ sender:Any?) {guard enabled,!busy else{return};command(.copy)}
    @objc func paste(_ sender:Any?) {guard enabled,!busy else{return};command(.paste)}
    override func selectAll(_ sender:Any?) {guard enabled,!busy else{return};command(.selectAll)}
    func directoryMenu(pasteableOverride:Bool?=nil)->NSMenu {
        let menu=NSMenu();menu.autoenablesItems=false
        let execute=contextCommand ?? command,addTab=addFolder,createFile=newFile,template=fromTemplate
        func add(_ title:String,_ key:String="",_ flags:NSEvent.ModifierFlags=[],_ available:Bool=true,_ action:@escaping ()->Void) {
            menu.addItem(DesktopBoxMenuItem(title,key:key,modifiers:flags,enabled:available,perform:action))
        }
        add("在访达中打开","f",[.command,.shift],folderAvailable) {execute(.openFinder)}
        menu.addItem(.separator())
        add("新建文件夹","n",[.command,.shift],folderAvailable && !busy) {execute(.newFolder)}
        let file=NSMenuItem(title:"新建文件",action:nil,keyEquivalent:"");file.submenu=NSMenu();file.submenu!.autoenablesItems=false
        for kind in DesktopNewFileKind.allCases {
            let item=DesktopBoxMenuItem(kind.title,enabled:folderAvailable && !busy) {createFile(kind)}
            item.image=FileTypeIcons.shared.menuImage(for:kind.ext);file.submenu!.addItem(item)
        }
        file.submenu!.addItem(.separator());file.submenu!.addItem(DesktopBoxMenuItem("从其他文件模板新建…",enabled:folderAvailable && !busy) {template()});menu.addItem(file)
        menu.addItem(.separator())
        let pasteable=folderAvailable && !busy && (pasteableOverride ?? NSPasteboard.general.canReadObject(forClasses:[NSURL.self],options:[.urlReadingFileURLsOnly:true]))
        add("粘贴项目","v",.command,pasteable) {execute(.paste)}
        add("移动项目到此处","v",[.command,.option],pasteable) {execute(.movePaste)}
        menu.addItem(.separator());add("添加文件夹选项卡…","",[],!busy) {addTab()}
        add("刷新","r",.command,folderAvailable && !busy) {execute(.refresh)}
        add("返回上一级",String(UnicodeScalar(NSUpArrowFunctionKey)!),.command,canGoUp && !busy) {execute(.parent)}
        return menu
    }
    private func cancelGesture() { pendingMenu?.cancel();pendingMenu=nil;rightContext?.finish();rightContext=nil;chord.reset() }
    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) };monitor=nil;cancelGesture()
        for observer in observers { NotificationCenter.default.removeObserver(observer) };observers=[]
    }
    deinit {
        if let monitor { NSEvent.removeMonitor(monitor) };pendingMenu?.cancel();rightContext?.finish()
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }
}
