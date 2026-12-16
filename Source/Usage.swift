import SwiftUI
import Foundation

struct Totals: Codable, Equatable {
    var input=0, writes=0, reads=0, output=0, requests=0
    var cost=0.0
    var unknown=0, today=0, recent=0, errors=0, calls=0
    var cached: Double { Double(reads)/Double(max(1,reads+input+writes)) }
    var price: String { requests == 0 || requests == unknown ? "—" : String(format:"≈$%.2f",cost) + (unknown>0 ? "*" : "") }
    static func + (_ a: Self,_ b: Self) -> Self {
        Self(input:a.input+b.input,writes:a.writes+b.writes,reads:a.reads+b.reads,output:a.output+b.output,
             requests:a.requests+b.requests,cost:a.cost+b.cost,unknown:a.unknown+b.unknown,today:a.today+b.today,
             recent:a.recent+b.recent,errors:a.errors+b.errors,calls:a.calls+b.calls)
    }
}
struct Worker: Codable, Identifiable, Equatable {
    let id,name,role,model,state:String
    let start,last:Double
    let stats:Totals
    let tools:[ToolStep]
    var color:Color { state == "active" ? mint : state == "done" ? lilac : muted }
}
struct Usage: Codable,Equatable {
    struct Tool: Codable, Equatable { let name:String;let count:Int }
    let main,children:Totals
    let agents:[Worker]
    let model,effort:String
    let context,capacity:Int
    let start,last:Double
    let warning:String
    let partial:Bool
    let top:[Tool]
    var reported:Double? = nil
    var all:Totals { main+children }
    var active:Int { agents.filter{$0.state=="active"}.count }
    var pct:Double? { reported ?? (capacity>0 && context>0 ? min(100,100*Double(context)/Double(capacity)) : nil) }
    var remaining:String {
        if let pct { return (reported == nil ? "~" : "")+String(Int(max(0,100-pct)))+"% of chat left" }
        return context>0 ? compact(context)+" in" : "—"
    }
    var alert:String {
        if !warning.isEmpty { return warning }
        if let pct, pct>=85 { return "Context running low · "+remaining }
        return ""
    }
}
struct PlanWindow: Codable, Equatable {
    let used,reset,stamp:Double
}
func compact(_ n:Int) -> String {
    for (unit,name) in [(1_000_000_000,"B"),(1_000_000,"M"),(1_000,"k")] where n>=unit {
        let value=Double(n)/Double(unit)
        return String(format:value>=100 ? "%.0f" : value>=10 ? "%.1f" : "%.2f",value)+name
    }
    return String(n)
}
func elapsed(_ seconds:Double) -> String {
    let mins=max(0,Int(seconds/60))
    return mins<1 ? "<1m" : mins<60 ? "\(mins)m" : mins<1440 ? "\(mins/60)h \(mins%60)m" : "\(mins/1440)d \(mins%1440/60)h"
}

