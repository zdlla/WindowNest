import AppKit

enum DesktopBoxCommand:Equatable {
    case copy,paste,movePaste,duplicate,selectAll,rename,open,preview,trash,parent,back,forward,newFolder,refresh,openFinder,icons,list,deselect,close,fileUndoUnavailable
    case arrow(Int,Bool)
    static func key(_ code:UInt16,_ modifiers:NSEvent.ModifierFlags,columns:Int)->Self? {
        let m=modifiers.intersection([.command,.option,.control,.shift])
        if m == [.command,.shift] {
            if code==3 { return .openFinder };if code==45 { return .newFolder };if code==6 { return .fileUndoUnavailable }
        }
        if m == [.command,.option],code==9 { return .movePaste }
        if m == .command {
            switch code {
            case 8:return .copy;case 9:return .paste;case 2:return .duplicate;case 0:return .selectAll
            case 31:return .open;case 13:return .close;case 6:return .fileUndoUnavailable
            case 51:return .trash;case 126:return .parent;case 125:return .open
            case 33:return .back;case 30:return .forward;case 15:return .refresh
            case 18:return .icons;case 19:return .list;default:return nil
            }
        }
        guard m.isEmpty || m == .shift else { return nil }
        switch code {
        case 123:return .arrow(-1,m == .shift);case 124:return .arrow(1,m == .shift)
        case 126:return .arrow(-max(1,columns),m == .shift);case 125:return .arrow(max(1,columns),m == .shift)
        case 36,76:return m.isEmpty ? .rename : nil
        case 49:return m.isEmpty ? .preview : nil;case 53:return .deselect;default:return nil
        }
    }
}
struct DesktopBoxHistory {
    private var previous:[[String]]=[]
    private var next:[[String]]=[]
    mutating func visit(from:[String],to:[String]) {
        guard from != to else { return };previous.append(from);previous=Array(previous.suffix(32));next=[]
    }
    mutating func step(back:Bool,current:[String])->[String]? {
        if back { guard let path=previous.popLast() else { return nil };next.append(current);return path }
        guard let path=next.popLast() else { return nil };previous.append(current);return path
    }
}
/// Two overlapping buttons within 220ms and 4pt; no polling or global tap.
/// Fire on release so Finder never receives the tail of this click sequence.
struct DesktopBoxMouseChord {
    private(set) var buttons:Set<Int>=[]
    private var firstTime:TimeInterval=0
    private var origin=NSPoint.zero
    private var valid=true
    private(set) var recognized=false
    mutating func down(_ button:Int,time:TimeInterval,point:NSPoint,plain:Bool)->Bool {
        guard button==0 || button==1 else { return false }
        if buttons.isEmpty { firstTime=time;origin=point;valid=plain;recognized=false }
        else if !buttons.contains(button),valid,plain,time>=firstTime,time-firstTime<=0.22,hypot(point.x-origin.x,point.y-origin.y)<4 { recognized=true }
        buttons.insert(button);return recognized
    }
    mutating func moved(_ point:NSPoint) { if hypot(point.x-origin.x,point.y-origin.y)>=4 { valid=false } }
    mutating func up(_ button:Int)->(suppress:Bool,open:Bool) {
        let suppress=recognized;buttons.remove(button);let open=suppress && buttons.isEmpty && valid
        if buttons.isEmpty { reset() };return (suppress,open)
    }
    mutating func reset() { buttons=[];recognized=false;valid=true }
}
