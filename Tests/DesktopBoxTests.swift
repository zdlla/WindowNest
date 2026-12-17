import Foundation
import AppKit
import SwiftUI
import Combine

// A failed automated check exits with a failure status rather than SIGTRAP,
// so the system does not show an application-crash dialog during validation.
private func fileBoxFailure(_ message:String,file:StaticString=#fileID,line:UInt=#line)->Never {
    FileHandle.standardError.write(Data("Check failed: \(file):\(line): \(message)\n".utf8));exit(1)
}
private func fileBoxCheck(_ value:@autoclosure ()->Bool,_ message:String="",file:StaticString=#fileID,line:UInt=#line) {
    guard value() else {fileBoxFailure(message,file:file,line:line)}
}

@main struct DesktopBoxTests {
    @MainActor static func main() {
        let application=NSApplication.shared;application.setActivationPolicy(.regular);application.finishLaunching()
        Task { @MainActor in
            do { try await checks();exit(0) }
            catch { FileHandle.standardError.write(Data("Test failure: \(error)\n".utf8));exit(1) }
        }
        application.run()
    }
    @MainActor static func checks() async throws {
        let application=NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("DesktopBoxTest-\(UUID())",isDirectory:true)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:root) }
        // Exercise the real @Published setter, not only the pure normalization
        // helper. scanOnInit:false avoids querying any user window or folder.
        let catalog=WindowStore(pageState:WorkspaceStateRepository(url:root.appendingPathComponent("window-state.json")),previewsEnabled:false,scanOnInit:false)
        let catalogID=UUID(),catalogIcon=NSImage()
        let catalogRows=(1...2000).map { index in
            WindowRecord(id:index==1 ? catalogID : UUID(),pid:9001,appName:"Synthetic",bundleID:"fixture",icon:catalogIcon,title:"Window \(index)",document:nil,label:"Window \(index)",minimized:false,fullScreen:false,hidden:false,element:nil,cgID:UInt32(index),controls:WindowControlCapabilities())
        }
        var emissions=0
        let subscription=catalog.$windows.sink { _ in emissions+=1 }
        struct CatalogProbe:View {
            @ObservedObject var store:WindowStore
            var body:some View {Text("\(store.windows.count)")}
        }
        let catalogHost=NSHostingController(rootView:CatalogProbe(store:catalog))
        let catalogWindow=NSWindow(contentViewController:catalogHost);catalogWindow.isReleasedWhenClosed=false
        for _ in 0..<30 { catalog.windows=WindowRecord.normalizedCatalog(catalogRows+catalogRows) }
        fileBoxCheck(emissions==31 && catalog.windows.count==2000 && catalog.apps.first?.count==2000,"Published catalog setter re-entered or lost grouped windows")
        catalog.windows.removeAll();fileBoxCheck(emissions==32 && catalog.apps.isEmpty)
        try? await Task.sleep(for:.milliseconds(100));subscription.cancel();catalogWindow.close()
        print("Passed real WindowStore @Published assignments with SwiftUI subscriber, 2,000-window catalog, 30 updates and removal; no real-window scans")
        let oldAppearance=Data("{\"version\":1,\"effects\":\"clearGlass\",\"previewsEnabled\":true,\"accent\":\"purple\"}".utf8)
        var compatSettings=try JSONDecoder().decode(AppearanceSettings.self,from:oldAppearance)
        fileBoxCheck(compatSettings.compatibilityMode && compatSettings.effectiveEffects == .minimal && compatSettings.effects == .clearGlass && compatSettings.previewsEnabled && compatSettings.accent == .purple,"Upgrade lost preferences or failed to enable conservative rendering")
        compatSettings.compatibilityMode=false
        let compatRoundTrip=try JSONDecoder().decode(AppearanceSettings.self,from:JSONEncoder().encode(compatSettings))
        fileBoxCheck(compatRoundTrip==compatSettings && compatRoundTrip.effectiveEffects == .clearGlass,"Explicit opt-out or original style did not persist")
        let gated=WindowStore(pageState:WorkspaceStateRepository(url:root.appendingPathComponent("compat-window-state.json")),previewsEnabled:true,scanOnInit:false)
        fileBoxCheck(gated.compatibilityMode && gated.previewsEnabled && !gated.allowsWindowCapture)
        gated.setCompatibilityMode(false);fileBoxCheck(gated.allowsWindowCapture)
        gated.setPreviewsEnabled(false);fileBoxCheck(!gated.allowsWindowCapture)
        gated.setCompatibilityMode(true);gated.setPreviewsEnabled(true)
        fileBoxCheck(!gated.allowsWindowCapture && gated.previewsEnabled && gated.previewStatus.contains("兼容"),"Compatibility mode lost the user's requested previews or reopened capture")
        let safePrefs=AppearanceStore(repository:AppearanceRepository(url:root.appendingPathComponent("compat-prefs.json")))
        safePrefs.update{$0.effects = .clearGlass}
        let safeHost=NSHostingController(rootView:ThemedWorkspace(preferences:safePrefs,content:Text("Fixture").padding(8).clearGlassSurface(in:Capsule(),interactive:true).workspaceMaterial(in:RoundedRectangle(cornerRadius:8))))
        let safeWindow=NSWindow(contentViewController:safeHost);safeWindow.isReleasedWhenClosed=false
        safeWindow.setContentSize(NSSize(width:200,height:80));safeHost.view.layoutSubtreeIfNeeded()
        try? await Task.sleep(for:.milliseconds(150));safeHost.view.layoutSubtreeIfNeeded()
        func nativeMaterials(_ view:NSView)->Int {
            let name=NSStringFromClass(type(of:view))
            return (view is NSVisualEffectView || name.contains("GlassEffect") ? 1:0)+view.subviews.reduce(0){$0+nativeMaterials($1)}
        }
        fileBoxCheck(nativeMaterials(safeHost.view)==0,"Conservative SwiftUI surface created a live native material host")
        let safeSwitcher=PageSwitcher(selected:.windows)
        safeSwitcher.minimalEffects=safePrefs.settings.effectiveEffects == .minimal
        safeSwitcher.liquidFeedbackEnabled=safePrefs.settings.effectiveEffects.usesGlass
        safeSwitcher.clearGlassEnabled=safePrefs.settings.effectiveEffects == .clearGlass
        fileBoxCheck(nativeMaterials(safeSwitcher)==0,"Conservative AppKit switcher created a glass host")
        safeWindow.close()
        fileBoxCheck(WindowPreviewBudget.captureSize(width:.infinity,height:100)==nil && WindowPreviewBudget.captureSize(width:.nan,height:100)==nil)
        fileBoxCheck(WindowPreviewBudget.captureSize(width:0,height:100)==nil && WindowPreviewBudget.captureSize(width:100,height: -1)==nil)
        let bounded=WindowPreviewBudget.captureSize(width:3840,height:2160)!
        fileBoxCheck(bounded.width<=480 && bounded.height<=300 && bounded.width>0 && bounded.height>0)
        print("Passed legacy preference migration and opt-out roundtrip, capture gating with preserved request, actual SwiftUI/AppKit surfaces without live material hosts and invalid preview geometry")


        let a = root.appendingPathComponent("DemoA",isDirectory:true)
        let b = root.appendingPathComponent("DemoB",isDirectory:true)
        try FileManager.default.createDirectory(at:a,withIntermediateDirectories:true)
        try FileManager.default.createDirectory(at:b,withIntermediateDirectories:true)
        try Data("test".utf8).write(to:a.appendingPathComponent("Example.txt"))
        let sub = a.appendingPathComponent("Subfolder",isDirectory:true)
        try FileManager.default.createDirectory(at:sub,withIntermediateDirectories:true)
        try Data("nested".utf8).write(to:sub.appendingPathComponent("NotRecursed.txt"))
        try Data("hidden".utf8).write(to:a.appendingPathComponent(".hidden"))
        let entries = try DesktopBoxDirectory.read(a)
        fileBoxCheck(entries.count == 2 && entries[0].directory)
        fileBoxCheck(!entries.contains { $0.url.lastPathComponent == "NotRecursed.txt" })
        var config = DesktopBoxConfiguration()
        config.folders = [try QuickFolder(url:a),try QuickFolder(url:b)]
        config.selected = config.folders[0].id; config.theme = "dark"; config.width = 880
        let data = try JSONEncoder().encode(config)
        let decoded = try JSONDecoder().decode(DesktopBoxConfiguration.self,from:data)
        fileBoxCheck(decoded == config)
        let model = DesktopBoxModel(config)
        fileBoxCheck(model.items.isEmpty, "Construction must not enumerate a folder")
        model.refresh()
        try? await Task.sleep(for:.milliseconds(250))
        fileBoxCheck(model.items.count == 2 && !model.loading)
        model.select(config.folders[1])
        try? await Task.sleep(for:.milliseconds(150))
        fileBoxCheck(model.items.isEmpty && model.arrival?.direction == .next)
        let firstArrival = model.arrival?.id
        model.refresh()
        for _ in 0..<200 where model.loading { try? await Task.sleep(for:.milliseconds(10)) }
        fileBoxCheck(model.arrival?.id == firstArrival, "Refresh replayed a folder transition")
        for i in [0,1,0] { model.select(config.folders[i]) }
        fileBoxCheck(model.arrival?.id == firstArrival, "Animated a pending read")
        for _ in 0..<200 where model.loading { try? await Task.sleep(for:.milliseconds(10)) }
        fileBoxCheck(model.arrival?.direction == .previous && model.items.count == 2)
        model.select(config.folders[1])
        for _ in 0..<200 where model.loading { try? await Task.sleep(for:.milliseconds(10)) }
        fileBoxCheck(model.arrival?.direction == .next && model.items.isEmpty)
        let dropped=root.appendingPathComponent("DropIntoBox.txt")
        try Data("drop fixture".utf8).write(to:dropped)
        fileBoxCheck(model.receiveDrop([NSItemProvider(object:dropped as NSURL)],asTabs:false))
        for _ in 0..<200 where model.fileOperationActive { try? await Task.sleep(for:.milliseconds(10)) }
        fileBoxCheck(!model.fileOperationActive)
        let droppedTarget=b.appendingPathComponent("DropIntoBox.txt")
        fileBoxCheck(!FileManager.default.fileExists(atPath:dropped.path) && FileManager.default.fileExists(atPath:droppedTarget.path))
        model.rename(droppedTarget,folder:config.folders[1],to:"RenamedDrop.txt",tab:false)
        for _ in 0..<200 where model.fileOperationActive { try? await Task.sleep(for:.milliseconds(10)) }
        fileBoxCheck(FileManager.default.fileExists(atPath:b.appendingPathComponent("RenamedDrop.txt").path))
        let child=b.appendingPathComponent("NestedTarget",isDirectory:true)
        try FileManager.default.createDirectory(at:child,withIntermediateDirectories:true)
        model.refresh()
        for _ in 0..<200 where model.loading { try? await Task.sleep(for:.milliseconds(10)) }
        let nestedSource=root.appendingPathComponent("Inside.txt")
        try Data("nested drop".utf8).write(to:nestedSource)
        let providers=[NSItemProvider(object:nestedSource as NSURL)]
        fileBoxCheck(model.receiveDrop(providers,asTabs:false,intoChild:child))
        fileBoxCheck(!model.receiveDrop(providers,asTabs:false),"Parent must not also receive an accepted child drop")
        for _ in 0..<200 where model.fileOperationActive { try? await Task.sleep(for:.milliseconds(10)) }
        fileBoxCheck(!FileManager.default.fileExists(atPath:nestedSource.path))
        fileBoxCheck(FileManager.default.fileExists(atPath:child.appendingPathComponent("Inside.txt").path))
        fileBoxCheck(!FileManager.default.fileExists(atPath:b.appendingPathComponent("Inside.txt").path))
        let outside=root.appendingPathComponent("Outside",isDirectory:true)
        try FileManager.default.createDirectory(at:outside,withIntermediateDirectories:true)
        let invalid=root.appendingPathComponent("MustRemain.txt");try Data().write(to:invalid)
        fileBoxCheck(!model.receiveDrop([NSItemProvider(object:invalid as NSURL)],asTabs:false,intoChild:outside))
        fileBoxCheck(FileManager.default.fileExists(atPath:invalid.path))
        let alias=b.appendingPathComponent("AliasTarget")
        try FileManager.default.createSymbolicLink(at:alias,withDestinationURL:outside)
        model.refresh()
        for _ in 0..<200 where model.loading { try? await Task.sleep(for:.milliseconds(10)) }
        fileBoxCheck(!model.receiveDrop([NSItemProvider(object:invalid as NSURL)],asTabs:false,intoChild:alias))
        guard let entry=model.items.first(where:{$0.url.lastPathComponent=="NestedTarget"}) else { fileBoxFailure("Missing navigation fixture") }
        model.enter(entry)
        for _ in 0..<200 where model.loading { try? await Task.sleep(for:.milliseconds(10)) }
        fileBoxCheck(model.pathComponents==["NestedTarget"] && model.items.contains(where:{$0.url.lastPathComponent=="Inside.txt"}))
        model.selectedItem=child.appendingPathComponent("Inside.txt")
        var createFailure:String?
        model.createTextFile(name:"NestedNote.txt",contents:"fixture nested content") { createFailure=$0 }
        for _ in 0..<200 where model.fileOperationActive || model.loading { try? await Task.sleep(for:.milliseconds(10)) }
        fileBoxCheck(createFailure == nil && model.selectedItem?.lastPathComponent=="NestedNote.txt", "Create state: error=\(String(describing:createFailure)), selection=\(String(describing:model.selectedItem)), items=\(model.items.map{ $0.url.lastPathComponent })")
        let createdContent=try String(contentsOf:child.appendingPathComponent("NestedNote.txt"),encoding:.utf8)
        fileBoxCheck(createdContent=="fixture nested content" && !FileManager.default.fileExists(atPath:b.appendingPathComponent("NestedNote.txt").path))
        model.createTextFile(name:"NestedNote.txt",contents:"replacement") { createFailure=$0 }
        for _ in 0..<200 where model.fileOperationActive { try? await Task.sleep(for:.milliseconds(10)) }
        fileBoxCheck(createFailure != nil)
        let template=root.appendingPathComponent("Fixture.bin")
        let templateData=Data([1,2,3,0,255]);try templateData.write(to:template)
        model.createFromTemplate(template)
        for _ in 0..<200 where model.fileOperationActive || model.loading { try? await Task.sleep(for:.milliseconds(10)) }
        let copied=try Data(contentsOf:child.appendingPathComponent("新建 Fixture.bin"))
        fileBoxCheck(copied==templateData)
        model.createFromTemplate(template)
        for _ in 0..<200 where model.fileOperationActive || model.loading { try? await Task.sleep(for:.milliseconds(10)) }
        fileBoxCheck(FileManager.default.fileExists(atPath:child.appendingPathComponent("新建 Fixture 2.bin").path))
        let originalTemplate=try Data(contentsOf:template);fileBoxCheck(originalTemplate==templateData)
        model.rename(child.appendingPathComponent("Inside.txt"),folder:config.folders[1],to:"EditedName.txt",tab:false)
        for _ in 0..<200 where model.fileOperationActive || model.loading { try? await Task.sleep(for:.milliseconds(10)) }
        fileBoxCheck(FileManager.default.fileExists(atPath:child.appendingPathComponent("EditedName.txt").path))
        model.createFolder()
        for _ in 0..<200 where model.fileOperationActive || model.loading { try? await Task.sleep(for:.milliseconds(10)) }
        model.createFolder()
        for _ in 0..<200 where model.fileOperationActive || model.loading { try? await Task.sleep(for:.milliseconds(10)) }
        fileBoxCheck(FileManager.default.fileExists(atPath:child.appendingPathComponent("新建文件夹 2").path))
        let deepDrop=root.appendingPathComponent("DeepDrop.txt");try Data().write(to:deepDrop)
        fileBoxCheck(model.receiveDrop([NSItemProvider(object:deepDrop as NSURL)],asTabs:false))
        for _ in 0..<200 where model.fileOperationActive || model.loading { try? await Task.sleep(for:.milliseconds(10)) }
        fileBoxCheck(FileManager.default.fileExists(atPath:child.appendingPathComponent("DeepDrop.txt").path))
        let browsed=try JSONDecoder().decode(DesktopBoxConfiguration.self,from:JSONEncoder().encode(model.configuration))
        fileBoxCheck(browsed.browsePaths?[config.folders[1].id.uuidString]==["NestedTarget"])
        do { _=try DesktopBoxNavigation.directory(root:b,components:[".."]);preconditionFailure("Traversal accepted") } catch {}
        do { _=try DesktopBoxNavigation.directory(root:b,components:["AliasTarget"]);preconditionFailure("External symlink accepted") } catch {}
        fileBoxCheck(model.arrival?.direction == .deeper)
        model.navigate(to:[])
        for _ in 0..<200 where model.loading { try? await Task.sleep(for:.milliseconds(10)) }
        fileBoxCheck(model.arrival?.direction == .parent)
        fileBoxCheck(model.selectedItem == nil && model.renameTarget == nil,"Changing directory clears item selection and pending rename")
        model.rename(child.appendingPathComponent("EditedName.txt"),folder:config.folders[1],to:"CapturedRename.txt",tab:false,components:["NestedTarget"])
        for _ in 0..<200 where model.fileOperationActive || model.loading { try? await Task.sleep(for:.milliseconds(10)) }
        fileBoxCheck(FileManager.default.fileExists(atPath:child.appendingPathComponent("CapturedRename.txt").path),"Rename commits to the original directory even after navigation")
        fileBoxCheck(model.selectedItem == nil,"Rename in another directory must not select a stale item in this view")
        let trashRoot=root.appendingPathComponent("RecycleTest",isDirectory:true),trashBin=root.appendingPathComponent("RecycleBin",isDirectory:true)
        try FileManager.default.createDirectory(at:trashRoot,withIntermediateDirectories:true)
        try FileManager.default.createDirectory(at:trashBin,withIntermediateDirectories:true)
        try Data("keep".utf8).write(to:trashRoot.appendingPathComponent("Keep.txt"))
        try Data("recycle".utf8).write(to:trashRoot.appendingPathComponent("Delete.txt"))
        var trashConfig=DesktopBoxConfiguration();trashConfig.folders=[try QuickFolder(url:trashRoot)]
        let trashModel=DesktopBoxModel(trashConfig,recycle:{ source,directory in
            try DesktopBoxFileOperations.trash(source,in:directory,recycle:{ try FileManager.default.moveItem(at:$0,to:trashBin.appendingPathComponent($0.lastPathComponent)) })
        })
        trashModel.refresh()
        for _ in 0..<200 where trashModel.loading { try? await Task.sleep(for:.milliseconds(10)) }
        let deleteEntry=trashModel.items.first{$0.url.lastPathComponent=="Delete.txt"}!
        trashModel.selectedItem=deleteEntry.url;trashModel.trash(deleteEntry)
        for _ in 0..<200 where trashModel.fileOperationActive || trashModel.loading { try? await Task.sleep(for:.milliseconds(10)) }
        fileBoxCheck(trashModel.selectedItem == nil && !trashModel.items.contains{$0.url.lastPathComponent=="Delete.txt"})
        fileBoxCheck(FileManager.default.fileExists(atPath:trashBin.appendingPathComponent("Delete.txt").path) && FileManager.default.fileExists(atPath:trashRoot.appendingPathComponent("Keep.txt").path))
        trashModel.trash(DesktopBoxItem(url:invalid,directory:false))
        fileBoxCheck(!trashModel.fileOperationActive && FileManager.default.fileExists(atPath:invalid.path),"Items outside the current listing cannot be trashed")
        let keepURL=trashRoot.appendingPathComponent("Keep.txt")
        trashModel.selectedItem=keepURL
        trashModel.rename(keepURL,folder:trashConfig.folders[0],to:"RenamedKeep.txt",tab:false)
        trashModel.selectedItem=nil
        for _ in 0..<200 where trashModel.fileOperationActive || trashModel.loading { try? await Task.sleep(for:.milliseconds(10)) }
        fileBoxCheck(trashModel.selectedItem == nil,"Finishing a rename must not undo an outside-click deselection")
        fileBoxCheck(FileManager.default.fileExists(atPath:trashRoot.appendingPathComponent("RenamedKeep.txt").path))
        for _ in 0..<200 where model.loading { try? await Task.sleep(for:.milliseconds(10)) }
        model.move(config.folders[1].id,by:-1)
        fileBoxCheck(model.configuration.folders[0].id == config.folders[1].id)
        model.remove(config.folders[0].id)
        fileBoxCheck(FileManager.default.fileExists(atPath:a.path), "Removing a tab must not remove data")
        model.stop(); fileBoxCheck(model.items.isEmpty && !model.loading)
        let repo = root.appendingPathComponent("private/config.json")
        try PrivateStorage.write(data,to:repo)
        let mode = try FileManager.default.attributesOfItem(atPath:repo.path)[.posixPermissions] as! NSNumber
        fileBoxCheck(mode.intValue == 0o600)
        let archiveURL=root.appendingPathComponent("private/boxes.json")
        try PrivateStorage.write(JSONEncoder().encode([config]),to:archiveURL)
        let prefs=AppearanceStore(repository:AppearanceRepository(url:root.appendingPathComponent("prefs.json")))
        let controller=DesktopFileBoxController(preferences:prefs,configURL:archiveURL)
        fileBoxCheck(controller.models.count == 1 && controller.models[0].items.isEmpty)
        controller.setLocked(controller.models[0],true)
        controller.setCollapsed(controller.models[0],true)
        controller.setEnabled(false)
        let restored=DesktopFileBoxController(preferences:prefs,configURL:archiveURL)
        fileBoxCheck(!restored.enabled && restored.models[0].locked && restored.models[0].collapsed)
        restored.restore()
        fileBoxCheck(restored.models[0].items.isEmpty, "Disabled boxes must not load selected folders")
        let multiRoot=root.appendingPathComponent("Multi",isDirectory:true),testBin=root.appendingPathComponent("MultiBin",isDirectory:true)
        try FileManager.default.createDirectory(at:multiRoot,withIntermediateDirectories:true)
        try FileManager.default.createDirectory(at:testBin,withIntermediateDirectories:true)
        for name in ["One.pdf","Two.pdf","Three.pdf"] { try Data().write(to:multiRoot.appendingPathComponent(name)) }
        var multiConfig=DesktopBoxConfiguration();multiConfig.folders=[try QuickFolder(url:multiRoot)]
        let multi=DesktopBoxModel(multiConfig,recycle:{ url,_ in
            if url.lastPathComponent=="Three.pdf" { throw CocoaError(.fileWriteNoPermission) }
            try FileManager.default.moveItem(at:url,to:testBin.appendingPathComponent(url.lastPathComponent))
        })
        multi.refresh();for _ in 0..<100 where multi.loading { try? await Task.sleep(for:.milliseconds(25)) }
        fileBoxCheck(multi.items.count==3)
        let firstMulti=multi.items.first{$0.url.lastPathComponent=="One.pdf"}!,secondMulti=multi.items.first{$0.url.lastPathComponent=="Two.pdf"}!
        multi.selectItem(firstMulti.url)
        let row=DesktopBoxItemRow(frame:NSRect(x:0,y:0,width:220,height:34))
        func syncRow() {
            row.update(DesktopBoxItemCell(item:secondMulti,icon:NSImage(size:NSSize(width:26,height:26)),large:false,
                selected:multi.selection.contains(secondMulti.url),selectedURLs:multi.selection.urls,renameRequested:false,disabled:false,accent:.systemBlue,reducedMotion:true,
                onSelect:{ flags,preserve in multi.selectItem(secondMulti.url,modifiers:flags,preserveGroup:preserve) },onSelectAll:{multi.selectAll()},onDeselect:{multi.selectedItem=nil},
                onOpen:{},onPreview:{},onRenameStarted:{},onRename:{_ in},onInteraction:{_ in},onTrash:{multi.trashSelection()},onNewFolder:{},onNewFile:{_ in},onTemplate:{}))
            row.layoutSubtreeIfNeeded()
        }
        syncRow()
        let ctrlDown=NSEvent.mouseEvent(with:.leftMouseDown,location:NSPoint(x:20,y:17),modifierFlags:.control,timestamp:0,windowNumber:0,context:nil,eventNumber:1,clickCount:1,pressure:1)!
        let ctrlUp=NSEvent.mouseEvent(with:.leftMouseUp,location:NSPoint(x:20,y:17),modifierFlags:.control,timestamp:0.1,windowNumber:0,context:nil,eventNumber:2,clickCount:1,pressure:0)!
        row.rightMouseDown(with:ctrlDown);syncRow();row.rightMouseUp(with:ctrlUp);syncRow()
        fileBoxCheck(multi.selection.urls.count==2 && row.menu(for:ctrlDown)==nil,"Ctrl-left click must multiselect without a context menu")
        let right=NSEvent.mouseEvent(with:.rightMouseDown,location:NSPoint(x:20,y:17),modifierFlags:[],timestamp:0.2,windowNumber:0,context:nil,eventNumber:3,clickCount:1,pressure:1)!
        fileBoxCheck(row.menu(for:right)?.items.contains{$0.title=="将 2 个项目移到废纸篓"}==true && multi.selection.urls.count==2,"Real right click retains the selected group")
        row.mouseDown(with:ctrlDown);syncRow();row.mouseUp(with:ctrlUp);syncRow()
        fileBoxCheck(multi.selection.urls.count==1 && !multi.selection.contains(secondMulti.url),"Ctrl-click again removes only that item")
        multi.selectAll();multi.trashSelection()
        for _ in 0..<100 where multi.fileOperationActive || multi.loading { try? await Task.sleep(for:.milliseconds(25)) }
        fileBoxCheck(multi.items.map{$0.url.lastPathComponent}==["Three.pdf"] && multi.selectedEntries.count==1,"Batch trash must retain failed items and their selection")
        let recycled=try FileManager.default.contentsOfDirectory(atPath:testBin.path)
        fileBoxCheck(recycled.count==2)
        multi.stop()
        print("Passed native Ctrl-left-click routing, toggle-off, right-click group menu and partial-failure batch trash with synthetic fixtures")
        let liveRoot=root.appendingPathComponent("Live",isDirectory:true)
        try FileManager.default.createDirectory(at:liveRoot,withIntermediateDirectories:true)
        var liveConfig=DesktopBoxConfiguration();liveConfig.folders=[try QuickFolder(url:liveRoot)]
        let live=DesktopBoxModel(liveConfig);live.refresh()
        func until(file:StaticString=#fileID,line:UInt=#line,_ predicate:()->Bool) async {
            for _ in 0..<100 { if predicate() { return };try? await Task.sleep(for:.milliseconds(50)) }
            fileBoxCheck(predicate(),"Directory event update timed out: path=\(live.pathComponents), items=\(live.items.map { $0.url.lastPathComponent }), loading=\(live.loading), error=\(live.error ?? "none")",file:file,line:line)
        }
        await until { !live.loading }
        let first=liveRoot.appendingPathComponent("Export.pdf")
        try Data("synthetic export fixture".utf8).write(to:first)
        await until { live.items.contains{$0.url.lastPathComponent=="Export.pdf"} }
        let renamedPDF=liveRoot.appendingPathComponent("Renamed.pdf")
        try FileManager.default.moveItem(at:first,to:renamedPDF)
        await until { live.items.contains{$0.url.lastPathComponent=="Renamed.pdf"} && !live.items.contains{$0.url.lastPathComponent=="Export.pdf"} }
        live.interaction(renamedPDF,active:true)
        try Data("replacement".utf8).write(to:liveRoot.appendingPathComponent("DuringEdit.pdf"),options:.atomic)
        try? await Task.sleep(for:.milliseconds(500))
        fileBoxCheck(!live.items.contains{$0.url.lastPathComponent=="DuringEdit.pdf"},"External updates must not replace the view while editing/dragging")
        live.interaction(renamedPDF,active:false)
        await until { live.items.contains{$0.url.lastPathComponent=="DuringEdit.pdf"} }
        for index in 0..<12 { try Data("fixture".utf8).write(to:liveRoot.appendingPathComponent("Batch\(index).pdf"),options:.atomic) }
        await until { live.items.count==14 }
        try FileManager.default.removeItem(at:renamedPDF)
        await until { !live.items.contains{$0.url.lastPathComponent=="Renamed.pdf"} }
        let nested=liveRoot.appendingPathComponent("Nested",isDirectory:true)
        try FileManager.default.createDirectory(at:nested,withIntermediateDirectories:true)
        await until { live.items.contains{$0.url.lastPathComponent=="Nested"} }
        live.enter(live.items.first{$0.url.lastPathComponent=="Nested"}!)
        fileBoxCheck(live.pathComponents==["Nested"],"Must navigate before external rename")
        await until { !live.loading && live.items.isEmpty }
        fileBoxCheck(live.pathComponents==["Nested"],"Initial nested read must preserve navigation")
        let nestedNew=liveRoot.appendingPathComponent("NestedNew",isDirectory:true)
        try FileManager.default.moveItem(at:nested,to:nestedNew)
        try Data().write(to:nestedNew.appendingPathComponent("Inside.pdf"))
        await until { live.pathComponents==["NestedNew"] && live.items.contains{$0.url.lastPathComponent=="Inside.pdf"} }
        live.navigate(to:[])
        await until { !live.loading && live.items.contains{$0.url.lastPathComponent=="NestedNew"} }
        live.stop()
        try Data().write(to:liveRoot.appendingPathComponent("Stopped.pdf"))
        try? await Task.sleep(for:.milliseconds(450));fileBoxCheck(live.items.isEmpty,"Stopped models must release their watcher")
        print("Passed directory events: external rename/export/delete, burst writes, edit deferral, nested directory rename, navigation and watcher stop")
        let closingRoot=root.appendingPathComponent("ClosingFixture",isDirectory:true)
        try FileManager.default.createDirectory(at:closingRoot,withIntermediateDirectories:true)
        let closingFile=closingRoot.appendingPathComponent("Queued.txt")
        try Data("owned fixture".utf8).write(to:closingFile)
        var closingConfig=DesktopBoxConfiguration();closingConfig.folders=[try QuickFolder(url:closingRoot)]
        let operationGate=DispatchSemaphore(value:0)
        let closingBox=DesktopBoxModel(closingConfig,recycle:{url,_ in
            operationGate.wait()
            try FileManager.default.moveItem(at:url,to:root.appendingPathComponent("RecycledFixture.txt"))
        })
        closingBox.refresh();await until{!closingBox.loading}
        fileBoxCheck(closingBox.isMonitoringDirectory)
        closingBox.selectedItem=closingFile;closingBox.trashSelection();closingBox.stop()
        operationGate.signal();await until{!closingBox.fileOperationActive}
        try? await Task.sleep(for:.milliseconds(500))
        fileBoxCheck(!closingBox.isMonitoringDirectory && closingBox.items.isEmpty && !closingBox.loading,"Completing an operation revived a closed file box")
        fileBoxCheck(FileManager.default.fileExists(atPath:root.appendingPathComponent("RecycledFixture.txt").path),"Closing must not cancel or damage an active file operation")
        for _ in 0..<20 {
            closingBox.refresh();await until{!closingBox.loading}
            fileBoxCheck(closingBox.isMonitoringDirectory)
            closingBox.stop();fileBoxCheck(!closingBox.isMonitoringDirectory)
        }
        print("Passed file operation completion after stop without watcher resurrection, and 20 directory monitor restart/teardown cycles")

        let transferSource=root.appendingPathComponent("TransferSource",isDirectory:true),transferDestination=root.appendingPathComponent("TransferDestination",isDirectory:true)
        try FileManager.default.createDirectory(at:transferSource,withIntermediateDirectories:true)
        try FileManager.default.createDirectory(at:transferDestination.appendingPathComponent("Inside"),withIntermediateDirectories:true)
        let sourceNote=transferSource.appendingPathComponent("Note.txt")
        try Data("owned clipboard fixture".utf8).write(to:sourceNote)
        var sourceConfig=DesktopBoxConfiguration();sourceConfig.folders=[try QuickFolder(url:transferSource)]
        var destinationConfig=DesktopBoxConfiguration();destinationConfig.folders=[try QuickFolder(url:transferDestination)]
        let sourceBox=DesktopBoxModel(sourceConfig),destinationBox=DesktopBoxModel(destinationConfig)
        func idle(_ box:DesktopBoxModel) async {
            for _ in 0..<200 where box.loading || box.fileOperationActive { try? await Task.sleep(for:.milliseconds(25)) }
            fileBoxCheck(!box.loading && !box.fileOperationActive,"File operation did not settle")
        }
        sourceBox.refresh();destinationBox.refresh();await idle(sourceBox);await idle(destinationBox)
        let clipboard=NSPasteboard.withUniqueName();defer { clipboard.releaseGlobally() }
        sourceBox.selectItem(sourceBox.items.first!.url);sourceBox.copySelection(to:clipboard)
        destinationBox.paste(from:clipboard);await idle(destinationBox)
        fileBoxCheck(FileManager.default.fileExists(atPath:sourceNote.path) && destinationBox.items.contains{$0.url.lastPathComponent=="Note.txt"},"Cmd-V must copy and preserve its source")
        destinationBox.duplicateSelection();await idle(destinationBox)
        fileBoxCheck(destinationBox.items.contains{$0.url.lastPathComponent=="Note 2.txt"},"Duplicate must not overwrite the original")
        destinationBox.navigate(to:["Inside"]);await idle(destinationBox)
        destinationBox.paste(move:true,from:clipboard);await idle(destinationBox)
        fileBoxCheck(!FileManager.default.fileExists(atPath:sourceNote.path) && destinationBox.items.first?.url.lastPathComponent=="Note.txt","Option-Cmd-V must move to the current nested directory")
        var revealed:URL?
        destinationBox.openCurrentInFinder(using:{revealed=$0;return true})
        fileBoxCheck(revealed?.path.hasSuffix("TransferDestination/Inside")==true,"Finder action must open the actual browsed directory")
        destinationBox.navigateHistory(back:true);await idle(destinationBox);fileBoxCheck(destinationBox.pathComponents.isEmpty)
        destinationBox.moveSelection(1,extend:false);destinationBox.moveSelection(1,extend:true);fileBoxCheck(destinationBox.selectedEntries.count==2)
        destinationBox.navigateHistory(back:false);await idle(destinationBox);fileBoxCheck(destinationBox.pathComponents==["Inside"])
        let later=transferSource.appendingPathComponent("Later.txt");try Data().write(to:later)
        sourceBox.refresh();await idle(sourceBox);sourceBox.selectItem(sourceBox.items.first{$0.url.lastPathComponent=="Later.txt"}!.url);sourceBox.copySelection(to:clipboard)
        destinationBox.paste(move:true,from:clipboard);clipboard.clearContents();clipboard.setString("synthetic clipboard changed during transfer",forType:.string)
        await idle(destinationBox);fileBoxCheck(clipboard.string(forType:.string)=="synthetic clipboard changed during transfer","A completed move must not overwrite a newer clipboard")
        fileBoxCheck(DesktopBoxInputHost.isTextInput(NSTextView()) && DesktopBoxInputHost.isTextInput(NSTextField()) && !DesktopBoxInputHost.isTextInput(NSView()))
        let inputWindow=NSWindow(contentRect:NSRect(x:0,y:0,width:320,height:180),styleMask:.titled,backing:.buffered,defer:false)
        inputWindow.isReleasedWhenClosed=false
        let canvas=NSView(frame:NSRect(x:0,y:0,width:320,height:180));inputWindow.contentView=canvas
        let input=DesktopBoxInputHost(frame:canvas.bounds);canvas.addSubview(input)
        input.folderAvailable=true;application.activate(ignoringOtherApps:true);inputWindow.makeKeyAndOrderFront(nil)
        try? await Task.sleep(for:.milliseconds(200))
        inputWindow.makeKey();inputWindow.makeFirstResponder(input)
        var commands:[DesktopBoxCommand]=[];input.command={commands.append($0)}
        func keyEvent(_ code:UInt16,_ flags:NSEvent.ModifierFlags)->NSEvent {
            NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:flags,timestamp:0,windowNumber:inputWindow.windowNumber,context:nil,characters:"a",charactersIgnoringModifiers:"a",isARepeat:false,keyCode:code)!
        }
        let copyKey=keyEvent(8,.command)
        fileBoxCheck(input.route(copyKey)==nil && commands==[.copy],"Owned-window command must be consumed exactly once: key=\(inputWindow.isKeyWindow), visible=\(inputWindow.isVisible), rect=\(input.visibleRect), eventWindow=\(copyKey.window === inputWindow), commands=\(commands)")
        let plainKey=keyEvent(0,[]);fileBoxCheck(input.route(plainKey) === plainKey && commands.count==1)
        let editor=NSTextView(frame:NSRect(x:5,y:5,width:150,height:40));canvas.addSubview(editor);inputWindow.makeFirstResponder(editor)
        let selectText=keyEvent(0,.command);fileBoxCheck(input.route(selectText) === selectText && commands.count==1,"Editing shortcuts must reach the native text editor unchanged")
        editor.removeFromSuperview();inputWindow.makeFirstResponder(input)
        func mouse(_ type:NSEvent.EventType,_ time:TimeInterval)->NSEvent {
            NSEvent.mouseEvent(with:type,location:NSPoint(x:40,y:40),modifierFlags:[],timestamp:time,windowNumber:inputWindow.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:0)!
        }
        let left=mouse(.leftMouseDown,1);fileBoxCheck(input.route(left) === left)
        fileBoxCheck(input.route(mouse(.rightMouseDown,1.1))==nil)
        fileBoxCheck(input.route(mouse(.leftMouseUp,1.11))==nil && commands.count==1)
        fileBoxCheck(input.route(mouse(.rightMouseUp,1.12))==nil && commands.last == .openFinder && commands.count==2)
        fileBoxCheck(input.route(mouse(.rightMouseDown,2))==nil)
        fileBoxCheck(input.route(mouse(.leftMouseDown,2.1))==nil)
        fileBoxCheck(input.route(mouse(.rightMouseUp,2.11))==nil)
        fileBoxCheck(input.route(mouse(.leftMouseUp,2.12))==nil && commands.count==3)
        let menu=input.directoryMenu(pasteableOverride:false)
        fileBoxCheck(menu.items.first?.title=="在访达中打开" && menu.items.first?.keyEquivalent=="f")
        fileBoxCheck(menu.items.first?.keyEquivalentModifierMask==[.command,.shift])
        input.enabled=false;fileBoxCheck(input.route(copyKey) === copyKey && commands.count==3)
        input.stop();inputWindow.close()
        print("Passed owned-window input consumption, normal/text-editor passthrough, both real mouse-route chord orders, disabled-view passthrough and Finder menu shortcut")
        let windowsBefore=Set(NSApp.windows.map(ObjectIdentifier.init))
        let actualController=DesktopFileBoxController(preferences:prefs,configURL:root.appendingPathComponent("keyboard-window.json"))
        actualController.create()
        let actualModel=actualController.models.first!;actualModel.add([transferDestination]);await idle(actualModel)
        for _ in 0..<10 { try? await Task.sleep(for:.milliseconds(25)) }
        guard let actualWindow=NSApp.windows.first(where:{!windowsBefore.contains(ObjectIdentifier($0)) && $0.title=="窗匣 · 桌面文件盒"}),let content=actualWindow.contentView else { fileBoxFailure("Missing synthetic file-box window") }
        content.layoutSubtreeIfNeeded()
        func inputView(_ view:NSView)->DesktopBoxInputHost? {
            if let input=view as? DesktopBoxInputHost {return input}
            for child in view.subviews { if let input=inputView(child) {return input} };return nil
        }
        guard let actualInput=inputView(content) else { fileBoxFailure("File area has no input bridge") }
        fileBoxCheck(actualInput.frame.width>100 && actualInput.frame.height>20,"SwiftUI file-area event bridge must fill its visible content")
        // Closing the preceding fixture can asynchronously deactivate this
        // command-line test app. Establish the foreground explicitly before
        // simulating a keyboard event (no real click activates it here).
        application.activate(ignoringOtherApps:true)
        try? await Task.sleep(for:.milliseconds(200))
        actualWindow.makeKeyAndOrderFront(nil);actualWindow.makeFirstResponder(actualInput)
        fileBoxCheck(actualWindow.isKeyWindow && application.isActive,"Native fixture is not foreground; cannot verify a keyboard shortcut")
        let allKey=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:.command,timestamp:0,windowNumber:actualWindow.windowNumber,context:nil,characters:"a",charactersIgnoringModifiers:"a",isARepeat:false,keyCode:0)!
        fileBoxCheck(actualInput.route(allKey)==nil && actualModel.selectedEntries.count==actualModel.items.count && actualModel.items.count>1,"Actual SwiftUI file box must handle Cmd-A after clicking blank space")
        actualModel.selectedItem=nil
        let queuedAll=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:.command,timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:actualWindow.windowNumber,context:nil,characters:"a",charactersIgnoringModifiers:"a",isARepeat:false,keyCode:0)!
        // A fresh synthetic event enters only this test application's queue.
        // No OS/global event is posted and no user event is replayed.
        NSApp.postEvent(queuedAll,atStart:false)
        for _ in 0..<100 where actualModel.selectedEntries.count != actualModel.items.count { try? await Task.sleep(for:.milliseconds(20)) }
        fileBoxCheck(actualModel.selectedEntries.count==actualModel.items.count,"Real NSApplication event dispatch must reach the file-box shortcut monitor")
        print("Passed Cocoa event-loop delivery through the actual local keyboard monitor")
        let actualClipboard=NSPasteboard.withUniqueName();defer {actualClipboard.releaseGlobally()};actualModel.clipboard=actualClipboard
        let chosen=actualModel.items.first(where:{!$0.directory})!
        fileBoxCheck(actualModel.selectContextTargets([chosen.url]))
        for _ in 0..<4 {try? await Task.sleep(for:.milliseconds(25))}
        let queuedCopy=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:.command,timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:actualWindow.windowNumber,context:nil,characters:"c",charactersIgnoringModifiers:"c",isARepeat:false,keyCode:8)!
        NSApp.postEvent(queuedCopy,atStart:false)
        for _ in 0..<100 where actualClipboard.pasteboardItems?.isEmpty != false {try? await Task.sleep(for:.milliseconds(20))}
        func clipboardPaths()->[String] { (actualClipboard.readObjects(forClasses:[NSURL.self],options:[.urlReadingFileURLsOnly:true]) as? [NSURL] ?? []).map{($0 as URL).path} }
        fileBoxCheck(clipboardPaths()==[chosen.url.path],"Cocoa Cmd-C must copy the selected file URL, not label text")
        actualClipboard.clearContents();actualWindow.makeFirstResponder(actualInput)
        fileBoxCheck(NSApp.sendAction(#selector(DesktopBoxInputHost.copy(_:)),to:nil,from:nil) && clipboardPaths()==[chosen.url.path],"Native Edit/Copy responder-chain action must work")
        print("Passed actual Cocoa Cmd-C and native Edit/Copy using an isolated clipboard")
        func rows(_ view:NSView)->[DesktopBoxItemRow] {
            (view as? DesktopBoxItemRow).map{[$0]} ?? view.subviews.flatMap{rows($0)}
        }
        let liveRows=rows(content).filter{!$0.visibleRect.isEmpty}
        fileBoxCheck(!liveRows.isEmpty)
        for row in liveRows {
            let point=row.convert(NSPoint(x:row.visibleRect.midX,y:row.visibleRect.midY),to:nil)
            let event=NSEvent.mouseEvent(with:.rightMouseDown,location:point,modifierFlags:[],timestamp:10,windowNumber:actualWindow.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:0)!
            guard let request=actualInput.prepareContext(for:event) else {fileBoxFailure("No row context request")}
            fileBoxCheck(request.itemID==row.contextItemID,"Right-click must target the exact row, including bottom rows")
            request.finish()
        }
        print("Passed hit testing in actual flipped SwiftUI content, including every visible row")
        for index in 0..<24 { try Data().write(to:transferDestination.appendingPathComponent("Scroll\(index).txt")) }
        actualModel.refresh();await idle(actualModel)
        var narrow=actualWindow.frame;narrow.size=NSSize(width:380,height:260);actualWindow.setFrame(narrow,display:true)
        for _ in 0..<8 {try? await Task.sleep(for:.milliseconds(25))}
        func scrollViews(_ view:NSView)->[NSScrollView] { (view as? NSScrollView).map{[$0]} ?? view.subviews.flatMap{scrollViews($0)} }
        guard let scroller=scrollViews(content).first(where:{($0.documentView?.bounds.height ?? 0)>$0.contentView.bounds.height+50}) else {fileBoxFailure("Missing actual file-list scroller")}
        let document=scroller.documentView!,clip=scroller.contentView
        clip.scroll(to:NSPoint(x:clip.bounds.minX,y:document.isFlipped ? max(document.bounds.minY,document.bounds.maxY-clip.bounds.height) : document.bounds.minY));scroller.reflectScrolledClipView(clip)
        for _ in 0..<8 {try? await Task.sleep(for:.milliseconds(25))}
        guard let bottom=rows(content).filter({!$0.visibleRect.isEmpty && $0.contextItemID?.pathExtension=="txt"}).min(by:{$0.convert(NSPoint(x:0,y:$0.visibleRect.midY),to:nil).y < $1.convert(NSPoint(x:0,y:$1.visibleRect.midY),to:nil).y}),let bottomID=bottom.contextItemID else {fileBoxFailure("Missing bottom file row")}
        let bottomPoint=bottom.convert(NSPoint(x:bottom.visibleRect.midX,y:bottom.visibleRect.midY),to:nil)
        let bottomEvent=NSEvent.mouseEvent(with:.rightMouseDown,location:bottomPoint,modifierFlags:[],timestamp:30,windowNumber:actualWindow.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:0)!
        guard let bottomRequest=actualInput.prepareContext(for:bottomEvent) else {fileBoxFailure("Missing bottom-row menu")}
        fileBoxCheck(bottomRequest.itemID==bottomID,"Last visible single-column file must own its context menu")
        clip.scroll(to:NSPoint(x:clip.bounds.minX,y:document.isFlipped ? document.bounds.minY : max(document.bounds.minY,document.bounds.maxY-clip.bounds.height)));scroller.reflectScrolledClipView(clip)
        for _ in 0..<6 {try? await Task.sleep(for:.milliseconds(25))}
        bottomRequest.menu.performActionForItem(at:bottomRequest.menu.items.firstIndex{$0.title=="复制"}!)
        fileBoxCheck(clipboardPaths()==[bottomID.path],"Scrolling during menu delay must not copy the row now under the pointer")
        bottomRequest.finish()
        print("Passed narrow single-column bottom-row targeting and frozen Copy after scrolling away/reusing rows")
        actualInput.stop();actualController.shutdown();actualWindow.close()
        print("Passed actual SwiftUI file-area event bridge sizing and blank-space keyboard routing with synthetic directory")
        let menuRow=DesktopBoxItemRow(frame:NSRect(x:0,y:0,width:240,height:28))
        let firstURL=URL(fileURLWithPath:"/WindowNest-Synthetic-Menu/First.pdf"),secondURL=URL(fileURLWithPath:"/WindowNest-Synthetic-Menu/Second.pdf")
        var acted:[URL]=[]
        func menuConfig(_ url:URL)->DesktopBoxItemCell {
            DesktopBoxItemCell(item:DesktopBoxItem(url:url,directory:false),icon:NSImage(size:NSSize(width:26,height:26)),large:false,selected:true,selectedURLs:[url],renameRequested:false,disabled:false,accent:.systemBlue,reducedMotion:true,onSelect:{_,_ in},onSelectAll:{},onDeselect:{},onOpen:{acted=[url]},onPreview:{},onRenameStarted:{},onRename:{_ in},onInteraction:{_ in},onTrash:{acted=[url]},onNewFolder:{},onNewFile:{_ in},onTemplate:{},onCommand:{_ in},onContextCommand:{_,urls in acted=urls})
        }
        menuRow.update(menuConfig(firstURL))
        let menuEvent=NSEvent.mouseEvent(with:.rightMouseDown,location:NSPoint(x:20,y:14),modifierFlags:[],timestamp:0,windowNumber:0,context:nil,eventNumber:1,clickCount:1,pressure:0)!
        let frozen=menuRow.menu(for:menuEvent)!
        menuRow.update(menuConfig(secondURL))
        let copyIndex=frozen.items.firstIndex{$0.title=="复制"}!
        frozen.performActionForItem(at:copyIndex);fileBoxCheck(acted==[firstURL],"A reused row must not retarget an already-created menu")
        frozen.performActionForItem(at:0);fileBoxCheck(acted==[firstURL])
        let appA=URL(fileURLWithPath:"/Applications/SyntheticA.app"),appB=URL(fileURLWithPath:"/Applications/SyntheticB.app")
        var providerCalls=0,openedDocuments:[URL]=[],openedApp:URL?,otherDocuments:[URL]=[]
        let openMenu=DesktopOpenWithMenu(documents:[firstURL],applications:{_ in providerCalls+=1;return[appA,appB]},defaultApplication:{_ in appB},icon:{_ in nil},opener:{urls,app,done in openedDocuments=urls;openedApp=app;done(nil)},other:{otherDocuments=$0})
        fileBoxCheck(providerCalls==0,"Application lookup must remain lazy")
        openMenu.populate();fileBoxCheck(providerCalls==1 && openMenu.items.first?.title=="SyntheticB（默认）")
        openMenu.performActionForItem(at:0);fileBoxCheck(openedDocuments==[firstURL] && openedApp==appB)
        openMenu.performActionForItem(at:openMenu.items.count-1);fileBoxCheck(otherDocuments==[firstURL])
        openMenu.populate();fileBoxCheck(providerCalls==1)
        let emptyOpen=DesktopOpenWithMenu(documents:[firstURL],applications:{_ in []},defaultApplication:{_ in nil},icon:{_ in nil},other:{otherDocuments=$0})
        emptyOpen.populate();fileBoxCheck(emptyOpen.items.last?.title=="其他…" && emptyOpen.items.last?.isEnabled==true)
        print("Passed immutable menu targets after row reuse, lazy Open With discovery, default ordering, exact app/document dispatch and Other fallback")
        sourceBox.stop();destinationBox.stop()
        print("Passed isolated clipboard copy/paste, duplicate collision, nested move, current-directory Finder action, back/forward, Shift-arrow selection and clipboard-change preservation")
        print("Passed desktop-box listing, nested drops, duplicate rejection, target containment, tabs, persistence and private storage")
    }
}
