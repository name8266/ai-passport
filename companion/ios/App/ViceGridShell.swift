import SwiftUI
import MapKit
import UniformTypeIdentifiers
import ActivityKit
import UIKit

private enum GridTheme {
    static let background = ViceAtmosphere.ink
    static let card = ViceAtmosphere.panel
    static let border = ViceAtmosphere.line
    static let primary = ViceAtmosphere.text
    static let secondary = ViceAtmosphere.mutedText
    static let accent = ViceAtmosphere.primaryAction
    static let mint = ViceAtmosphere.mint
}

private enum DriveProvider: String {
    case apple, amap

    var title: String { self == .apple ? "Apple 地图" : "高德地图" }
    var detail: String {
        self == .apple ? "免 Key · 搜索和预览，在 Apple 地图导航" : "自带 iOS Key · App 内导航，可选联动副屏"
    }
    var icon: String { self == .apple ? "map.fill" : "location.circle.fill" }
}

struct ViceGridShell: View {
    @ObservedObject var link: PhoneLink
    @ObservedObject var car: CarDriveModel
    @State private var page: Page = .navigate
    @AppStorage("navigation.provider.v1") private var savedProvider = ""
    private var provider: DriveProvider {
        guard car.available else { return .apple }
        if let value=DriveProvider(rawValue:savedProvider) { return value }
        // Preserve the established behavior of an existing configured install.
        return car.hasKey && car.consent ? .amap : .apple
    }
    private var providerChoice: Binding<DriveProvider> {
        Binding(get:{ provider },set:{ if !car.driving { savedProvider=$0.rawValue } })
    }
    private enum Page { case navigate, device, settings }

    var body: some View {
        TabView(selection: $page) {
            NavigationStack {
                Group {
                    if provider == .apple {
                        AppleMapsHome(openSettings:{ page = .settings },openDevice:{ page = .device })
                    } else {
                        NavigationHome(model:car,link:link,openSettings:{ page = .settings },openDevice:{ page = .device })
                    }
                }.toolbar(.hidden, for: .navigationBar)
            }
            .tabItem { Label("导航", systemImage:"location.north.line") }.tag(Page.navigate)
            NavigationStack {
                PassportHome(link:link)
                    .toolbar(.hidden, for:.navigationBar)
            }
            .tabItem { Label("设备", systemImage:"display") }.tag(Page.device)
            NavigationStack {
                GridSettingsHome(car:car,link:link,provider:providerChoice)
                    .toolbar(.hidden, for:.navigationBar)
            }
            .tabItem { Label("设置", systemImage:"gearshape") }.tag(Page.settings)
        }
        .tint(GridTheme.accent)
    }
}

private struct GridPage<Content: View>: View {
    let title: String
    let caption: String
    let content: Content

    init(_ title: String, caption: String, @ViewBuilder content: () -> Content) {
        self.title=title; self.caption=caption; self.content=content()
    }

    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:20) {
                VStack(alignment:.leading,spacing:6) {
                    Text("VICE GRID").font(.system(.subheadline,design:.serif).weight(.black).italic())
                        .tracking(1.5).foregroundStyle(GridTheme.accent)
                    Text(title).font(.largeTitle.weight(.bold)).foregroundStyle(GridTheme.primary)
                        .accessibilityAddTraits(.isHeader)
                    Text(caption).font(.subheadline).foregroundStyle(GridTheme.secondary)
                }
                content
            }
            .padding(.horizontal,20).padding(.top,18).padding(.bottom,24)
            .frame(maxWidth:620)
            .frame(maxWidth:.infinity)
        }
        .background(GridTheme.background.ignoresSafeArea())
        .toolbarBackground(GridTheme.background,for:.tabBar)
        .toolbarBackground(.visible,for:.tabBar)
    }
}

private struct GridCard<Content: View>: View {
    let content: Content
    init(@ViewBuilder content: () -> Content) { self.content=content() }

    var body: some View {
        VStack(alignment:.leading,spacing:12) { content }
            .padding(16).frame(maxWidth:.infinity,alignment:.leading)
            .background(GridTheme.card,in:RoundedRectangle(cornerRadius:18))
            .overlay {
                RoundedRectangle(cornerRadius:18).strokeBorder(GridTheme.border,lineWidth:1)
                    .allowsHitTesting(false)
            }
    }
}

