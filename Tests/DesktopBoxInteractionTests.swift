import Foundation

@main struct DesktopBoxInteractionTests {
    static func main() {
        typealias P=DesktopBoxItemClickPolicy
        precondition(P.action(clickCount:1,wasSelected:false,onName:true) == .select)
        precondition(P.action(clickCount:1,wasSelected:false,onName:false) == .select)
        precondition(P.action(clickCount:1,wasSelected:true,onName:true) == .rename)
        precondition(P.action(clickCount:1,wasSelected:true,onName:false) == .select)
        for selected in [false,true] { for name in [false,true] {
            precondition(P.action(clickCount:2,wasSelected:selected,onName:name) == .open)
            precondition(P.action(clickCount:3,wasSelected:selected,onName:name) == .none)
        } }
        precondition(P.action(clickCount:2,wasSelected:true,onName:true,modified:true) == .select)
        precondition(P.action(clickCount:1,wasSelected:true,onName:true,multiple:true) == .select)
        let paths=(0..<5).map { URL(fileURLWithPath:"/synthetic/\($0).txt") }
        var selection=DesktopBoxSelection()
        selection.click(paths[1],ordered:paths);selection.click(paths[3],ordered:paths,toggle:true)
        precondition(selection.urls==Set([paths[1],paths[3]]))
        selection.click(paths[3],ordered:paths,preserveGroup:true)
        precondition(selection.urls.count==2,"Mouse down must preserve a group for dragging")
        selection.click(paths[1],ordered:paths,toggle:true)
        precondition(selection.urls==Set([paths[3]]))
        selection.click(paths[1],ordered:paths,range:true)
        precondition(selection.urls==Set(paths[1...3]))
        selection.retain([paths[1],paths[4]]);precondition(selection.urls==Set([paths[1]]))
        selection.renamed(paths[1],to:paths[4]);precondition(selection.primary==paths[4])
        selection.selectAll(paths);precondition(selection.urls.count==5)
        selection.replace(with:nil);precondition(selection.urls.isEmpty && selection.primary==nil)
        print("Passed Ctrl/Command toggling, Shift ranges, group drag preservation, prune/rename and select-all policy")
        print("Passed selection, slow name-click rename, fast double-click open and triple-click suppression checks")
    }
}
