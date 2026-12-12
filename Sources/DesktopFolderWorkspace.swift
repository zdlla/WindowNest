import SwiftUI

private typealias FolderWorkspaceState<Value> = SwiftUI.State<Value>

struct DesktopFolderWorkspace:View {
    @Environment(\.workspaceAccent) private var accent
    @ObservedObject var boxes:DesktopFileBoxController
    @ObservedObject var files:FileSearchStore
    @ObservedObject var workspace:WindowStore
    let onSearchVisibility:(Bool)->Void
    let onReveal:()->Void
    @FolderWorkspaceState private var searchPresented=false
    var body:some View {
        VStack(spacing:0) {
            HStack(spacing:12) {
                WorkspaceHeading(title:"桌面文件夹",subtitle:"打开文件、呼出文件盒，或调整它的布局与外观。")
                Spacer()
                Button { searchPresented=true } label:{Label("全局查找",systemImage:"magnifyingglass")}.libraryButton()
                Button { boxes.create() } label:{Label("新建文件盒",systemImage:"plus")}.libraryButton(prominent:true)
            }.padding(.horizontal,WorkspaceStyle.gutter).padding(.top,WorkspaceStyle.sectionGap).padding(.bottom,20)
            Divider()
            if boxes.models.isEmpty {
                VStack(spacing:14) {
                    Image(systemName:"square.stack.3d.up").font(.system(size:38)).foregroundStyle(.secondary)
                    Text("把常用文件夹带到桌面").font(WorkspaceStyle.section)
                    Button("创建第一个文件盒") { boxes.create() }.libraryButton(prominent:true)
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            } else {
                HStack(spacing:0) {
                    ScrollView {
                        VStack(alignment:.leading,spacing:4) {
                            Text("我的文件盒").font(.system(size:11,weight:.semibold)).foregroundStyle(WorkspaceStyle.secondary).padding(.horizontal,10).padding(.bottom,5)
                            ForEach(Array(boxes.models.enumerated()),id:\.element.configuration.id) { index,model in
                                Button { boxes.selectWorkspace(model) } label:{
                                    HStack(spacing:9) {
                                        Image(systemName:model.locked ? "pin.fill" : "folder").foregroundStyle(accent).frame(width:20,height:20)
                                        Text(model.folder?.name ?? "文件盒 \(index+1)").lineLimit(1)
                                    }.font(.system(size:13)).padding(.horizontal,10)
                                        .frame(maxWidth:.infinity,minHeight:38,alignment:.leading).contentShape(Rectangle())
                                }.buttonStyle(NativePressStyle())
                                    .workspaceSidebarRow(boxes.workspaceModel === model)
                                    .workspaceTabMotion(boxes.workspaceModel === model)
                            }
                        }.padding(.horizontal,10).padding(.vertical,14)
                    }.frame(width:208).background(WorkspaceStyle.chrome)
                    Divider()
                    if let model=boxes.workspaceModel {
                        VStack(spacing:16) {
                            HStack {
                                Text("文件盒").font(WorkspaceStyle.section)
                                Spacer()
                                Button("在桌面呼出") { boxes.show(model);onReveal() }.libraryButton()
                            }
                            boxes.embeddedView(model).id(model.configuration.id).workspaceArrival(on:model.configuration.id)
                        }.padding(WorkspaceStyle.gap).frame(maxWidth:.infinity,maxHeight:.infinity)
                    }
                }
            }
        }.background(WorkspaceStyle.canvas)
        .sheet(isPresented:$searchPresented) {
            FileSearchPage(files:files,workspace:workspace).frame(width:960,height:640)
        }
        .onChange(of:searchPresented) { _,visible in onSearchVisibility(visible) }
        .onDisappear { searchPresented=false;onSearchVisibility(false) }
        .onChange(of:workspace.mode) { _,mode in
            if mode != .files { searchPresented=false;onSearchVisibility(false) }
        }
        .onReceive(NotificationCenter.default.publisher(for:Notification.Name("WindowNest.FocusFileSearch"))) { _ in
            if workspace.mode == .files { searchPresented=true }
        }
    }
}