private struct GridAction: ButtonStyle {
    var primary = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.subheadline.weight(.semibold)).multilineTextAlignment(.center)
            .foregroundStyle(primary ? GridTheme.background : GridTheme.primary)
            .frame(maxWidth:.infinity,minHeight:46)
            .padding(.horizontal,12)
            .background(primary ? GridTheme.accent : GridTheme.border,
                        in:RoundedRectangle(cornerRadius:11))
            .opacity(configuration.isPressed ? 0.72 : 1)
    }
}

private struct PassportHome: View {
    @ObservedObject var link: PhoneLink

    var body: some View {
        GridPage("设备",caption:"Passport 是可选配件。不连接也可以在手机上使用导航。") {
            GridCard {
                HStack(alignment:.center,spacing:16) {
                    PassportIllustration(ready:link.ready).accessibilityHidden(true)
                    VStack(alignment:.leading,spacing:7) {
                        Text("AI Passport").font(.title3.weight(.semibold)).foregroundStyle(GridTheme.primary)
                        HStack(spacing:6) {
                            Circle().fill(link.ready ? GridTheme.mint : GridTheme.accent).frame(width:7,height:7)
                            Text(link.ready ? "已安全连接" : link.connecting ? "正在连接" : "未连接")
                                .font(.caption.weight(.medium)).foregroundStyle(GridTheme.secondary)
                        }
                        Text(link.ready ? "支持 · \(link.connectedCapability)" : link.passportEnabled ? "支持加密蓝牙联动" : "未启用蓝牙")
                            .font(.caption).foregroundStyle(GridTheme.secondary)
                    }
                }
                if !link.ready {
                    if link.connecting {
                        HStack(spacing:8){ ProgressView(); Text(link.bluetooth).font(.footnote) }
                            .foregroundStyle(GridTheme.secondary)
                    } else {
                        Button("连接 Passport") { link.connect() }.buttonStyle(GridAction(primary:true))
                        Text(link.bluetooth).font(.footnote).foregroundStyle(GridTheme.secondary)
                    }
                }
                if link.passportEnabled {
                    Button("停用副屏连接") { link.stopUsingPassport() }
                        .font(.footnote.weight(.semibold)).foregroundStyle(GridTheme.secondary)
                }
            }
            GridCard {
                Label("按键速查",systemImage:"rectangle.bottomthird.inset.filled")
                    .font(.headline).foregroundStyle(GridTheme.primary).accessibilityAddTraits(.isHeader)
                key("长按上键","切换到手机联动")
                key("短按上键 / 下键","放大 / 缩小")
            }
            NavigationLink {
                PassportCheck(link:link)
            } label: {
                GridSettingsRow("屏幕联动测试",detail:"仅在停车时检查副屏，无需定位",
                                icon:"waveform.path",color:GridTheme.accent)
            }.buttonStyle(.plain)
        }
    }

    private func key(_ label:String,_ info:String)->some View {
        ViewThatFits(in:.horizontal) {
            HStack(spacing:10) {
                Text(label).fontWeight(.medium); Spacer(minLength:8)
                Text(info).foregroundStyle(GridTheme.secondary)
            }
            VStack(alignment:.leading,spacing:3) {
                Text(label).fontWeight(.medium); Text(info).foregroundStyle(GridTheme.secondary)
            }
        }
        .font(.footnote).foregroundStyle(GridTheme.primary)
    }
}

private struct PassportIllustration: View {
    let ready: Bool

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius:16).fill(GridTheme.background)
            RoundedRectangle(cornerRadius:16).strokeBorder(GridTheme.border,lineWidth:1)
            RoundedRectangle(cornerRadius:11).fill(ViceAtmosphere.map).padding(5)
            Image(systemName:"location.north.fill").font(.system(size:23,weight:.semibold))
                .foregroundStyle(ViceAtmosphere.route).rotationEffect(.degrees(24))
            Circle().fill(ready ? GridTheme.mint : GridTheme.secondary)
                .frame(width:5,height:5).offset(y:32)
        }
        .frame(width:62,height:84)
    }
}

private struct PassportCheck: View {
    @ObservedObject var link: PhoneLink
    private var blocked: Bool { !link.ready || link.routing || link.demoRunning || link.externalCarActive }

