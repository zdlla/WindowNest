import AppKit
@preconcurrency import ApplicationServices

@main struct StabilityTests {
    @MainActor static func main() async {
        let image=NSImage()
        func row(_ id:UUID=UUID(),pid:pid_t=71,server:CGWindowID?=nil,element:AXUIElement?=nil)->WindowRecord {
            WindowRecord(id:id,pid:pid,appName:"Fixture",bundleID:"fixture",icon:image,title:"Same title",document:nil,label:"Same title",minimized:false,fullScreen:false,hidden:false,element:element,cgID:server,controls:WindowControlCapabilities(close:element != nil))
        }
        let sameID=UUID(),element=AXUIElementCreateApplication(71)
        let rich=WindowRecord.normalizedCatalog([row(sameID,server:1),row(server:1,element:element)])
        precondition(rich.count==1 && rich[0].id==sameID && rich[0].element != nil && rich[0].controls.close)
        let distinct=WindowRecord.normalizedCatalog([row(sameID,server:1),row(sameID,server:2),row(sameID,pid:72,server:1)])
        precondition(distinct.count==3 && Set(distinct.map(\.id)).count==3,"Identity collision lost a different window")
        precondition(WindowRecord.normalizedCatalog([row(element:element),row(element:AXUIElementCreateApplication(71))]).count==1,"Duplicate AX handle survived")
        precondition(WindowRecord.normalizedCatalog([row(),row()]).count==2,"Equal titles must not merge distinct unknown windows")
        let many=(1...2000).map{row(server:UInt32($0))}
        let start=ProcessInfo.processInfo.systemUptime
        for _ in 0..<20 {
            let clean=WindowRecord.normalizedCatalog(many+many)
            precondition(clean.count==2000 && clean.map(\.id)==many.map(\.id))
        }
        print("Passed 2,000-window/4,000-record normalization stress, collisions and AX enrichment in \(String(format:"%.3f",ProcessInfo.processInfo.systemUptime-start))s")

        let queue=DispatchQueue(label:"stability.fixture")
        let blocked=DispatchSemaphore(value:0)
        queue.async {blocked.wait()}
        var deliveries=0,records=0
        let inbox=WindowObservationInbox(queue:queue) {events in deliveries+=1;records+=events.count}
        let key:UInt=0x574e
        WindowObservationInbox.register(inbox,key:key)
        DispatchQueue.concurrentPerform(iterations:10000) {_ in WindowObservationInbox.receive(key:key,element:element,notification:kAXFocusedWindowChangedNotification as String)}
        for _ in 0..<10000 {inbox.receive(element,kAXWindowCreatedNotification as String)}
        blocked.signal();queue.sync {}
        precondition(deliveries==1 && records==256,"AX notification flood was not bounded")
        WindowObservationInbox.unregister(key:key)
        WindowObservationInbox.receive(key:key,element:element,notification:kAXWindowCreatedNotification as String)
        inbox.receive(element,kAXWindowCreatedNotification as String);queue.sync {}
        precondition(deliveries==1,"Removed observer still delivered work")
        for index in 0..<500 {
            let held=DispatchSemaphore(value:0);queue.async{held.wait()}
            let box=WindowObservationInbox(queue:queue){_ in preconditionFailure("Stopped inbox delivered a callback")}
            WindowObservationInbox.register(box,key:UInt(index));box.receive(element,kAXUIElementDestroyedNotification as String)
            WindowObservationInbox.unregister(key:UInt(index));held.signal();queue.sync {}
        }
        print("Passed 20,000 AX notifications with one bounded drain, concurrent registry lookup and 500 queued teardown cycles; no remote AX calls")
        var directoryCalls=0
        let delivery=DesktopDirectoryDelivery {directoryCalls+=1}
        DispatchQueue.concurrentPerform(iterations:10000){_ in delivery.signal()}
        try? await Task.sleep(for:.milliseconds(200))
        precondition(directoryCalls==1,"Directory burst flooded main queue")
        delivery.signal();delivery.stop()
        try? await Task.sleep(for:.milliseconds(200))
        precondition(directoryCalls==1,"Stopped directory delivery ran pending work")
        print("Passed 10,000 directory notifications coalesced once and stop-before-delivery cancellation")
    }
}