struct UsageBar: View {
    @ObservedObject var model:Controller
    @State private var open=false
    init(model: Controller, showDetails: Bool = false) {
        self.model = model
        _open = State(initialValue: showDetails)
    }
    var body:some View {
        let usage=model.data.rows.compactMap(\.usage)
        let total=usage.map(\.all).reduce(Totals(),+)
        let active=usage.map(\.active).reduce(0,+)
        let indexing=model.data.indexing==true && usage.isEmpty
        VStack(alignment:.leading,spacing:10) {
            Button { withAnimation(.easeOut(duration:0.16)) { open.toggle() } } label:{
                HStack(spacing:5) {
                    entry("sun.max.fill","Today · out",indexing ? "Indexing" : compact(total.today),amber)
                    Spacer(minLength:1)
                    entry("waveform.path.ecg","Out / min",indexing ? "—" : compact(total.recent/5),mint)
                    Spacer(minLength:1)
                    entry("person.2.fill","Active agents",indexing ? "—" : String(active),lilac)
                    if !model.pinned {
                        Spacer()
                        entry("sparkles","Session output",indexing ? "—" : compact(total.output),sky)
                        Spacer()
                        entry("dollarsign.circle","API estimate",indexing ? "—" : total.price,coral)
                        Spacer()
                    }
                    Image(systemName:open ? "chevron.up" : "chevron.down").foregroundStyle(muted).font(.caption.bold())
                }.frame(maxWidth:.infinity).contentShape(Rectangle())
            }.buttonStyle(.plain).help("Output today across open sessions, trailing five-minute rate, and recently active subagents")
            if open {
                HStack {
                    Text("Open sessions · \(usage.count) of \(model.data.rows.count) indexed")
                    Spacer()
                    Text(total.price+" API est.").foregroundStyle(amber)
                }.font(.caption.weight(.medium))
                // Terminal and the Claude app can count against different limits, so never merge them.
                ForEach(sources,id:\.self) { source in
                    let rows=model.data.rows.filter { $0.host==source }
                    VStack(alignment:.leading,spacing:5) {
                        HStack {
                            HostLabel(host:rows.allSatisfy { $0.integratedTerminal==true } ? "VS Code · Terminal" : source)
                            Spacer()
                            Text(compact(rows.compactMap(\.usage).map(\.all.today).reduce(0,+))+" out today").foregroundStyle(amber)
                        }
                        if let limits=model.data.limitsBySource?[source], !limits.isEmpty {
                            ForEach(["five","week"],id:\.self) { key in
                                if let w=limits[key] { limit(key=="five" ? "5 hours" : "7 days",w) }
                            }
                        } else if source=="Desktop" {
                            Text("Limits: see the usage card in the Claude app").foregroundStyle(muted)
                        } else if model.data.meterEnabled==true {
                            Text("Limits: waiting for the next reply in a terminal session").foregroundStyle(muted)
                        }
                    }
                }
                if model.data.meterEnabled != true {
                    Button("Show terminal limits…"){ model.configure("meter-on") }.buttonStyle(ChipStyle(tint:sky))
                }
                Text("Today counts output since local midnight for open sessions. The API estimate covers their full recorded history. * Partial pricing.").foregroundStyle(muted).fixedSize(horizontal:false,vertical:true)
            }
        }.font(.caption).padding(.horizontal,15).padding(.vertical,10)
        .background(LinearGradient(colors:[Color(rgb:0x202135),Color(rgb:0x171923)],startPoint:.leading,endPoint:.trailing))
        .overlay(alignment:.bottom){Divider()}
    }
    var sources:[String] { ["Terminal","VS Code","Desktop"].filter { name in model.data.rows.contains { $0.host==name } } }
    func limit(_ name:String,_ w:PlanWindow)->some View {
        let now=Date().timeIntervalSince1970
        return HStack {
            Text(name)
            ProgressView(value:w.used,total:100).tint(w.used>85 ? amber:mint)
            Text("\(Int(w.used))% used · resets in "+elapsed(w.reset-now)+(now-w.stamp>900 ? " · "+age(w.stamp)+" ago" : ""))
        }.help("Last reported "+age(w.stamp)+" ago")
    }
    func entry(_ icon:String,_ label:String,_ value:String,_ tint:Color)->some View {
        VStack(alignment:.leading,spacing:3) {
            Label(label,systemImage:icon).font(.system(size:10.5,weight:.medium)).foregroundStyle(tint)
            Text(value).font(.system(size:15,weight:.semibold,design:.rounded)).monospacedDigit()
        }
    }
}
struct UsageLine:View {
    let u:Usage
    let select:(Int)->Void
    var body:some View {
        VStack(alignment:.leading,spacing:6) {
            HStack(spacing:7) {
                Button {select(0)} label:{
                    HStack(spacing:5) {
                        Image(systemName:"sparkles").foregroundStyle(amber)
                        Text(compact(u.all.output)+" out")
                        if u.context>0 || u.reported != nil {
                            Text("·").foregroundStyle(muted)
                            Text(u.remaining).foregroundStyle((u.pct ?? 0)>=85 ? amber : sky)
                        }
                    }
                }.buttonStyle(.plain).help("Usage, context and estimated cost")
                Spacer(minLength:0)
                if !u.agents.isEmpty {
                    Button {select(1)} label:{
                        HStack(spacing:4) {
                            if u.active>0 { Circle().fill(mint).frame(width:6,height:6).shadow(color:mint,radius:3) }
                            Image(systemName:"person.2.fill")
                            Text(u.active>0 ? "\(u.active)/\(u.agents.count)" : "\(u.agents.count)")
                            Image(systemName:"chevron.right").font(.system(size:8,weight:.bold))
                        }.padding(.vertical,4).padding(.horizontal,7).background(lilac.opacity(0.13),in:Capsule())
                    }.buttonStyle(.plain).foregroundStyle(lilac).help("\(u.active) active · \(u.agents.count) recorded subagents")
                     .accessibilityLabel("Browse \(u.agents.count) subagents, \(u.active) active")
                }
            }.font(.system(size:11.5,weight:.semibold,design:.rounded)).monospacedDigit()
            if !u.alert.isEmpty {
                Label(u.alert,systemImage:"exclamationmark.triangle.fill").font(.caption.weight(.medium)).foregroundStyle(amber)
            }
        }
    }
}
struct UsageDetail:View {
    let u:Usage
    @State private var scope=0
    var body:some View {
        let numbers=scope==0 ? u.all : scope==1 ? u.main : u.children
        VStack(alignment:.leading,spacing:9) {
            HStack {
                Text(u.model.isEmpty ? "Main chat" : u.model).fontWeight(.semibold)
                Text(u.effort.capitalized).foregroundStyle(lilac)
                Spacer()
                if u.start>0 { Label(elapsed(Date().timeIntervalSince1970-u.start),systemImage:"clock").foregroundStyle(muted).help("Elapsed since first recorded response, including idle time") }
            }
            if let pct=u.pct {
                HStack {
                    Text("Main context").foregroundStyle(muted)
                    Spacer()
                    Text(u.remaining).foregroundStyle(pct>=85 ? amber:sky)
                }
                GeometryReader { geo in
                    Capsule().fill(stroke).overlay(alignment:.leading) {
                        Capsule().fill(LinearGradient(colors:pct>=85 ? [amber,rose] : [sky,teal],startPoint:.leading,endPoint:.trailing))
                            .frame(width:geo.size.width*pct/100)
                    }
                }.frame(height:6)
                if u.reported==nil { Text("Estimated from last input · "+compact(u.context)+" / "+compact(u.capacity)).foregroundStyle(muted).font(.caption) }
            }
            if !u.agents.isEmpty && u.all.output>0 {
                let share=Double(u.children.output)/Double(u.all.output)
                GeometryReader { geo in
                    HStack(spacing:0) {
                        Rectangle().fill(amber).frame(width:geo.size.width*(1-share))
                        Rectangle().fill(lilac)
                    }.clipShape(Capsule())
                }.frame(height:6)
                HStack {
                    Text("Main \(compact(u.main.output))").foregroundStyle(amber)
                    Spacer()
                    Text("Agents \(compact(u.children.output)) · \(Int((100*share).rounded()))%").foregroundStyle(lilac)
                }.font(.caption.weight(.medium))
                Picker("Token scope",selection:$scope) {
                    Text("All").tag(0);Text("Main chat").tag(1);Text("Agents").tag(2)
                }.labelsHidden().pickerStyle(.segmented)
            }
            Grid(alignment:.leading,horizontalSpacing:9,verticalSpacing:5) {
                metric("Output tokens",numbers.output.formatted())
                metric("Output / min · last 5m", (numbers.recent/5).formatted())
                metric("Uncached input",numbers.input.formatted())
                metric("Cache writes",numbers.writes.formatted())
                metric("Cache reads",numbers.reads.formatted())
                metric("Input from cache",String(format:"%.1f%%",100*numbers.cached))
                metric("Model requests",numbers.requests.formatted())
                metric("Tools · errors","\(numbers.calls.formatted()) · \(numbers.errors.formatted())")
                metric("Standard API estimate",numbers.price)
            }
            Text((u.partial ? "Some records unavailable. " : "")+(numbers.unknown>0 ? "* \(numbers.unknown) unpriced requests. " : "")+"Token estimate only. Subscription charges may differ.")
                .foregroundStyle(muted).font(.caption).fixedSize(horizontal:false,vertical:true)
        }.font(.system(size:12,weight:.medium)).monospacedDigit()
    }
    func metric(_ key:String,_ value:String)->some View {
        GridRow { Text(key).foregroundStyle(muted);Spacer();Text(value).gridColumnAlignment(.trailing) }
    }
}