    var body: some View {
        GridPage("屏幕联动测试",caption:"发送三次模拟右转，确认 Passport 屏幕能跟上。") {
            GridCard {
                if !link.ready { Text("先回设备页连接 Passport。").font(.subheadline).foregroundStyle(GridTheme.secondary) }
                if link.externalCarActive || link.routing {
                    Text("导航中不能启动屏幕测试。").font(.subheadline).foregroundStyle(GridTheme.secondary)
                }
                Text(link.demoStatus).font(.subheadline).foregroundStyle(GridTheme.primary)
                Button(link.demoRunning ? "测试中…" : "开始屏幕测试") { link.runScreenDemo() }
                    .buttonStyle(GridAction(primary:true)).disabled(blocked).opacity(blocked ? 0.5 : 1)
            }
        }.navigationTitle("屏幕联动测试").navigationBarTitleDisplayMode(.inline)
    }
}

private struct GridSettingsRow: View {
    let title:String
    let detail:String
    let icon:String
    let color:Color
    init(_ title:String,detail:String,icon:String,color:Color = GridTheme.mint) {
        self.title=title; self.detail=detail; self.icon=icon; self.color=color
    }

    var body: some View {
        GridCard {
            HStack(spacing:13) {
                Image(systemName:icon).font(.system(.body,design:.rounded).weight(.medium))
                    .foregroundStyle(color).frame(width:34,height:36)
                    .background(GridTheme.background,in:RoundedRectangle(cornerRadius:9))
                VStack(alignment:.leading,spacing:4) {
                    Text(title).font(.headline).foregroundStyle(GridTheme.primary)
                    Text(detail).font(.caption).foregroundStyle(GridTheme.secondary)
                }
                Spacer(minLength:2)
                Image(systemName:"chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(GridTheme.secondary)
                    .accessibilityHidden(true)
            }
            .frame(minHeight:40,alignment:.center)
        }
        .contentShape(Rectangle()).accessibilityElement(children:.combine)
    }
}

private struct GridSettingsHome: View {
    @ObservedObject var car:CarDriveModel
    @ObservedObject var link:PhoneLink
    @Binding var provider:DriveProvider
    var body: some View {
        GridPage("设置",caption:"管理地图来源、隐私和高级工具。") {
            VStack(spacing:10) {
                NavigationLink { GridProviderList(car:car,provider:$provider) } label: {
                    GridSettingsRow("导航服务",detail:"当前 · "+provider.title,
                                    icon:provider.icon,color:GridTheme.accent)
                }
                NavigationLink { MapDetailSettings(model:car) } label: {
                    GridSettingsRow("地图显示",detail:car.streetsEnabled ? "周边地物与地名 · 开启" : "周边地图 · 关闭",icon:"map")
                }
                NavigationLink { GridLiveActivitySettings() } label: {
                    GridSettingsRow("灵动岛与锁屏",detail:"转向、距离与暂停状态",icon:"ipad.landscape")
                }
                NavigationLink { GridAdvancedTools(link:link) } label: {
                    GridSettingsRow("高级工具",detail:"导入本地路线与调试选项",icon:"slider.horizontal.3")
                }
            }.buttonStyle(.plain)
            Text("当前提供汽车导航，不判断摩托车限行。").font(.footnote).foregroundStyle(GridTheme.secondary)
        }
    }
}

private struct GridProviderList: View {
    @ObservedObject var car:CarDriveModel
    @Binding var provider:DriveProvider
    var body: some View {
        Form {
            Section {
                choice(.apple)
                if car.available {
                    choice(.amap)
                    NavigationLink("管理自己的高德 Key") { DriveProviderSettings(model:car) }
                }
            } header: {
                Text("选择地图服务")
            } footer: {
                Text(car.driving ? "结束当前导航后再切换服务。" :
                     "Apple 地图免 Key。使用 Apple 地图导航时，指引由 Apple 地图 App 播报，不会发给 Passport。")
            }
            if car.available {
                Section("自带 Key") {
                    Text("高德需要你自己的 iOS Key。只存本机钥匙串，不上传、不共用。")
                    Link("查看高德 iOS Key 申请说明",
                         destination:URL(string:"https://lbs.amap.com/api/ios-navi-sdk/guide/create-project/get-key/")!)
                }
            }
        }
        .scrollContentBackground(.hidden).background(GridTheme.background)
        .navigationTitle("导航服务").navigationBarTitleDisplayMode(.inline)
    }
    private func choice(_ choice:DriveProvider) -> some View {
        Button {
            provider=choice
        } label: {
            HStack(spacing:12) {
                Image(systemName:choice.icon).foregroundStyle(GridTheme.accent).frame(width:22)
                VStack(alignment:.leading,spacing:4) {
                    Text(choice.title).font(.subheadline.weight(.semibold)).foregroundStyle(GridTheme.primary)
                    Text(choice.detail).font(.caption).foregroundStyle(GridTheme.secondary)
                }
                Spacer(minLength:2)
                if provider == choice { Image(systemName:"checkmark.circle.fill").foregroundStyle(GridTheme.mint) }
            }.frame(minHeight:44).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(car.driving)
        .accessibilityAddTraits(provider == choice ? .isSelected : [])
    }
}

private struct DriveProviderSettings: View {
    @ObservedObject var model:CarDriveModel
    @State private var key = ""
    @State private var confirmPrivacy = false
    @State private var confirmReset = false
    @State private var confirmRevoke = false
    @State private var keyAccepted: Bool?
    var body: some View {
        Form {
            Section {
                if !model.available {
                    Label("此版本未包含高德导航组件",systemImage:"exclamationmark.circle")
                } else if !model.consent {
                    Text("启用高德后，才能搜索地点和规划汽车路线。")
                    Button("阅读并启用高德") { confirmPrivacy=true }
                } else {
                    Label(model.hasKey ? "已保存 iOS Key" : "尚未保存 iOS Key",
                          systemImage:model.hasKey ? "checkmark.shield" : "key")
                    if !model.hasKey {
                        SecureField("粘贴高德 iOS Key",text:$key)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .submitLabel(.done).onSubmit(saveKey)
                        Button("保存到 iPhone 钥匙串",action:saveKey).disabled(key.isEmpty)
                        if keyAccepted == false { Text(model.message).foregroundStyle(.secondary) }
                    }
                    if model.hasKey {
                        Button("清除本机 Key",role:.destructive) { confirmReset=true }.disabled(model.driving)
                    }
                }
            } header: {
                Text("高德地图")
            } footer: {
                Text("使用你自己的高德 iOS Key，绑定本 App 的标识。Key 仅在本机钥匙串保存。")
                Text(Bundle.main.bundleIdentifier ?? "com.vicegrid.passport")
                    .font(.footnote.monospaced()).textSelection(.enabled)
            }
            Section("隐私与权限") {
                Link("高德开放平台隐私权政策",destination:model.privacyURL)
                if model.consent {
                    Button("撤回高德授权",role:.destructive) { confirmRevoke=true }.disabled(model.driving)
                }
                Text("配对后的 Passport 只接收本地显示指引。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .scrollContentBackground(.hidden).background(GridTheme.background)
        .navigationTitle("导航服务").navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("高德隐私说明",isPresented:$confirmPrivacy,titleVisibility:.visible) {
            Button("同意并启用") { model.allowSDK() }
            Button("取消",role:.cancel) {}
        } message: {
            Text("高德 iOS 导航与搜索会处理你输入的地点、定位及设备相关信息，用于搜索、算路和导航。请先阅读隐私政策，可随时撤回。")
        }
        .alert("清除本机高德 Key？",isPresented:$confirmReset) {
            Button("清除",role:.destructive) { model.removeKey() }
            Button("取消",role:.cancel) {}
        }
        .alert("撤回高德授权？",isPresented:$confirmRevoke) {
            Button("撤回",role:.destructive) { model.revokeSDK() }
            Button("取消",role:.cancel) {}
        }
    }
    private func saveKey() {
        guard !key.isEmpty else { return }
        let saved=model.setKey(key)
        keyAccepted=saved
        if saved { key="" }
    }
}

private struct MapDetailSettings: View {
    @ObservedObject var model:CarDriveModel
    @State private var confirmStreet = false

    var body: some View {
        Form {
            Section {
                Toggle("显示周边地图和地名",isOn:Binding(
                    get:{ model.streetsEnabled },
                    set:{ if $0 { confirmStreet=true } else { model.setStreetContext(false) } }
                ))
                Text(model.streetStatus).font(.footnote).foregroundStyle(.secondary)
            } header: {
                Text("周边信息")
            } footer: {
                Text("地名、道路与地物仅供参考；图块没有收录的名称不会显示。")
            }
            Section("内容来源") {
                Link("地图数据：OpenStreetMap",destination:URL(string:"https://www.openstreetmap.org/copyright")!)
                Link("地图服务：OpenFreeMap",destination:URL(string:"https://openfreemap.org/")!)
                Link("矢量图层：OpenMapTiles",destination:URL(string:"https://openmaptiles.org/")!)
            }
        }
        .scrollContentBackground(.hidden).background(GridTheme.background)
        .navigationTitle("地图显示").navigationBarTitleDisplayMode(.inline)
        .alert("启用周边地图？",isPresented:$confirmStreet) {
            Button("启用") { model.setStreetContext(true) }
            Button("取消",role:.cancel) {}
        } message: {
            Text("手机向 OpenFreeMap 请求附近图块，服务商可看到图块编号、推断大致地区。不发送高德 Key。")
        }
    }
}

private struct GridLiveActivitySettings: View {
    @Environment(\.openURL) private var openURL
    var body: some View {
        Form {
            Section {
                Label(ActivityAuthorizationInfo().areActivitiesEnabled ? "系统允许实时活动" : "系统未允许实时活动",
                      systemImage:"livephoto")
                Button("打开系统设置") {
                    if let url=URL(string:UIApplication.openSettingsURLString) { openURL(url) }
                }
            } header: {
                Text("实时活动")
            } footer: {
                Text("开始导航时显示转向和距离，不显示目的地。支持灵动岛的 iPhone 会在岛上显示，不支持的机型仍可在锁屏查看。")
            }
        }
        .scrollContentBackground(.hidden).background(GridTheme.background)
        .navigationTitle("灵动岛与锁屏").navigationBarTitleDisplayMode(.inline)
    }
}

private struct GridAdvancedTools: View {
    @ObservedObject var link:PhoneLink
    @State private var importing = false
    @State private var roadsFile = false

    var body: some View {
        Form {
            Section {
                if !link.routeName.isEmpty { Text(link.routeName).font(.headline) }
                Button("导入 GPX 路线") { roadsFile=false; importing=true }.disabled(link.externalCarActive)
                if link.hasRoute {
                    Button("导入周边道路（GeoJSON）") { roadsFile=true; importing=true }
                        .disabled(link.externalCarActive)
                    Text(link.streetStatus).font(.footnote).foregroundStyle(.secondary)
                }
                if !link.overview.isEmpty {
                    Map(initialPosition:link.mapPosition,interactionModes:[.pan,.zoom]) {
                        MapPolyline(coordinates:link.overview).stroke(GridTheme.accent,lineWidth:4)
                    }.id(link.overviewRevision).frame(height:176).clipShape(RoundedRectangle(cornerRadius:12))
                }
                if link.routing { Button("停止导航",role:.destructive) { link.stop() } }
                else {
                    Button("开始定位跟随") { link.startRequest() }
                        .disabled(!link.hasRoute || link.demoRunning || link.externalCarActive || link.hasSelectedOnlineDestination)
                }
                Text(link.gps).font(.footnote).foregroundStyle(.secondary)
            } header: {
                Text("本地路线")
            } footer: {
                Text("导入路线不会自动重算，也不会判断限行。")
            }
            if link.hasOnlineRouter {
                NavigationLink("试验性摩托导航") {
                    Form { DestinationPanel(link:link).disabled(link.externalCarActive) }
                        .navigationTitle("试验性摩托导航").navigationBarTitleDisplayMode(.inline)
                }.disabled(link.externalCarActive)
            }
        }
        .scrollContentBackground(.hidden).background(GridTheme.background)
        .navigationTitle("高级工具").navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented:$importing,allowedContentTypes:
                        roadsFile ? [UTType(filenameExtension:"geojson") ?? .json,.json] :
                        [UTType(filenameExtension:"gpx") ?? .xml,.xml]) { result in
            if case .success(let url)=result {
                if roadsFile { link.loadRoads(url) } else { link.load(url) }
            }
        }
    }
}
