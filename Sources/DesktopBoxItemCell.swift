import AppKit
import SwiftUI

@MainActor final class DesktopBoxWindowReference:ObservableObject {
    weak var window:NSWindow?
    private var previousLevel:NSWindow.Level?
    func beginModal() {
        guard let window else { return }
        if previousLevel == nil { previousLevel=window.level }
        window.level = .normal;NSApp.activate();window.makeKeyAndOrderFront(nil)
    }
    func endModal() { if let previousLevel { window?.level=previousLevel };previousLevel=nil }
}
struct DesktopBoxWindowCapture:NSViewRepresentable {
    let reference:DesktopBoxWindowReference
    final class Probe:NSView {
        weak var reference:DesktopBoxWindowReference?
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow();reference?.window=window }
        override func hitTest(_ point:NSPoint)->NSView? { nil }
    }
    func makeNSView(context:Context)->Probe { let view=Probe();view.reference=reference;return view }
    func updateNSView(_ view:Probe,context:Context) { reference.window=view.window }
}

/// AppKit supplies the system's click count, native field editor and file drag.
/// A delayed name click never races a fast double-click into a rename dialog.
struct DesktopBoxItemCell:NSViewRepresentable {
    let item:DesktopBoxItem
    let icon:NSImage
    let large:Bool
    let selected:Bool
    let selectedURLs:Set<URL>
    let renameRequested:Bool
    let disabled:Bool
    let accent:NSColor
    let reducedMotion:Bool
    let onSelect:(NSEvent.ModifierFlags,Bool)->Void
    let onSelectAll:()->Void
    let onDeselect:()->Void
    let onOpen:()->Void
    let onPreview:()->Void
    let onRenameStarted:()->Void
    let onRename:(String)->Void
    let onInteraction:(Bool)->Void
    let onTrash:()->Void
    let onNewFolder:()->Void
    let onNewFile:(DesktopNewFileKind)->Void
    let onTemplate:()->Void
    var onCommand:((DesktopBoxCommand)->Void)?=nil
    var onContextCommand:((DesktopBoxCommand,[URL])->Void)?=nil
    var makeOpenWithMenu:(([URL])->NSMenu?)?=nil

    func makeNSView(context:Context)->DesktopBoxItemRow { DesktopBoxItemRow() }
    func updateNSView(_ view:DesktopBoxItemRow,context:Context) {
        view.update(self)
    }
    static func dismantleNSView(_ view:DesktopBoxItemRow,coordinator:()) { view.cancelInteraction() }
}

