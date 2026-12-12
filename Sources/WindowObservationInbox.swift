import AppKit
import ApplicationServices

/// AX callbacks may arrive while an observer is being removed. A locked registry
/// replaces unretained raw owner pointers; a callback takes a strong inbox first.
/// At most one queued drain and 256 lifecycle records are retained per app.
final class WindowObservationInbox {
    struct Event { let element:AXUIElement;let destroyed:Bool }
    private let lock=NSLock()
    private let queue:DispatchQueue
    private var handler:(([Event])->Void)?
    private var pending:[Event]=[]
    private var scheduled=false
    init(queue:DispatchQueue,handler:@escaping ([Event])->Void) {self.queue=queue;self.handler=handler}
    func receive(_ element:AXUIElement,_ notification:String) {
        lock.lock()
        guard handler != nil else {lock.unlock();return}
        if notification==kAXWindowCreatedNotification as String || notification==kAXUIElementDestroyedNotification as String {
            let destroyed=notification==kAXUIElementDestroyedNotification as String
            // Overflow falls back to the next normal inventory refresh. Never
            // grow an unbounded queue when another application is misbehaving.
            if pending.count<256 { pending.append(Event(element:element,destroyed:destroyed)) }
        }
        let submit = !scheduled;scheduled=true
        lock.unlock()
        if submit {queue.async { [weak self] in self?.drain() }}
    }
    private func drain() {
        lock.lock();let events=pending;pending.removeAll(keepingCapacity:true);scheduled=false;let action=handler;lock.unlock()
        action?(events)
    }
    func stop() {lock.lock();handler=nil;pending.removeAll();lock.unlock()}
    private static let registryLock=NSLock()
    private static var registry:[UInt:WindowObservationInbox]=[:]
    static func key(_ observer:AXObserver)->UInt {UInt(bitPattern:Unmanaged.passUnretained(observer).toOpaque())}
    static func register(_ inbox:WindowObservationInbox,key:UInt) {registryLock.lock();registry[key]=inbox;registryLock.unlock()}
    static func unregister(key:UInt) {
        registryLock.lock();let inbox=registry.removeValue(forKey:key);registryLock.unlock();inbox?.stop()
    }
    static func receive(key:UInt,element:AXUIElement,notification:String) {
        registryLock.lock();let inbox=registry[key];registryLock.unlock();inbox?.receive(element,notification)
    }
}
