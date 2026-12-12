import AppKit
import SwiftUI
import Combine

private struct UpdatePreferences:Codable {
    var automatic=true
    var lastCheck:Date?
    var notifiedVersion:String?
    var lastAttempt:Date?
}
@MainActor final class UpdateController:ObservableObject {
    @Published private(set) var busy=false
    @Published private(set) var status=""
    @Published private(set) var available:VerifiedUpdate?
    @Published private(set) var automatic=true
    var mayInstall:()->Bool = { true }
    let currentVersion=Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "0.0.0"
    private let url:URL
    private var preferences=UpdatePreferences()
    private var task:Task<Void,Never>?
    init() {
        url=FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("WindowNest/update-settings.json")
        if let data=try? Data(contentsOf:url),let saved=try? JSONDecoder().decode(UpdatePreferences.self,from:data) { preferences=saved }
        automatic=preferences.automatic
    }
    private func save() { try? PrivateStorage.write(JSONEncoder().encode(preferences),to:url) }
    func setAutomatic(_ value:Bool) { automatic=value;preferences.automatic=value;save() }
    func checkIfDue() {
        let now=Date()
        guard automatic,!busy else { return }
        if let success=preferences.lastCheck,success<=now,now.timeIntervalSince(success)<86400 { return }
        if let attempt=preferences.lastAttempt,attempt<=now,now.timeIntervalSince(attempt)<1800 { return }
        check(manual:false)
    }
    func check(manual:Bool=true) {
        guard !busy else { return };busy=true;status="正在检查更新…"
        preferences.lastAttempt=Date();available=nil;save()
        task=Task { @MainActor in
            var handedOff=false
            defer { if !handedOff { self.busy=false } }
            do {
                let update=try await UpdateFeed.latest()
                guard let next=ReleaseVersion(update.manifest.version),let current=ReleaseVersion(self.currentVersion) else { throw UpdateError.invalidManifest }
                self.preferences.lastCheck=Date();self.save()
                if next>current {
                    self.available=update;self.status="发现新版 \(update.manifest.version)"
                    if manual || (self.automatic && self.preferences.notifiedVersion != update.manifest.version) {
                        self.preferences.notifiedVersion=update.manifest.version;self.save()
                        let alert=NSAlert();alert.messageText="发现窗匣 \(update.manifest.version)"
                        alert.informativeText=String(update.manifest.notes.prefix(1800))+"\n\n更新只替换 App，保留本机设置、文件盒绑定、布局和个人文件。"
                        alert.addButton(withTitle:"下载并更新");alert.addButton(withTitle:"稍后")
                        if alert.runModal() == .alertFirstButtonReturn {
                            self.busy=false;handedOff=true;self.install(update)
                        }
                    }
                } else { self.available=nil;self.status="已是最新版本（\(self.currentVersion)）" }
            } catch { self.status="检查失败：\(error.localizedDescription)" }
        }
    }
    func install(_ update:VerifiedUpdate) {
        guard !busy else { return }
        guard mayInstall() else { status="请先等待文件移动或重命名完成，再安装更新。";return }
        guard let minimum=UpdatePolicy.minimumOS(update.manifest.minimumSystemVersion),
              ProcessInfo.processInfo.isOperatingSystemAtLeast(minimum) else { status=UpdateError.systemTooOld.localizedDescription;return }
        guard let next=ReleaseVersion(update.manifest.version),let current=ReleaseVersion(currentVersion),next>current else {
            status="已是最新版本";return
        }
        let target=Bundle.main.bundleURL.standardizedFileURL
        guard target.pathExtension=="app",!target.path.contains("AppTranslocation"),FileManager.default.isWritableFile(atPath:target.deletingLastPathComponent().path) else {
            status="请先将窗匣安装到可写的应用程序文件夹，再更新。";return
        }
        busy=true;status="正在下载并核验更新…"
        task=Task { @MainActor in
            let work=url.deletingLastPathComponent().appendingPathComponent("Updates/\(UUID()).noindex",isDirectory:true)
            var handedOff=false
            defer { if !handedOff { try? FileManager.default.removeItem(at:work) } }
            do {
                let session=UpdateFeed.session();defer { session.finishTasksAndInvalidate() }
                let (download,response)=try await session.download(from:update.downloadURL)
                guard (response as? HTTPURLResponse)?.statusCode==200 else { throw UpdateError.invalidArchive }
                let staged=try await Task.detached(priority:.utility) {
                    try PrivateStorage.ensureDirectory(work.deletingLastPathComponent())
                    try PrivateStorage.ensureDirectory(work)
                    let archive=work.appendingPathComponent("update.zip")
                    try FileManager.default.moveItem(at:download,to:archive)
                    return try UpdateInstallation.prepare(archive:archive,work:work,manifest:update.manifest)
                }.value
                guard self.mayInstall() else { throw UpdateError.installation("文件操作仍在进行，请完成后重新更新。") }
                guard let script=Bundle.main.url(forResource:"install-update",withExtension:"sh") else { throw UpdateError.installation("安装组件缺失。") }
                let process=Process();process.executableURL=URL(fileURLWithPath:"/bin/sh")
                process.arguments=[script.path,String(getpid()),staged.path,target.path,work.path]
                process.standardInput=FileHandle.nullDevice;process.standardOutput=FileHandle.nullDevice;process.standardError=FileHandle.nullDevice
                try process.run();handedOff=true;self.status="即将重启，配置与文件会保留。";NSApp.terminate(nil)
            } catch { self.status="更新未完成：\(error.localizedDescription)";self.busy=false }
        }
    }
}
enum UpdateInstallation {
    static func run(_ executable:String,_ arguments:[String])throws->Data {
        let process=Process(),pipe=Pipe();process.executableURL=URL(fileURLWithPath:executable);process.arguments=arguments
        process.environment=["PATH":"/usr/bin:/bin","LC_ALL":"en_US.UTF-8"]
        process.standardOutput=pipe;process.standardError=FileHandle.nullDevice
        try process.run();let data=pipe.fileHandleForReading.readDataToEndOfFile();process.waitUntilExit()
        guard process.terminationStatus==0 else { throw UpdateError.invalidArchive };return data
    }
    static func prepare(archive:URL,work:URL,manifest:UpdateManifest)throws->URL {
        // ZipInfo 6.0 replaces C1 bytes in the UTF-8 app name with '?'.
        // Inspect the already signature/hash-verified archive with libarchive.
        try UpdatePolicy.verifyArchive(archive,manifest:manifest)
        let listing=try run("/usr/bin/tar",["-tf",archive.path])
        guard listing.count<2*1024*1024,let text=String(data:listing,encoding:.utf8) else { throw UpdateError.invalidArchive }
        let entries=text.split(separator:"\n")
        guard !entries.isEmpty,Set(entries).count==entries.count,entries.allSatisfy({ !$0.hasPrefix("/") && !$0.split(separator:"/").contains("..") && $0.hasPrefix("窗匣.app/") && !$0.contains("\\") }) else { throw UpdateError.invalidArchive }
        let output=work.appendingPathComponent("payload",isDirectory:true)
        try FileManager.default.createDirectory(at:output,withIntermediateDirectories:true)
        _=try run("/usr/bin/ditto",["-x","-k",archive.path,output.path])
        let app=output.appendingPathComponent("窗匣.app",isDirectory:true)
        guard let walker=FileManager.default.enumerator(at:output,includingPropertiesForKeys:[.isSymbolicLinkKey]) else {throw UpdateError.invalidArchive}
        for case let file as URL in walker {
            guard try file.resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink == false else {throw UpdateError.invalidArchive}
        }
        let info=try PropertyListSerialization.propertyList(from:Data(contentsOf:app.appendingPathComponent("Contents/Info.plist")),format:nil) as? [String:Any]
        guard info?["CFBundleIdentifier"] as? String == "local.windownest.app",info?["CFBundleShortVersionString"] as? String == manifest.version,
              String(describing:info?["CFBundleVersion"] ?? "") == String(manifest.build) else { throw UpdateError.invalidArchive }
        _=try run("/usr/bin/codesign",["--verify","--deep","--strict",app.path]);return app
    }
}
struct UpdateSettings:View {
    @ObservedObject var controller:UpdateController
    var body:some View {
        Section {
            HStack {
                Text("当前版本 \(controller.currentVersion)");Spacer()
                Button(controller.busy ? "正在处理…" : "检查更新") { controller.check() }.disabled(controller.busy)
            }
            Toggle("自动检查更新并提醒",isOn:Binding(get:{controller.automatic},set:{controller.setAutomatic($0)}))
            if !controller.status.isEmpty { Text(controller.status).font(.system(size:12)).foregroundStyle(.secondary) }
            if let update=controller.available { Button("下载并更新至 \(update.manifest.version)") { controller.install(update) }.disabled(controller.busy) }
            Link("GitHub 发行页面",destination:UpdatePolicy.releasesURL)
        } header:{ Text("软件更新") } footer:{ Text("每天首次激活时检查，失败后半小时可重试。仅向 GitHub 请求公开版本信息，不上传文件、目录、索引或设置。更新保留本机数据，安装包经过签名及校验和核验。") }
    }
}