struct AgentList:View {
    let u:Usage
    @State private var selected:String?
    @State private var filter="all"
    @State private var query=""
    @State private var limit=5
    var body:some View {
        let matches=u.agents.filter { a in
            (filter=="all" || a.state==filter) && (query.isEmpty || (a.name+" "+a.role+" "+a.model+" "+a.id).localizedCaseInsensitiveContains(query))
        }
        VStack(alignment:.leading,spacing:8) {
            HStack {
                Text("\(u.agents.count) subagents").fontWeight(.semibold)
                Spacer()
                Menu {
                    ForEach(["all","active","quiet","done"],id:\.self) { state in
                        Button(state.capitalized+" · "+String(state=="all" ? u.agents.count:u.agents.filter{$0.state==state}.count)) {
                            filter=state;limit=5
                        }
                    }
                } label:{Label(filter.capitalized,systemImage:"line.3.horizontal.decrease.circle")}.menuStyle(.borderlessButton).fixedSize()
            }
            if u.agents.count>5 {
                TextField("Find an agent, role or model",text:$query).textFieldStyle(.roundedBorder).onChange(of:query){_,_ in limit=5}
            }
            if matches.isEmpty { Text("No matching agents").foregroundStyle(muted) }
            ForEach(matches.prefix(limit)) { a in
                let expanded=selected==a.id
                VStack(alignment:.leading,spacing:7) {
                    Button { selected=expanded ? nil:a.id } label:{
                        HStack(spacing:8) {
                            Image(systemName:a.state=="active" ? "waveform" : a.state=="done" ? "checkmark.circle.fill" : "moon.fill")
                                .foregroundStyle(a.color).frame(width:23,height:25).background(a.color.opacity(0.13),in:RoundedRectangle(cornerRadius:7))
                            VStack(alignment:.leading,spacing:2) {
                                Text(verbatim:a.name).fontWeight(.semibold).lineLimit(expanded ? nil:1)
                                Text(verbatim: [a.state.capitalized,age(a.last),a.tools.first?.label ?? a.model].joined(separator:" · ")).font(.caption).foregroundStyle(muted).lineLimit(1)
                            }
                            Spacer(minLength:0)
                            Text(compact(a.stats.output)).foregroundStyle(lilac).monospacedDigit()
                            Image(systemName:expanded ? "chevron.up":"chevron.down").font(.system(size:9,weight:.bold)).foregroundStyle(muted)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    if expanded {
                        Divider()
                        Text(verbatim:a.role+" · "+a.model+" · "+String(a.id.prefix(7))).foregroundStyle(a.color)
                        Text("\(a.stats.output.formatted()) out · \(a.stats.requests) requests · \(a.stats.price) API est.")
                        Text("\(a.stats.calls) tool calls · \(a.stats.errors) errors · "+elapsed(a.last-a.start)+" observed").foregroundStyle(muted)
                        ForEach(a.tools.indices,id:\.self){ i in
                            HStack {Text(verbatim:a.tools[i].label);Spacer();Text(age(a.tools[i].time))}.foregroundStyle(muted)
                        }
                    }
                }.padding(9).background(canvas.opacity(0.8),in:RoundedRectangle(cornerRadius:9))
            }
            if matches.count>limit {
                Button("Show more · \(matches.count-limit) remaining"){limit+=10}.buttonStyle(ChipStyle(tint:lilac))
            }
            Text("Active means a response in the last 2 minutes with no completion signal. Counts show output tokens.").font(.caption).foregroundStyle(muted).fixedSize(horizontal:false,vertical:true)
        }.font(.system(size:12))
    }
}