final class DesktopBoxItemRow:NSView,NSTextFieldDelegate,NSDraggingSource {
    private let iconView=NSImageView()
    private let nameField=NSTextField(labelWithString:"")
    private var config:DesktopBoxItemCell?
    private var pendingRename:DispatchWorkItem?
    private var editing=false
    private var selected=false
    private var downPoint=NSPoint.zero
    private var wasSelected=false
    private var wasMultiple=false
    private var selectionModified=false
    private var dragged=false
    private var hovered=false
    private var tracking:NSTrackingArea?
    private var editMouseMonitor:Any?
    private var editObservers:[NSObjectProtocol]=[]
    private var pendingDisplayName:String?
    override var isFlipped:Bool { true }
    override var acceptsFirstResponder:Bool { true }
    override func acceptsFirstMouse(for event:NSEvent?)->Bool { true }
    override init(frame:NSRect) {
        super.init(frame:frame)
        wantsLayer=true;layer?.cornerRadius=7
        iconView.imageScaling = .scaleProportionallyUpOrDown
        nameField.font = .systemFont(ofSize:13);nameField.lineBreakMode = .byTruncatingMiddle
        nameField.delegate=self;nameField.isSelectable=false
        addSubview(iconView);addSubview(nameField)
        setAccessibilityElement(true);setAccessibilityRole(.button)
        setAccessibilityHelp("单击选中，Ctrl 或 Command 点选多个，Shift 连选，双击打开。单独选中后慢点名称或按回车重命名，空格预览。")
    }
    required init?(coder:NSCoder) { fatalError("init(coder:) has not been implemented") }
    func update(_ next:DesktopBoxItemCell) {
        let changed=config?.item.id != next.item.id
        if changed { cancelInteraction(); hovered=false; layer?.removeAnimation(forKey:"file-hover") }
        config=next;selected=next.selected
        if !selected || next.disabled { pendingRename?.cancel();pendingRename=nil }
        if editing && (!selected || next.disabled) { finishRename(commit:false) }
        iconView.image=next.icon
        iconView.contentTintColor=nil
        if !editing {
            if !next.disabled { pendingDisplayName=nil }
            nameField.stringValue=pendingDisplayName ?? next.item.url.lastPathComponent
        }
        nameField.textColor = .labelColor
        nameField.alignment=next.large ? .center : .left
        nameField.font = .systemFont(ofSize:next.large ? 12 : 13, weight: .medium)
        updateNameLayout()
        layer?.cornerRadius=next.large ? 10 : 7
        updateSurface()
        alphaValue = next.disabled ? 0.88 : 1
        setAccessibilityLabel(next.item.url.lastPathComponent)
        setAccessibilityValue(next.selected ? "已选中" : "")
        toolTip=next.item.url.lastPathComponent
        needsLayout=true
        if next.renameRequested && !editing && !next.disabled {
            DispatchQueue.main.async { [weak self] in
                guard let self,self.config?.renameRequested == true,self.selected,self.window?.isKeyWindow == true else { return }
                self.config?.onRenameStarted();self.beginRename()
            }
        }
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateSurface()
    }
    private func updateSurface(animateHover:Bool=false) {
        guard let config,let layer else { return }
        let strong=NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let active=hovered && !config.disabled
            let fill=selected ? config.accent.withAlphaComponent(strong ? 0.21 : 0.13)
                : NSColor.labelColor.withAlphaComponent(active ? 0.055 : 0)
            let previous=layer.presentation()?.backgroundColor ?? layer.backgroundColor
            CATransaction.begin();CATransaction.setDisableActions(true)
            layer.backgroundColor=fill.cgColor
            layer.borderColor=config.accent.withAlphaComponent(strong ? 0.72 : 0.32).cgColor
            layer.borderWidth=selected ? (strong ? 1 : 0.65) : 0
            CATransaction.commit()
            if selected || config.disabled || config.reducedMotion {
                layer.removeAnimation(forKey:"file-hover")
            } else if animateHover, let previous {
                let fade=CABasicAnimation(keyPath:"backgroundColor")
                fade.fromValue=previous;fade.toValue=fill.cgColor;fade.duration=0.15
                fade.timingFunction=CAMediaTimingFunction(name:.easeOut)
                layer.add(fade,forKey:"file-hover")
            }
        }
    }
    private func updateNameLayout() {
        let multiline=config?.large == true && !editing
        nameField.maximumNumberOfLines=multiline ? 2 : 1
        nameField.cell?.usesSingleLineMode = !multiline
        nameField.cell?.isScrollable=editing
        nameField.cell?.wraps=multiline
        nameField.cell?.truncatesLastVisibleLine=multiline
        nameField.lineBreakMode=multiline ? .byWordWrapping : editing ? .byClipping : .byTruncatingMiddle
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area=NSTrackingArea(rect:.zero,options:[.mouseEnteredAndExited,.activeAlways,.inVisibleRect],owner:self,userInfo:nil)
        addTrackingArea(area);tracking=area
    }
    override func mouseEntered(with event:NSEvent) { hovered=true;updateSurface(animateHover:true) }
    override func mouseExited(with event:NSEvent) { hovered=false;updateSurface(animateHover:true) }
    override func layout() {
        super.layout()
        if config?.large == true {
            iconView.frame=NSRect(x:(bounds.width-44)/2,y:3,width:44,height:44)
            nameField.frame=NSRect(x:5,y:50,width:max(0,bounds.width-10),height:editing ? 23 : 32)
        } else {
            iconView.frame=NSRect(x:7,y:(bounds.height-26)/2,width:26,height:26)
            nameField.frame=NSRect(x:42,y:(bounds.height-22)/2,width:max(0,bounds.width-51),height:22)
        }
    }
    override func hitTest(_ point:NSPoint)->NSView? {
        guard let hit=super.hitTest(point) else { return nil }
        return editing ? hit : self
    }
    override func mouseDown(with event:NSEvent) {
        guard let config,!config.disabled else { return }
        pendingRename?.cancel();pendingRename=nil
        downPoint=convert(event.locationInWindow,from:nil);wasSelected=selected;wasMultiple=config.selectedURLs.count>1;dragged=false
        selectionModified = !event.modifierFlags.intersection([.control,.command,.shift]).isEmpty
        window?.makeFirstResponder(self)
        let toggle = !event.modifierFlags.intersection([.control,.command]).isEmpty && !event.modifierFlags.contains(.shift)
        selected=toggle ? !selected : true;updateSurface()
        config.onSelect(event.modifierFlags,true)
    }
    override func mouseUp(with event:NSEvent) {
        guard !dragged,let config,!config.disabled,bounds.contains(convert(event.locationInWindow,from:nil)) else { return }
        var nameRect=nameField.frame
        if !config.large { nameRect.size.width=min(nameRect.width,(nameField.stringValue as NSString).size(withAttributes:[.font:nameField.font!]).width+8) }
        if !selectionModified && event.clickCount==1 { config.onSelect([],false) }
        switch DesktopBoxItemClickPolicy.action(clickCount:event.clickCount,wasSelected:wasSelected,onName:nameRect.contains(downPoint),modified:selectionModified,multiple:wasMultiple) {
        case .open: openItem()
        case .rename:
            let itemID=config.item.id
            let work=DispatchWorkItem { [weak self] in
                guard let self,self.selected,self.window?.isKeyWindow == true,self.config?.item.id==itemID,self.config?.disabled == false else { return }
                self.beginRename()
            }
            pendingRename=work
            DispatchQueue.main.asyncAfter(deadline:.now()+NSEvent.doubleClickInterval+0.08,execute:work)
        case .select,.none: break
        }
    }
    // Ctrl-click is an explicit multiselect gesture in the file box. Real
    // secondary-button clicks retain the native context menu.
    override func rightMouseDown(with event:NSEvent) {
        if event.buttonNumber==0 && event.modifierFlags.contains(.control) { mouseDown(with:event) }
        else { super.rightMouseDown(with:event) }
    }
    override func rightMouseUp(with event:NSEvent) {
        if event.buttonNumber==0 && event.modifierFlags.contains(.control) { mouseUp(with:event) }
        else { super.rightMouseUp(with:event) }
    }
    override func mouseDragged(with event:NSEvent) {
        guard let config,!config.disabled,!dragged else { return }
        let point=convert(event.locationInWindow,from:nil)
        guard hypot(point.x-downPoint.x,point.y-downPoint.y) >= 4 else { return }
        dragged=true;config.onInteraction(true);pendingRename?.cancel();pendingRename=nil
        let urls=config.selectedURLs.contains(config.item.url.standardizedFileURL) ? config.selectedURLs.sorted{$0.path<$1.path} : [config.item.url]
        let items=urls.enumerated().map { index,url in
            let item=NSDraggingItem(pasteboardWriter:url as NSURL)
            item.setDraggingFrame(iconView.frame.offsetBy(dx:CGFloat(min(index,3))*3,dy:CGFloat(min(index,3))*3),contents:FileTypeIcons.shared.image(for:url,directory:url.hasDirectoryPath))
            return item
        }
        beginDraggingSession(with:items,event:event,source:self).draggingFormation = .pile
    }
    func draggingSession(_ session:NSDraggingSession,endedAt screenPoint:NSPoint,operation:NSDragOperation) { config?.onInteraction(false) }
    func draggingSession(_ session:NSDraggingSession,sourceOperationMaskFor context:NSDraggingContext)->NSDragOperation { [.copy,.move] }
    override func keyDown(with event:NSEvent) {
        guard let config,!config.disabled,selected else { return }
        pendingRename?.cancel();pendingRename=nil
        if !editing,let action=DesktopBoxCommand.key(event.keyCode,event.modifierFlags,columns:1),let command=config.onCommand { command(action);return }
        switch event.keyCode {
        case 0 where event.modifierFlags.contains(.command): config.onSelectAll()
        case 36,76: beginRename()
        case 49: config.onPreview()
        case 53: pendingRename?.cancel();config.onDeselect()
        case 51 where event.modifierFlags.contains(.command): config.onTrash()
        case 125 where event.modifierFlags.contains(.command): openItem()
        default: super.keyDown(with:event)
        }
    }
    private func openItem() {
        guard let config,!config.disabled else { return }
        pendingRename?.cancel();pendingRename=nil
        if !config.reducedMotion {
            let pulse=CABasicAnimation(keyPath:"transform.scale")
            pulse.fromValue=0.97;pulse.toValue=1;pulse.duration=0.16
            layer?.add(pulse,forKey:"open-feedback")
        }
        config.onOpen()
    }
    private func beginRename() {
        guard let config,!config.disabled,selected,!editing,config.selectedURLs.count<=1 else { return }
        pendingRename?.cancel();pendingRename=nil
        editing=true;config.onInteraction(true);updateNameLayout();needsLayout=true;window?.makeKey()
        nameField.isEditable=true;nameField.isSelectable=true;nameField.isBordered=true;nameField.drawsBackground=true
        nameField.backgroundColor = .textBackgroundColor;nameField.focusRingType = .default
        window?.makeFirstResponder(nameField)
        if let editor=nameField.currentEditor() {
            let title=config.item.url.lastPathComponent
            let stem=config.item.directory ? title : (title as NSString).deletingPathExtension
            editor.selectedRange=NSRange(location:0,length:(stem as NSString).length)
        }
        observeRenameExit()
    }
    private func observeRenameExit() {
        removeRenameObservers()
        // Observe mouse events only while editing and return the same event.
        // No keyboard interception, consumption or reposting can double input.
        editMouseMonitor=NSEvent.addLocalMonitorForEvents(matching:[.leftMouseDown,.rightMouseDown]) { [weak self] event in
            guard let self,self.editing else { return event }
            let inside=event.window === self.window && self.nameField.frame.contains(self.convert(event.locationInWindow,from:nil))
            if !inside { self.finishRename(commit:true) }
            return event
        }
        for (name,object) in [(NSWindow.didResignKeyNotification,window as AnyObject?),
                              (NSApplication.didResignActiveNotification,NSApp as AnyObject?)] {
            editObservers.append(NotificationCenter.default.addObserver(forName:name,object:object,queue:.main) { [weak self] _ in
                self?.finishRename(commit:true)
            })
        }
    }
    private func removeRenameObservers() {
        if let editMouseMonitor { NSEvent.removeMonitor(editMouseMonitor) };editMouseMonitor=nil
        for observer in editObservers { NotificationCenter.default.removeObserver(observer) };editObservers=[]
    }
    private func finishRename(commit:Bool) {
        guard editing else { return }
        let editor=nameField.currentEditor()
        let value=editor?.string ?? nameField.stringValue
        editing=false
        config?.onInteraction(false)
        removeRenameObservers()
        if let editor,window?.firstResponder === editor { window?.makeFirstResponder(nil) }
        window?.endEditing(for:nameField)
        nameField.isEditable=false;nameField.isSelectable=false;nameField.isBordered=false;nameField.drawsBackground=false
        nameField.focusRingType = .none
        pendingDisplayName=commit && value != config?.item.url.lastPathComponent ? value : nil
        nameField.stringValue=pendingDisplayName ?? config?.item.url.lastPathComponent ?? ""
        updateNameLayout();needsLayout=true
        layoutSubtreeIfNeeded()
        if commit,value != config?.item.url.lastPathComponent { config?.onRename(value) }
    }
    func controlTextDidEndEditing(_ obj:Notification) { finishRename(commit:true) }
    func control(_ control:NSControl,textView:NSTextView,doCommandBy command:Selector)->Bool {
        if command == #selector(NSResponder.cancelOperation(_:)) { finishRename(commit:false);window?.makeFirstResponder(self);return true }
        if command == #selector(NSResponder.insertNewline(_:)) { finishRename(commit:true);window?.makeFirstResponder(self);return true }
        return false
    }
    var contextItemID:URL? { config?.item.id }
    func beginContextMenu(for event:NSEvent)->DesktopBoxContextRequest? {
        guard let config,!config.disabled,let menu=menu(for:event) else {return nil}
        config.onInteraction(true)
        return DesktopBoxContextRequest(menu:menu,point:event.locationInWindow,itemID:config.item.id) { config.onInteraction(false) }
    }
    override func menu(for event:NSEvent)->NSMenu? {
        guard let config,!config.disabled else { return nil }
        if event.buttonNumber==0 && event.modifierFlags.contains(.control) { return nil }
        pendingRename?.cancel();pendingRename=nil;window?.makeFirstResponder(self)
        let wasSelected=selected
        if !wasSelected { config.onSelect([],false) }
        selected=true;updateSurface()
        let urls=wasSelected && config.selectedURLs.contains(config.item.url.standardizedFileURL) ? config.selectedURLs.sorted{$0.path<$1.path} : [config.item.url]
        let count=max(1,urls.count),identity=config.item.id
        let menu=NSMenu();menu.autoenablesItems=false
        func command(_ action:DesktopBoxCommand) {
            if let handler=config.onContextCommand {handler(action,urls)} else {config.onCommand?(action)}
        }
        func add(_ title:String,key:String="",flags:NSEvent.ModifierFlags=[],enabled:Bool=true,_ perform:@escaping ()->Void) {
            menu.addItem(DesktopBoxMenuItem(title,key:key,modifiers:flags,enabled:enabled,perform:perform))
        }
        add(config.item.acceptsChildren ? "在文件盒中打开" : "使用默认应用打开") { config.onOpen() }
        if let factory=config.makeOpenWithMenu,let submenu=factory(urls) {
            let item=NSMenuItem(title:"打开方式",action:nil,keyEquivalent:"");item.submenu=submenu;menu.addItem(item)
        }
        add("快速查看") { config.onPreview() }
        add("重命名…",enabled:count==1) { [weak self] in
            guard let self,self.config?.item.id==identity else {return};self.selected=true;self.beginRename()
        }
        add("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting(urls) }
        if config.onCommand != nil {
            menu.addItem(.separator())
            add("复制",key:"c",flags:.command) { command(.copy) }
            add("粘贴项目",key:"v",flags:.command) { command(.paste) }
            add("移动项目到此处",key:"v",flags:[.command,.option]) { command(.movePaste) }
            add("制作副本",key:"d",flags:.command) { command(.duplicate) }
        }
        menu.addItem(.separator());add("在当前目录新建文件夹") {config.onNewFolder()}
        let newItem=NSMenuItem(title:"新建文件",action:nil,keyEquivalent:"")
        let submenu=NSMenu();submenu.autoenablesItems=false
        for kind in DesktopNewFileKind.allCases {
            let item=DesktopBoxMenuItem(kind.title) {config.onNewFile(kind)}
            item.image=FileTypeIcons.shared.menuImage(for:kind.ext);submenu.addItem(item)
        }
        submenu.addItem(.separator());submenu.addItem(DesktopBoxMenuItem("从其他文件模板新建…") {config.onTemplate()})
        newItem.submenu=submenu;menu.addItem(newItem);menu.addItem(.separator())
        add(count>1 ? "将 \(count) 个项目移到废纸篓" : "移到废纸篓") {
            if config.onContextCommand != nil {command(.trash)} else {config.onTrash()}
        }
        return menu
    }
    @objc func copy(_ sender:Any?) { guard let config,!config.disabled,!editing else {return};config.onCommand?(.copy) }
    @objc func paste(_ sender:Any?) { guard let config,!config.disabled,!editing else {return};config.onCommand?(.paste) }
    override func selectAll(_ sender:Any?) {
        guard let config,!config.disabled,!editing else {return}
        if let command=config.onCommand {command(.selectAll)} else {config.onSelectAll()}
    }
    override func accessibilityPerformPress()->Bool { openItem();return config?.disabled == false }
    func cancelPointerAction() { pendingRename?.cancel();pendingRename=nil;dragged=true }
    func cancelInteraction() { config?.onInteraction(false);pendingRename?.cancel();pendingRename=nil;finishRename(commit:false);removeRenameObservers();pendingDisplayName=nil }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow();if window == nil { cancelInteraction() } }
    deinit {
        pendingRename?.cancel()
        if let editMouseMonitor { NSEvent.removeMonitor(editMouseMonitor) }
        for observer in editObservers { NotificationCenter.default.removeObserver(observer) }
    }
}

