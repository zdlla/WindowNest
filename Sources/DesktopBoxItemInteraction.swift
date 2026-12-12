import Foundation

enum DesktopBoxItemClickPolicy {
    enum Action:Equatable { case select, open, rename, none }
    static func action(clickCount:Int,wasSelected:Bool,onName:Bool,modified:Bool=false,multiple:Bool=false)->Action {
        if modified { return .select }
        if clickCount == 2 { return .open }
        guard clickCount == 1 else { return .none }
        return wasSelected && onName && !multiple ? .rename : .select
    }
}

