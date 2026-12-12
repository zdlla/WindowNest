import AppKit
@main struct DesktopBoxCommandTests {
    static func main() {
        typealias C=DesktopBoxCommand
        precondition(C.key(31,.command,columns:2) == .open)
        precondition(C.key(6,.command,columns:2) == .fileUndoUnavailable)
        precondition(C.key(8,.command,columns:2) == .copy)
        precondition(C.key(9,.command,columns:2) == .paste)
        precondition(C.key(9,[.command,.option],columns:2) == .movePaste)
        precondition(C.key(45,[.command,.shift],columns:2) == .newFolder)
        precondition(C.key(3,[.command,.shift],columns:2) == .openFinder)
        precondition(C.key(125,.shift,columns:4) == .arrow(4,true))
        precondition(C.key(126,.command,columns:4) == .parent)
        precondition(C.key(8,[.command,.control],columns:2)==nil)
        var history=DesktopBoxHistory();history.visit(from:[],to:["Child"]);history.visit(from:["Child"],to:["Child","Nested"])
        precondition(history.step(back:true,current:["Child","Nested"])==["Child"])
        precondition(history.step(back:false,current:["Child"])==["Child","Nested"])
        let p=NSPoint(x:20,y:20)
        for first in [0,1] {
            var chord=DesktopBoxMouseChord()
            precondition(!chord.down(first,time:1,point:p,plain:true))
            precondition(chord.down(1-first,time:1.1,point:p,plain:true))
            let one=chord.up(first);precondition(one.suppress && !one.open)
            let two=chord.up(1-first);precondition(two.suppress && two.open)
            precondition(!chord.up(1-first).open)
        }
        var single=DesktopBoxMouseChord();_=single.down(0,time:0,point:p,plain:true);precondition(!single.up(0).open)
        precondition(!single.down(1,time:0.1,point:p,plain:true));precondition(!single.up(1).open)
        var slow=DesktopBoxMouseChord();_=slow.down(0,time:0,point:p,plain:true);precondition(!slow.down(1,time:0.3,point:p,plain:true));precondition(!slow.up(1).open)
        var drag=DesktopBoxMouseChord();_=drag.down(0,time:0,point:p,plain:true);drag.moved(NSPoint(x:25,y:20));precondition(!drag.down(1,time:0.1,point:p,plain:true))
        var control=DesktopBoxMouseChord();_=control.down(0,time:0,point:p,plain:false);precondition(!control.down(1,time:0.1,point:p,plain:true))
        var cancelled=DesktopBoxMouseChord();_=cancelled.down(0,time:0,point:p,plain:true);_=cancelled.down(1,time:0.1,point:p,plain:true);cancelled.moved(NSPoint(x:30,y:20));_=cancelled.up(0);precondition(!cancelled.up(1).open)
        print("Passed Finder key mapping, bounded navigation history, both chord orders, release-only firing, repeat suppression, separate clicks, slow clicks, dragging and modifier exclusions")
    }
}
