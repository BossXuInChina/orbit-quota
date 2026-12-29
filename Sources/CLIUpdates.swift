import SwiftUI

struct CLIVersion:Decodable {
    let state,current,latest:String
    var message:String {
        switch state {
        case "current":return "已是最新"
        case "available":return "可更新"
        case "updated":return "更新成功"
        case "offline":return "检查失败"
        case "changed":return "版本有变，请重查"
        case "missing":return "未找到 CLI"
        default:return "更新未确认"
        }
    }
}
@MainActor final class CLIManager:ObservableObject {
    static let shared=CLIManager()
    let tools=["agy","codex","grok"]
    let titles=["agy":"Antigravity","codex":"Codex","grok":"Grok Build"]
    @Published var versions=[String:CLIVersion]()
    @Published var running=Set<String>()
    @Published var installing:String?
    nonisolated static func execute(_ name:String,_ target:String?) -> CLIVersion {
        let failure=CLIVersion(state:"failed",current:"",latest:"")
        guard let script=Bundle.main.url(forResource:"cli_versions",withExtension:"py") else {return failure}
        let p=Process(), output=Pipe()
        p.executableURL=URL(fileURLWithPath:"/usr/bin/python3")
        p.arguments=["-IB",script.path,name]+(target.map{[$0]} ?? [])
        p.standardInput=FileHandle.nullDevice
        p.standardOutput=output
        p.standardError=FileHandle.nullDevice
        do {
            try p.run()
            let bytes=output.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            return try JSONDecoder().decode(CLIVersion.self,from:bytes)
        } catch {return failure}
    }
    func run(_ tool:String,target:String?=nil) {
        guard !running.contains(tool), installing==nil else {return}
        if let target {
            guard running.isEmpty,versions[tool]?.latest==target,versions[tool]?.state=="available" else {return}
            installing=tool
        }
        running.insert(tool)
        Task {
            versions[tool]=await Task.detached(priority:.utility){ Self.execute(tool,target) }.value
            running.remove(tool)
            if installing==tool { installing=nil }
        }
    }
    func check() { if running.isEmpty { tools.forEach{run($0)} } }
}

struct CLIUpdates:View {
    @ObservedObject var manager=CLIManager.shared
    @ObservedObject var store:Monitor
    @State private var confirming:String?
    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Text("本机命令行工具").font(.headline)
                Spacer()
                Button("检查更新"){confirming=nil;manager.check()}.disabled(!manager.running.isEmpty)
            }
            ForEach(manager.tools,id:\.self){ key in
                let v=manager.versions[key]
                HStack(spacing:10) {
                    Image(nsImage:ProductGlyph.image(key=="agy" ? .antigravity:key=="codex" ? .codex:.grok)).renderingMode(.template)
                    VStack(alignment:.leading,spacing:5) {
                        Text(manager.titles[key]!).fontWeight(.medium)
                        Text((v?.current.isEmpty==false ? v!.current:"—") + (v?.state=="available" ? "  →  "+v!.latest:""))
                            .monospacedDigit().foregroundStyle(.secondary)
                    }
                    Spacer()
                    if manager.running.contains(key) {
                        Text(manager.installing==key ? "更新中":"检查中").foregroundStyle(.secondary)
                        ProgressView().controlSize(.small)
                    } else if v?.state=="available" {
                        Button("更新"){confirming=key}.disabled(!manager.running.isEmpty || store.activeBusy)
                    } else { Text(v?.message ?? "待检查").foregroundStyle(.secondary) }
                }.padding(14).frame(height:72).background { OrbitTile(radius:10) }
            }
            if let key=confirming, let target=manager.versions[key]?.latest {
                Text("将更新 "+manager.titles[key]!+" 至 "+target+"。请先结束相关任务，更新完成后重新打开使用它的会话。")
                HStack {
                    Spacer()
                    Button("取消"){confirming=nil}
                    Button("确认更新"){confirming=nil;manager.run(key,target:target)}
                        .buttonStyle(.borderedProminent).disabled(store.activeBusy || !manager.running.isEmpty)
                }
            } else {
                Text("Codex Pro 和 Plus 共用同一个 CLI。检查版本不会安装更新，确认后才会调用对应的官方更新工具。")
                    .foregroundStyle(.secondary).lineSpacing(4)
                if store.activeBusy { Text("正在刷新额度，结束后可更新。").font(.caption).foregroundStyle(.secondary) }
            }
            Spacer()
        }.font(.system(size:13)).onAppear{if manager.versions.isEmpty {manager.check()}}
    }
}
