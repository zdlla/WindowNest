import Foundation

/// Transient selection only: never persisted with folder bookmarks/settings.
struct DesktopBoxSelection {
    private(set) var urls:Set<URL>=[]
    private(set) var primary:URL?
    private var anchor:URL?
    func contains(_ url:URL)->Bool { urls.contains(url.standardizedFileURL) }
    mutating func replace(with url:URL?) {
        let url=url?.standardizedFileURL
        urls=Set(url.map { [$0] } ?? []);primary=url;anchor=url
    }
    mutating func click(_ url:URL,ordered:[URL],toggle:Bool=false,range:Bool=false,preserveGroup:Bool=false) {
        let url=url.standardizedFileURL,ordered=ordered.map(\.standardizedFileURL)
        if range,let anchor,let start=ordered.firstIndex(of:anchor),let end=ordered.firstIndex(of:url) {
            let span=Set(ordered[min(start,end)...max(start,end)])
            urls=toggle ? urls.union(span) : span;primary=url;return
        }
        if toggle {
            if urls.remove(url) != nil { if primary==url { primary=ordered.first(where:{urls.contains($0)}) } }
            else { urls.insert(url);primary=url }
            anchor=primary;return
        }
        if preserveGroup,contains(url) { primary=url;return }
        replace(with:url)
    }
    mutating func selectAll(_ ordered:[URL]) {
        urls=Set(ordered.map(\.standardizedFileURL));primary=ordered.first?.standardizedFileURL;anchor=primary
    }
    mutating func retain(_ ordered:[URL]) {
        let ordered=ordered.map(\.standardizedFileURL)
        urls.formIntersection(Set(ordered))
        if let primary,!urls.contains(primary) { self.primary=ordered.first(where:{urls.contains($0)}) }
        if let anchor,!urls.contains(anchor) { self.anchor=primary }
    }
    mutating func remove(_ removed:Set<URL>,ordered:[URL]) {
        urls.subtract(removed.map(\.standardizedFileURL));retain(ordered)
    }
    mutating func renamed(_ old:URL,to new:URL) {
        let old=old.standardizedFileURL,new=new.standardizedFileURL
        if urls.remove(old) != nil { urls.insert(new) }
        if primary==old { primary=new };if anchor==old { anchor=new }
    }
}
