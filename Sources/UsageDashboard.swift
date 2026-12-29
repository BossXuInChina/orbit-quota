import SwiftUI

private let ink = Color(nsColor:.labelColor)
private let blue = Color(nsColor:.systemBlue)
private let metricNames = ["估算成本","请求数","消耗 Token","缓存命中率"]
private func short(_ n:Int) -> String {
    if n >= 1_000_000_000 { return String(format:"%.2fB",Double(n)/1e9) }
    if n >= 1_000_000 { return String(format:"%.1fM",Double(n)/1e6) }
    if n >= 10000 { return String(format:"%.1fK",Double(n)/1000) }
    return n.formatted()
}
private func summary(_ s:UsageTotals,_ i:Int) -> String {
    switch i {
    case 0: return String(format:"$%.2f",s.cost)
    case 1: return s.count.formatted()
    case 2: return short(s.tokens)
    default: return s.fresh+s.hit+s.written==0 ? "—" : String(format:"%.1f%%",s.rate*100)
    }
}
private func timeLabel(_ date:Date, day:Bool=false) -> String {
    let parts=Calendar.current.dateComponents([.month,.day,.hour,.minute,.second],from:date)
    let prefix=day ? String(format:"%02d/%02d ",parts.month!,parts.day!) : ""
    return prefix+String(format:"%02d:%02d:%02d",parts.hour!,parts.minute!,parts.second!)
}
private struct UsageCell:View {
    let text:String, width:CGFloat
    init(_ text:String,_ width:CGFloat=0) {self.text=text;self.width=width}
    var body:some View {
        Text(text).lineLimit(1).truncationMode(.middle)
            .frame(width:width>0 ? width:nil,alignment:.leading)
            .frame(maxWidth:width==0 ? .infinity:nil,alignment:.leading)
            .help(text)
    }
}

