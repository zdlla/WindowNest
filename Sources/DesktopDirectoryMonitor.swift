import Foundation
import CoreServices
import Darwin

/// A burst is delivered once on the main queue. Stopping drops pending work,
/// including notifications already queued by FSEvents before stream teardown.
final class DesktopDirectoryDelivery:@unchecked Sendable {
    private let lock=NSLock()
    private var changed:(()->Void)?
    private var pending=false
    init(_ changed:@escaping ()->Void) {self.changed=changed}
    func signal() {
        lock.lock()
        guard changed != nil,!pending else {lock.unlock();return}
        pending=true;lock.unlock()
        DispatchQueue.main.asyncAfter(deadline:.now()+0.12) { [weak self] in
            guard let self else {return}
            self.lock.lock();self.pending=false;let action=self.changed;self.lock.unlock()
            action?()
        }
    }
    func stop() {lock.lock();changed=nil;lock.unlock()}
}

/// Kernel-backed notifications, with no periodic directory scan or file reads.
final class DesktopDirectoryMonitor {
    private final class Context {
        let path:String
        let delivery:DesktopDirectoryDelivery
        init(_ path:String,_ delivery:DesktopDirectoryDelivery) { self.path=path;self.delivery=delivery }
    }
    private let delivery:DesktopDirectoryDelivery
    private var stream:FSEventStreamRef?
    private var descriptor:Int32
    private var directoryEvents:DispatchSourceFileSystemObject?
    private let queue=DispatchQueue(label:"WindowNest.directory-events",qos:.utility)
    init(directory:URL,changed:@escaping ()->Void)throws {
        delivery=DesktopDirectoryDelivery(changed)
        let directory=directory.standardizedFileURL.resolvingSymlinksInPath()
        descriptor=open(directory.path,O_EVTONLY)
        guard descriptor >= 0 else { throw CocoaError(.fileReadNoPermission) }
        // A direct vnode watch also covers folders excluded by the FSEvents
        // service (for example temporary/export destinations), without polling.
        let events=DispatchSource.makeFileSystemObjectSource(fileDescriptor:descriptor,eventMask:[.write,.extend,.attrib,.link,.rename,.delete,.revoke],queue:queue)
        let delivery=self.delivery
        events.setEventHandler {delivery.signal()}
        let fd=descriptor
        events.setCancelHandler { close(fd) }
        directoryEvents=events
        events.resume()
        let box=Context(directory.path,delivery)
        var context=FSEventStreamContext(version:0,info:Unmanaged.passUnretained(box).toOpaque(),retain:{ pointer in
            guard let pointer else { return nil };return UnsafeRawPointer(Unmanaged<Context>.fromOpaque(pointer).retain().toOpaque())
        },release:{ pointer in if let pointer { Unmanaged<Context>.fromOpaque(pointer).release() } },copyDescription:nil)
        stream=FSEventStreamCreate(nil,{ _,info,count,rawPaths,flags,_ in
            guard let info else { return }
            let box=Unmanaged<Context>.fromOpaque(info).takeUnretainedValue()
            guard let paths=Unmanaged<CFArray>.fromOpaque(rawPaths).takeUnretainedValue() as? [String] else {box.delivery.signal();return}
            for i in 0..<min(count,paths.count) {
                let path=URL(fileURLWithPath:paths[i]).standardizedFileURL.resolvingSymlinksInPath().path
                let urgent=flags[i] & FSEventStreamEventFlags(kFSEventStreamEventFlagRootChanged | kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagUserDropped | kFSEventStreamEventFlagKernelDropped) != 0
                if urgent || path==box.path || URL(fileURLWithPath:path).deletingLastPathComponent().path==box.path {
                    box.delivery.signal();break
                }
            }
        },&context,[directory.path] as CFArray,FSEventStreamEventId(kFSEventStreamEventIdSinceNow),0.12,
            FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagWatchRoot | kFSEventStreamCreateFlagNoDefer))
        guard let stream else { return }
        FSEventStreamSetDispatchQueue(stream,queue)
        guard FSEventStreamStart(stream) else { FSEventStreamInvalidate(stream);FSEventStreamRelease(stream);self.stream=nil;return }
    }
    var currentDirectory:URL? {
        var bytes=[CChar](repeating:0,count:Int(MAXPATHLEN))
        guard fcntl(descriptor,F_GETPATH,&bytes)==0 else { return nil }
        // Foundation and F_GETPATH can use different aliases for the same
        // macOS directory (/var vs /private/var). Compare in one URL form.
        return URL(fileURLWithPath:String(cString:bytes),isDirectory:true).standardizedFileURL.resolvingSymlinksInPath()
    }
    deinit {
        delivery.stop()
        if let stream { FSEventStreamStop(stream);FSEventStreamInvalidate(stream);FSEventStreamRelease(stream) }
        directoryEvents?.cancel()
    }
}
