import AppKit
import ApplicationServices

struct WindowRecord: Identifiable {
    let id: UUID
    let pid: pid_t
    let appName: String
    let bundleID: String
    let icon: NSImage
    let title: String
    let document: String?
    let label: String
    let minimized: Bool
    let fullScreen: Bool
    let hidden: Bool
    let element: AXUIElement?
    let cgID: CGWindowID?
    let controls: WindowControlCapabilities

    /// AX and WindowServer can briefly publish the same window more than once
    /// during Space/full-screen transitions. Never pass duplicate identities to
    /// SwiftUI or collapse distinct windows just because their titles match.
    static func normalizedCatalog(_ rows:[WindowRecord])->[WindowRecord] {
        struct ServerKey:Hashable { let pid:pid_t;let id:CGWindowID }
        struct ElementKey:Hashable { let pid:pid_t;let hash:CFHashCode }
        var result:[WindowRecord]=[],server:[ServerKey:Int]=[:],ids=Set<UUID>()
        var elements:[ElementKey:[(AXUIElement,Int)]]=[:]
        for row in rows {
            let key=row.cgID.flatMap{$0==0 ? nil : ServerKey(pid:row.pid,id:$0)}
            let elementKey=row.element.map{ElementKey(pid:row.pid,hash:CFHash($0))}
            let duplicate=key.flatMap{server[$0]} ?? row.element.flatMap { element in
                elementKey.flatMap{elements[$0]}?.first(where:{CFEqual($0.0,element)})?.1
            }
            if let index=duplicate {
                if result[index].element==nil,row.element != nil { result[index]=row.withID(result[index].id) }
                if let key {server[key]=index}
                if let element=row.element,let elementKey {elements[elementKey,default:[]].append((element,index))}
                continue
            }
            let id=ids.insert(row.id).inserted ? row.id : UUID()
            ids.insert(id)
            if let key {server[key]=result.count}
            if let element=row.element,let elementKey {elements[elementKey,default:[]].append((element,result.count))}
            result.append(id==row.id ? row : row.withID(id))
        }
        return result
    }
    private func withID(_ id:UUID)->WindowRecord {
        WindowRecord(id:id,pid:pid,appName:appName,bundleID:bundleID,icon:icon,title:title,document:document,label:label,
            minimized:minimized,fullScreen:fullScreen,hidden:hidden,element:element,cgID:cgID,controls:controls)
    }

    static func sameCatalog(_ left: [WindowRecord], _ right: [WindowRecord]) -> Bool {
        left.count == right.count && zip(left, right).allSatisfy { a, b in
            a.id == b.id && a.pid == b.pid && a.appName == b.appName && a.bundleID == b.bundleID &&
            a.title == b.title && a.document == b.document && a.label == b.label && a.minimized == b.minimized &&
            a.fullScreen == b.fullScreen && a.hidden == b.hidden && a.cgID == b.cgID &&
            a.controls.close == b.controls.close && a.controls.minimize == b.controls.minimize &&
            a.controls.zoom == b.controls.zoom && a.controls.fullscreen == b.controls.fullscreen &&
            ((a.element == nil && b.element == nil) || (a.element != nil && b.element != nil && CFEqual(a.element!, b.element!)))
        }
    }
}