struct UsageDashboard:View {
    var collapse:(()->Void)?=nil
    var visible=true
    var gate:UsageTransition?=nil
    @State var data=UsageSnapshot()
    @State var filter=UsageFilter()
    @State private var metric=2
    @State var tab=0
    @State private var page=0
    @State private var hover:Int?
    @State private var error=false
    @State private var loading=false
    @State private var request=UUID()
    @State private var detail:UsageRow?
    @State private var info=false
    @Environment(\.accessibilityReduceMotion) private var reduced
    private let limit=100
    @State private var healthy=true
    @State private var hasUpdates=false
    private func reload(force:Bool=false) {
        let id=UUID(), f=filter
        request=id
        loading=true
        Task {
            let ok=await UsageCollector.shared.scan(force:force)
            guard request==id else {return}
            let result = await Task.detached(priority:.userInitiated) { try? UsageSnapshot.read(f) }.value
            // Keep large table updates out of a live popover resize.
            while gate?.moving==true && request==id {
                do { try await Task.sleep(for:.milliseconds(24)) } catch { return }
            }
            guard request==id else { return }
            healthy=ok
            hasUpdates=false
            loading=false
            error=result==nil
            if result==nil { data=UsageSnapshot() }
            if let result { data=result; page=min(page,max(0,(result.rows.count-1)/limit)) }
        }
    }
    private var applications:[String] {
        ["","Codex","Antigravity"] + data.apps.filter { !["Codex","Antigravity"].contains($0) }
    }
    private var quickApps:some View {
        HStack(spacing:0) {
            ForEach(applications,id:\.self) { name in
                let selected=filter.app==name
                Button {
                    filter.app=name
                    filter.provider=""
                    filter.model=""
                    filter.slot=nil
                    tab=0
                } label:{
                    HStack(spacing:4) {
                        if name.isEmpty { Text("全部").fontWeight(.medium) }
                        else if name=="Codex" || name=="Antigravity" {
                            Image(nsImage:ProductGlyph.image(name=="Codex" ? .codex:.antigravity))
                                .renderingMode(.template).resizable().scaledToFit().frame(width:16,height:16)
                        } else {
                            Image(systemName:name=="Dsh" ? "terminal":"briefcase")
                        }

                    }.padding(.horizontal,9).frame(minWidth:36).frame(height:24)
                    .foregroundStyle(selected ? Color.white:ink)
                    .background(selected ? blue:Color.clear,in:RoundedRectangle(cornerRadius:6))
                    .contentShape(Rectangle())
                }.buttonStyle(.plain).help(name.isEmpty ? "全部应用":name)
                    .accessibilityLabel(name.isEmpty ? "全部应用":name)
                    .accessibilityAddTraits(selected ? .isSelected:[])
            }
        }.background(ink.opacity(0.075),in:RoundedRectangle(cornerRadius:6))
    }
    private var refinements:some View {
        Menu {
            Menu("供应商") {
                Button("全部供应商") { filter.provider=""; filter.model="" }
                ForEach(data.providers,id:\.self) { value in
                    Button { filter.provider=value; filter.model="" } label:{
                        if filter.provider==value { Label(value,systemImage:"checkmark") } else { Text(value) }
                    }
                }
            }
            Divider()
            Button("全部模型") { filter.model="" }
            ForEach(data.models,id:\.self) { value in
                Button {filter.model=value} label:{
                    if filter.model==value {Label(value,systemImage:"checkmark")} else {Text(value)}
                }
            }
        } label:{
            Label(filter.model.isEmpty ? (filter.provider.isEmpty ? "供应商 / 模型":filter.provider):filter.model,systemImage:"line.3.horizontal.decrease")
                .lineLimit(1).truncationMode(.middle)
        }.frame(width:filter.provider.isEmpty && filter.model.isEmpty ? 142:212)
    }
    var body:some View {
        VStack(spacing:14) {
            HStack(spacing:10) {
                if let collapse {
                    Button(action:collapse) {
                        Label("收起",systemImage:"arrow.down.right.and.arrow.up.left")
                    }.help("收起用量统计，返回额度面板")
                    Divider().frame(height:18)
                } else { Image(nsImage:mark(28,template:true)).renderingMode(.template) }
                Text("用量统计").font(.title2.bold())
                Button { info.toggle() } label:{Image(systemName:"info.circle")}.buttonStyle(.plain).foregroundStyle(.secondary)
                    .popover(isPresented:$info) {
                        Text("Orbit 在本机读取 Codex、Antigravity、WorkBuddy 和 DSH 会话里的用量字段，不存储对话内容。每分钟增量采集，日期按本机时区统计。\n\n成本按本地价格表估算，未定价的请求不计入成本，不代表订阅账单。Token 包含新增输入、输出、缓存读取和写入，命中率按缓存读取占总输入计算。本机事件无法确认 HTTP 状态码时显示“—”。首字和速度为事件时间估算，缺少时间时不估算。").padding().frame(width:330)
                    }
                Spacer()
                if loading { ProgressView().controlSize(.small) }
                if let latest=data.latest {
                    Text("最新请求  " + timeLabel(latest,day:!Calendar.current.isDateInToday(latest))).monospacedDigit().foregroundStyle(.secondary)
                }
                Button { reload(force:true) } label:{Label(hasUpdates ? "有新请求" : "更新日志",systemImage:"arrow.clockwise")}.keyboardShortcut("r").disabled(loading)
            }.enter(true,row:0)
            HStack {
                Picker("日期",selection:$filter.days) {
                    Text("今天").tag(1);Text("近 7 天").tag(7);Text("近 30 天").tag(30)
                }.pickerStyle(.segmented).labelsHidden().frame(width:220)
                Divider().frame(height:21)
                quickApps
                refinements
                Spacer()
                Button("重置") {filter=UsageFilter();page=0}.disabled(filter==UsageFilter())
            }.enter(true,row:0)
            if error {
                Label("无法读取 Orbit 本地用量数据库。",systemImage:"exclamationmark.triangle").foregroundStyle(.orange).enter(true,row:0)
            }
            VStack(spacing:0) {
                HStack(spacing:8) {
                    ForEach(0..<4,id:\.self) { i in
                        Button { metric=i } label:{
                            VStack(alignment:.leading,spacing:5) {
                                Text(metricNames[i]).font(.callout).foregroundStyle(metric==i ? blue:.secondary)
                                Text(summary(data.sums,i)).font(.system(size:23,weight:.semibold)).monospacedDigit()
                            }.frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,14).padding(.vertical,10)
                            .background(metric==i ? blue.opacity(0.09):Color.clear,in:RoundedRectangle(cornerRadius:8))
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain).help("按"+metricNames[i]+"查看趋势")
                    }
                }.padding(10).enter(true,row:1)
                Divider().enter(true,row:2)
                trend.padding(16).enter(true,row:2)
            }.background { OrbitTile(radius:12).enter(true,row:1) }
            HStack {
                Picker("明细",selection:$tab) {
                    Text("请求日志  "+data.rows.count.formatted()).tag(0)
                    Text("供应商  "+String(data.byProvider.count)).tag(1)
                    Text("模型  "+String(data.byModel.count)).tag(2)
                }.labelsHidden().pickerStyle(.segmented).frame(width:350)
                Spacer()
                if let i=filter.slot,data.labels.indices.contains(i) {
                    Button(data.labels[i]+"  ×") {filter.slot=nil}.keyboardShortcut(.cancelAction)
                }
                Picker("状态",selection:$filter.status) {
                    Text("全部状态").tag(0); Text("成功").tag(1); Text("失败").tag(2); Text("未提供").tag(3)
                }.labelsHidden().frame(width:108)
            }.enter(true,row:3)
            records.enter(true,row:3)
            HStack {
                if healthy {
                    Text("Orbit 本机采集  ·  成本为估算值")
                } else { Text("采集未完整完成，已保留历史记录").foregroundStyle(.orange) }
                if data.unpriced>0 { Text("未定价 "+String(data.unpriced)+" 条").foregroundStyle(.secondary) }
                Spacer()
                if let date=data.readAt { Text("读取于 "+timeLabel(date)) }
                if tab==0 && data.rows.count>limit {
                    Button {page-=1} label:{Image(systemName:"chevron.left")}.disabled(page==0)
                    Text("\(page+1) / \((data.rows.count+limit-1)/limit)").monospacedDigit()
                    Button {page+=1} label:{Image(systemName:"chevron.right")}.disabled((page+1)*limit>=data.rows.count)
                }
            }.font(.callout).foregroundStyle(.secondary).frame(height:22).enter(true,row:3)
        }
        .padding(20).frame(minWidth:920,minHeight:630)
        .onAppear { if data.readAt==nil { reload() } }
        .onChange(of:filter) { old,new in
            page=0
            if old.days != new.days && new.slot != nil { filter.slot=nil;return }
            reload()
        }
        .onReceive(NotificationCenter.default.publisher(for:.orbitReload)) { _ in
            if !loading && Date().timeIntervalSince(data.readAt ?? .distantPast)>10 {reload()} }
        .onReceive(NotificationCenter.default.publisher(for:NSWindow.didBecomeKeyNotification)) { _ in
            if visible, !loading, detail==nil,
               page==0, hover==nil, filter.slot==nil, Date().timeIntervalSince(data.readAt ?? .distantPast)>30 { reload() }
        }
        .onReceive(Timer.publish(every:60,on:.main,in:.common).autoconnect()) { _ in
            if visible, !loading, detail==nil,
               page==0, hover==nil, filter.slot==nil {
                let prior=data.latest
                Task {
                    let latest=await Task.detached { UsageSnapshot.latestStamp() }.value
                    if let latest, latest > (prior ?? .distantPast) { hasUpdates=true }
                }
            }
        }
        .onChange(of:visible) { _,shown in if !shown { detail=nil;info=false;hover=nil } }
        .overlay(alignment:.trailing) {
            if let row=detail {
                ZStack(alignment:.trailing) {
                    Color.black.opacity(0.07).onTapGesture {detail=nil}
                    detailView(row).frame(maxHeight:.infinity,alignment:.top)
                        .background(.regularMaterial).shadow(color:.black.opacity(0.12),radius:10)
                }.transition(.move(edge:.trailing).combined(with:.opacity))
            }
        }
        .animation(reduced ? nil:.easeOut(duration:0.19),value:detail?.id)
        .onExitCommand {
            if detail != nil {detail=nil}
            else if filter.slot != nil {filter.slot=nil}
            else if visible {collapse?()}
        }
    }
    private func scaleText(_ amount:Double)->String {
        if metric==0 { return String(format:"$%.2f",amount) }
        if metric==3 { return String(format:"%.1f%%",amount) }
        return short(Int(amount.rounded()))
    }
    private var trend:some View {
        let peak=max(0.000001,data.bars.map{$0.value(metric)}.max() ?? 0)
        let n=data.bars.count
        return VStack(spacing:8) {
            HStack {
                Text(metricNames[metric]+(filter.days==1 ? " · 按小时":" · 按天")).font(.headline)
                Spacer()
                if let i=hover ?? filter.slot, data.bars.indices.contains(i) {
                    Text(data.labels[i]+"   "+summary(data.bars[i],metric)).monospacedDigit().foregroundStyle(blue)
                } else { Text("点柱形筛选时段").font(.callout).foregroundStyle(.secondary) }
            }
            GeometryReader { geo in
                let h=max(20,geo.size.height-22)
                HStack(alignment:.top,spacing:6) {
                    VStack(alignment:.trailing,spacing:0) {
                        Text(scaleText(peak)); Spacer(); Text(scaleText(peak/2)); Spacer(); Text("0")
                    }.font(.caption).foregroundStyle(.secondary).monospacedDigit().frame(width:58,height:h,alignment:.trailing)
                HStack(alignment:.bottom,spacing:0) {
                    ForEach(data.bars.indices,id:\.self) { i in
                        let amount=data.bars[i].value(metric)
                        let selected=filter.slot==nil || filter.slot==i
                        Button {filter.slot=filter.slot==i ? nil:i} label:{
                            VStack(spacing:6) {
                                ZStack(alignment:.bottom) {
                                    Color.clear
                                    RoundedRectangle(cornerRadius:3).fill(hover==i || filter.slot==i ? blue:Color.teal)
                                        .opacity(selected ? 1:0.32)
                                        .frame(width:min(44,geo.size.width/CGFloat(max(1,n))*0.58),height:amount>0 ? max(2,h*amount/peak):0)
                                }.frame(height:h)
                                Text(i%max(1,(n+13)/14)==0 ? data.labels[i]:" ").font(.caption).foregroundStyle(.secondary).frame(height:16)
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain).onHover { on in if on { hover=i } else if hover==i { hover=nil } }
                        .accessibilityLabel(data.labels[i]+" "+summary(data.bars[i],metric))
                    }
                }.background(alignment:.top) {
                    VStack(spacing:0) { Divider(); Spacer(); Divider(); Spacer(); Divider() }.frame(height:h)
                }.animation(reduced ? nil:.easeOut(duration:0.18),value:metric)
                }
            }
        }.frame(height:142)
    }
    private func columns(_ r:UsageRow?) -> some View {
        HStack(spacing:8) {
            UsageCell(r.map{timeLabel($0.date,day:filter.days>1)} ?? "时间",filter.days>1 ? 118:64)
            UsageCell(r?.app ?? "应用",83)
            UsageCell(r?.model ?? "模型")
            UsageCell(r?.effort ?? "强度",64)
            UsageCell(r.map{($0.priced ? String(format:"$%.4f",$0.data.cost):"—")} ?? "估算成本",72)
            UsageCell(r.map{short($0.data.fresh)} ?? "新增输入",65)
            UsageCell(r.map{short($0.data.output)} ?? "输出",54)
            UsageCell(r.map{short($0.data.hit)} ?? "缓存命中",68)
            UsageCell(r?.speed ?? "tok/s",54)
            UsageCell(r.map{$0.first>0 ? String(format:"%.1fs",Double($0.first)/1000):"—"} ?? "首字",50)
            UsageCell(r.map{$0.status>0 ? String($0.status):"—"} ?? "状态",34)
        }.padding(.horizontal,12).frame(height:32).contentShape(Rectangle())
    }
    private func groupLine(_ name:String,_ v:UsageTotals?) -> some View {
        HStack(spacing:10) {
            UsageCell(name)
            UsageCell(v.map{summary($0,1)} ?? "请求数",90)
            UsageCell(v.map{summary($0,0)} ?? "估算成本",105)
            UsageCell(v.map{short($0.fresh)} ?? "新增输入",90)
            UsageCell(v.map{short($0.output)} ?? "输出",88)
            UsageCell(v.map{summary($0,2)} ?? "Token",95)
            UsageCell(v.map{summary($0,3)} ?? "缓存命中率",90)
            Image(systemName:"chevron.right").opacity(v==nil ? 0:0.5)
        }.padding(.horizontal,12).frame(height:34).contentShape(Rectangle())
    }
    private var records:some View {
        let groups=tab==1 ? data.byProvider:data.byModel
        return VStack(spacing:0) {
            SwiftUI.Group {
                if tab==0 { columns(nil) } else { groupLine(tab==1 ? "供应商":"模型",nil) }
            }.foregroundStyle(.secondary).fontWeight(.medium).background(ink.opacity(0.045))
            Divider()
            if data.rows.isEmpty {
                Text(loading ? "正在读取本机记录…" : "当前筛选下没有请求记录").foregroundStyle(.secondary).frame(maxWidth:.infinity,maxHeight:.infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing:0) {
                        if tab==0 {
                            ForEach(Array(data.rows.dropFirst(page*limit).prefix(limit))) { row in
                                Button { detail=row } label:{ columns(row) }.buttonStyle(UsageRowStyle())
                                Divider()
                            }
                        } else {
                            ForEach(groups.keys.sorted{groups[$0]!.count>groups[$1]!.count},id:\.self) { name in
                                Button {
                                    if tab==1 {filter.provider=name} else {filter.model=name}
                                    tab=0
                                } label:{groupLine(name,groups[name])}.buttonStyle(UsageRowStyle())
                                Divider()
                            }
                        }
                    }
                }.id("\(tab)-\(page)-\(data.readAt?.timeIntervalSince1970 ?? 0)")
            }
        }.font(.system(size:12)).monospacedDigit().background { OrbitTile(radius:10) }.clipShape(RoundedRectangle(cornerRadius:10))
    }
    private func detailView(_ r:UsageRow) -> some View {
        VStack(alignment:.leading,spacing:12) {
            HStack { Text("请求详情").font(.title2.bold()); Spacer(); Button("完成"){detail=nil}.keyboardShortcut(.defaultAction) }
            Text(r.model).font(.headline).textSelection(.enabled)
            Divider()
            LabeledContent("时间",value:r.date.formatted(date:.abbreviated,time:.standard))
            LabeledContent("来源",value:r.provider)
            LabeledContent("思考强度",value:r.effort)
            LabeledContent("估算成本",value:r.priced ? String(format:"$%.6f",r.data.cost):"未定价")
            LabeledContent("新增输入 / 输出",value:"\(r.data.fresh.formatted()) / \(r.data.output.formatted())")
            LabeledContent("缓存读取 / 写入",value:"\(r.data.hit.formatted()) / \(r.data.written.formatted())")
            LabeledContent("总 Token",value:r.data.tokens.formatted())
            LabeledContent("总耗时",value:r.duration>0 ? "\(r.duration) ms":"—")
            LabeledContent("首字耗时",value:r.first>0 ? "\(r.first) ms":"—")
            LabeledContent("状态码",value:r.status>0 ? String(r.status):"未提供")
        }.padding(24).frame(width:410)
    }
}
private struct UsageRowStyle:ButtonStyle {
    func makeBody(configuration:Configuration)->some View {
        HoverLine(content:configuration.label,pressed:configuration.isPressed)
    }
    struct HoverLine:View {
        let content:ButtonStyleConfiguration.Label, pressed:Bool
        @State private var over=false
        var body:some View {content.background(blue.opacity(pressed ? 0.16:over ? 0.08:0)).onHover{ over=$0 }}
    }
}