struct DesktopBoxNewFileSheet:View {
    let kind:DesktopNewFileKind
    let saving:Bool
    let error:String?
    let onCancel:()->Void
    let onCreate:(String,String)->Void
    @SwiftUI.State private var name="新建文本文件.txt"
    @SwiftUI.State private var contents=""
    @FocusState private var nameFocused:Bool
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            Text("新建 \(kind.title) 文件").font(.headline)
            TextField("文件名（含扩展名）",text:$name).textFieldStyle(.roundedBorder).focused($nameFocused)
            if kind.editableContents {
                Text("文件内容").font(.subheadline).foregroundStyle(.secondary)
                TextEditor(text:$contents).font(.system(size:13,design:.monospaced)).frame(minHeight:200)
                    .overlay(RoundedRectangle(cornerRadius:6).stroke(Color(nsColor:.separatorColor),lineWidth:1))
            } else {
                Label("创建可直接编辑的空白 \(kind.title) 文档",systemImage:"doc.badge.plus")
                    .foregroundStyle(.secondary).padding(.vertical,20)
            }
            if let error { Text(error).font(.caption).foregroundStyle(.red).textSelection(.enabled) }
            HStack { Spacer();Button("取消",action:onCancel).keyboardShortcut(.cancelAction)
                Button("创建") { onCreate(name,contents) }.keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || contents.utf8.count > 1024*1024)
            }
        }.padding(20).frame(width:500,height:kind.editableContents ? 400 : 200).disabled(saving).interactiveDismissDisabled(saving)
            .onAppear { name=kind.defaultName;contents=kind.initialContents;nameFocused=true }
    }
}
