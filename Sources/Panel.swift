import SwiftUI

// One material for the whole popover. The moving pages never own a backdrop.
private struct WindowFrost: NSViewRepresentable {
    var strength: CGFloat
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .popover
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }
    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.alphaValue = strength
    }
}

// Resizing a SwiftUI gradient fill and stroke re-rasterizes the popover at
// every size. Keep both gradients on the compositor and only resize the rim.
private struct FrostWash: NSViewRepresentable {
    let dark: Bool
    final class WashView: NSView {
        private let tint = CAGradientLayer()
        private let edge = CAGradientLayer()
        private let rim = CAShapeLayer()
        private var dark: Bool?
        override var isFlipped: Bool { true }
        override func hitTest(_ point:NSPoint) -> NSView? { nil }
        override init(frame:NSRect) {
            super.init(frame:frame)
            wantsLayer=true
            for gradient in [tint,edge] {
                gradient.startPoint = .zero
                gradient.endPoint = CGPoint(x:1,y:1)
                layer?.addSublayer(gradient)
            }
            tint.locations=[0,0.44,1]
            tint.cornerRadius=20
            tint.cornerCurve = .continuous
            tint.masksToBounds=true
            rim.lineWidth=0.75
            rim.fillColor=nil
            rim.strokeColor=NSColor.white.cgColor
            edge.mask=rim
        }
        required init?(coder:NSCoder) { nil }
        func update(_ isDark:Bool) {
            guard dark != isDark else { return }
            dark=isDark
            let base = isDark ? NSColor(white:0.12,alpha:1) :
                NSColor(srgbRed:0.925,green:0.925,blue:0.94,alpha:1)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            tint.colors=(isDark ? [0.46,0.36,0.50] : [0.64,0.52,0.74]).map { base.withAlphaComponent($0).cgColor }
            edge.colors=(isDark ? [0.20,0,0.10] : [0.66,0,0.46]).map { NSColor.white.withAlphaComponent($0).cgColor }
            CATransaction.commit()
        }
        override func layout() {
            super.layout()
            guard bounds != tint.frame else {return}
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            tint.frame=bounds
            edge.frame=bounds
            rim.frame=edge.bounds
            rim.contentsScale=window?.backingScaleFactor ?? 2
            let inset=rim.lineWidth/2
            rim.path=CGPath(roundedRect:rim.bounds.insetBy(dx:inset,dy:inset),
                            cornerWidth:20-inset,cornerHeight:20-inset,transform:nil)
            CATransaction.commit()
        }
    }
    func makeNSView(context:Context) -> WashView { WashView(frame:.zero) }
    func updateNSView(_ view:WashView,context:Context) { view.update(dark) }
}

struct OrbitBackdrop: View {
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        SwiftUI.Group {
            if opaque {
                scheme == .dark ? Color(white:0.12) : Color(red:0.965,green:0.971,blue:0.982)
            } else {
                #if compiler(>=6.2)
                if #available(macOS 26.0, *) {
                    WindowFrost(strength:0.86)
                        .overlay {
                            Color.clear.glassEffect(.clear, in:RoundedRectangle(cornerRadius:20,style:.continuous))
                        }
                        .overlay { FrostWash(dark:scheme == .dark) }
                } else {
                    WindowFrost(strength:1)
                }
                #else
                WindowFrost(strength:1)
                #endif
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// Keep text and meters on a quiet surface without a separate lens per card.
struct OrbitTile: View {
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorScheme) private var scheme
    let radius: CGFloat
    var body: some View {
        RoundedRectangle(cornerRadius:radius,style:.continuous)
            .fill(opaque ? Color(nsColor:.controlBackgroundColor) :
                  (scheme == .dark ? Color.white.opacity(0.085) : Color.white.opacity(0.72)))
    }
}

private let accent = Color(nsColor:NSColor(name:nil) { appearance in
    appearance.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua
        ? NSColor(srgbRed:0.40,green:0.64,blue:1,alpha:1)
        : NSColor(srgbRed:0.20,green:0.40,blue:0.88,alpha:1)
})
private let mint = Color(red: 0.04,green: 0.66,blue: 0.55)
private func clock(_ date: Date, _ pattern: String) -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier:"zh_CN")
    f.dateFormat = pattern
    return f.string(from:date)
}
func resets(_ date: Date?, at now: Date) -> String {
    guard let date else { return "未提供重置时间" }
    if date <= now { return "已到重置时间 · 待确认" }
    let seconds = date.timeIntervalSince(now)
    let hours = Int(seconds / 3600)
    if hours >= 24 { return "\(hours / 24)天\(hours % 24)小时后重置" }
    if seconds < 60 { return "不到1分钟后重置" }
    let minutes = Int(seconds / 60)
    if hours > 0 { return "\(hours)小时\(minutes % 60)分后重置" }
    return "\(minutes)分钟后重置"
}
private func updated(_ date: Date, at now: Date) -> String {
    Calendar.current.isDate(date,inSameDayAs:now) ? clock(date,"HH:mm") : clock(date,"M/d HH:mm")
}
private enum Motion {
    static func delay(_ row: Int) -> Double { [0,0.085,0.16,0.225][min(row,3)] }
    static let retreat = 0.30
    static let entrance = Animation.timingCurve(0.20,0.68,0.22,1,duration:0.54)
    static let fill = Animation.timingCurve(0.25,0.60,0.25,1,duration:0.56)
    static let lens = Animation.smooth(duration:0.38,extraBounce:0)
    static let feedback = Animation.timingCurve(0.23,1,0.32,1,duration:0.12)
    static let fade = Animation.timingCurve(0.23,1,0.32,1,duration:0.16)
    static let travel = Animation.timingCurve(0.77,0,0.175,1,duration:0.28)
    static let page = Animation.timingCurve(0.23,1,0.32,1,duration:0.32)
}

// Separate the two sets of text without delaying navigation or queuing callbacks.
private struct PageReveal: AnimatableModifier {
    var animatableData: CGFloat
    let distance: CGFloat
    func body(content: Content) -> some View {
        content.offset(x:distance * (1 - animatableData))
            .opacity(Double(max(0, (animatableData - 0.36) / 0.64)))
    }
}

private struct PanelButton: ButtonStyle {
    var card = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.isEnabled) private var enabled
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        let pressed = enabled && configuration.isPressed
        configuration.label
            .overlay {
                RoundedRectangle(cornerRadius:card ? 14 : 7)
                    .fill(accent.opacity(enabled && hovered ? 0.08 : 0))
                    .allowsHitTesting(false)
            }
            .opacity(pressed ? 0.75 : 1)
            .scaleEffect(pressed && !reduced ? (card ? 0.988 : 0.95) : 1)
            .animation(Motion.feedback,value:pressed)
            .animation(Motion.feedback,value:hovered)
            .onHover { hovered = $0 }
    }
}

// One trigger per visible list. Refreshes and clock ticks never restart the entrance.
private struct EntryList<Content: View>: View {
    let open: Bool
    let instant: Bool
    @ViewBuilder var content: (Bool) -> Content
    @State private var ready = false

    var body: some View {
        content(instant || ready)
            .onChange(of:open,initial:true) { _, showing in
                ready = showing
            }
    }
}

// Only the outgoing subtree receives this progress. Selection itself is immediate.
private struct TabExit: EnvironmentKey {
    static let defaultValue: CGFloat = -1
}
private extension EnvironmentValues {
    var tabExit: CGFloat {
        get { self[TabExit.self] }
        set { self[TabExit.self] = newValue }
    }
}

private struct TabRetreat: AnimatableModifier {
    var animatableData: CGFloat
    let lastRow: Int
    func body(content: Content) -> some View {
        let stagger = CGFloat(lastRow) * 0.25
        content.environment(\.tabExit,animatableData * (1 + stagger) - stagger)
            .allowsHitTesting(animatableData == 0)
    }
}

// The window follows its own timing curve. Section fades use elapsed time,
// so an early burst of window motion doesn't also rush the text into view.
enum PanelMotion {
    static func duration(expanding:Bool) -> Double { expanding ? 0.48 : 0.36 }

    // Cubic Bezier (.22,1,.36,1) on open, (.4,0,.2,1) on close.
    // Solve x(u) for time before evaluating y(u); both x curves are monotone.
    static func travel(phase:CGFloat, expanding:Bool) -> CGFloat {
        if phase <= 0 {return 0}
        if phase >= 1 {return 1}
        let x = expanding ? phase : 1-phase
        let a:CGFloat = expanding ? 0.22 : 0.4
        let b:CGFloat = expanding ? 0.36 : 0.2
        var low:CGFloat=0, high:CGFloat=1
        for _ in 0..<18 {
            let u=(low+high)/2, v=1-u
            if 3*u*v*(a*v+b*u)+u*u*u < x {low=u} else {high=u}
        }
        let u=(low+high)/2, v=1-u
        return expanding ? 1-v*v*v : 1-u*u*(3-2*u)
    }

    static func visibility(phase:CGFloat, expanding:Bool, usage:Bool, slot:Int) -> CGFloat {
        let entering = usage == expanding
        let seconds = (expanding ? phase : 1-phase) * duration(expanding:expanding)
        let delay = CGFloat(entering ? slot : 3-slot) * (expanding ? 0.040 : 0.035)
        let span:CGFloat = entering ? (expanding ? 0.34 : 0.25) : 0.14
        let t = min(1,max(0,(seconds-delay)/span))
        if !entering {return 1-t*t*(3-2*t)}
        return expanding ? t*(2-t) : t*t*(3-2*t)
    }
}

final class UsageTransition:ObservableObject {
    var moving=false
    var expanding=true
    @Published var phase:CGFloat=0
}

private struct PagePresentation:EnvironmentKey {
    static let defaultValue:(UsageTransition,Bool)?=nil
}
private extension EnvironmentValues {
    var presentationWave:(UsageTransition,Bool)? {
        get { self[PagePresentation.self] }
        set { self[PagePresentation.self] = newValue }
    }
}

struct PageWave:ViewModifier {
    let gate:UsageTransition
    let usage:Bool
    func body(content:Content) -> some View {
        content.environment(\.presentationWave,(gate,usage))
    }
}

// Only these lightweight wrappers subscribe to time. No layout changes,
// delayed tasks or independent animation clocks during a window resize.
private struct SectionPhase:ViewModifier {
    @ObservedObject var gate:UsageTransition
    let usage:Bool
    let slot:Int
    func body(content:Content) -> some View {
        let value=PanelMotion.visibility(phase:gate.phase, expanding:gate.expanding, usage:usage, slot:slot)
        content.opacity(Double(value)).offset(y:(1-value)*(slot==0 ? 8:12))
    }
}
private struct SectionReveal:ViewModifier {
    let slot:Int
    @Environment(\.presentationWave) private var wave
    func body(content:Content) -> some View {
        if let (gate,usage)=wave {
            content.modifier(SectionPhase(gate:gate,usage:usage,slot:slot))
        } else { content }
    }
}

// Keep opacity and translation on the same interpolated progress, even on interruption.
private struct WaveEntry: AnimatableModifier {
    var animatableData: CGFloat
    let slot: Int
    @Environment(\.tabExit) private var exit
    func body(content: Content) -> some View {
        let t = min(1,max(0,exit + CGFloat(slot) * 0.25))
        let visible = animatableData * (1 - t * t * (3 - 2*t))
        let rise: CGFloat = slot == 0 ? 10 : CGFloat(22 - slot)
        content.opacity(Double(visible))
            .offset(y:rise * (1 - visible))
    }
}

extension View {
    func enter(_ ready: Bool, row: Int) -> some View {
        let slot = min(row,3)
        return modifier(WaveEntry(animatableData:ready ? 1 : 0,slot:slot))
            .animation(ready ? Motion.entrance.delay(Motion.delay(slot)) : nil,value:ready)
            .modifier(SectionReveal(slot:slot))
    }
}

// Magnify the label at a lens edge, then return to pixel-aligned type at rest.
private struct LensFocus: AnimatableModifier {
    var animatableData: CGFloat
    func body(content: Content) -> some View {
        let phase = animatableData - animatableData.rounded()
        let magnification = 1 + 0.13 * pow(sin(.pi * phase), 2)
        content.scaleEffect(magnification)
    }
}

private struct SelectionPill: View {
    let solid: Bool
    let interactive: Bool
    private let blue = Color(red:0.085,green:0.26,blue:0.76)
    var body: some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0,*), !solid {
            // Put color behind the glass, leaving its rim and reflections unobstructed.
            Color.clear
                .glassEffect(.clear.interactive(interactive),in:Capsule())
                .background(Capsule().fill(blue))
                .overlay {
                    Capsule().strokeBorder(
                        LinearGradient(colors:[.white.opacity(0.82),.white.opacity(0.10),
                                               .white.opacity(0.06),.white.opacity(0.52)],
                                       startPoint:.topLeading,endPoint:.bottomTrailing),lineWidth:1.2)
                }
                .shadow(color:blue.opacity(0.26),radius:2,y:1)
        } else { Capsule().fill(blue) }
        #else
        Capsule().fill(blue)
        #endif
    }
}

private struct ProductTabs: View {
    @Binding var selection: Group
    let snapshot: Bool
    @GestureState private var dragPosition: CGFloat?
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.accessibilityReduceMotion) private var reduced
    private func tabLabel(_ group: Group) -> some View {
        HStack(spacing:5) {
            Image(nsImage:ProductGlyph.image(group)).renderingMode(.template).accessibilityHidden(true)
            Text(group.productName).font(.system(size:12.5,weight:.medium)).lineLimit(1).minimumScaleFactor(0.92)
        }.frame(maxWidth:.infinity).frame(height:29)
    }
    var body: some View {
        let products = Group.allCases
        let index = products.firstIndex(of:selection) ?? 0
        let gap: CGFloat = 2
        let strideCount = CGFloat(products.count)
        return HStack(spacing:gap) {
            ForEach(products,id:\.self) { g in
                let active = selection == g
                Button { if !active { selection = g } } label: {
                    tabLabel(g).foregroundStyle(Color.primary).contentShape(Capsule())
                }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
            }
        }
        .overlay {
            GeometryReader { geo in
                let stride = (geo.size.width + gap) / strideCount
                let position = dragPosition ?? CGFloat(index)
                let x = position * stride
                // Move the lens and counter-translate the labels so they stay anchored
                // to their buttons. Only the portion inside the lens is magnified.
                SelectionPill(solid:opaque || snapshot,interactive:!reduced)
                    .frame(width:stride - gap,height:geo.size.height)
                    .overlay(alignment:.leading) {
                        HStack(spacing:gap) {
                            ForEach(products,id:\.self) { tabLabel($0) }
                        }
                        .frame(width:geo.size.width)
                        .foregroundStyle(.white)
                        .offset(x:-x)
                        .frame(width:stride - gap,alignment:.leading)
                        .modifier(LensFocus(animatableData:reduced || opaque ? 0 : position))
                        .clipShape(Capsule())
                    }
                    .offset(x:x)
                    .animation(reduced || dragPosition != nil ? nil : Motion.lens,value:position)
            }
            .allowsHitTesting(false).accessibilityHidden(true)
        }
        .overlay {
            // One pointer surface covers the gaps too. The buttons retain keyboard and VoiceOver actions.
            GeometryReader { geo in
                let stride = (geo.size.width + gap) / strideCount
                Color.clear.contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance:0)
                        .updating($dragPosition) { event, position, transaction in
                            guard enabled, abs(event.translation.width) > 3 || position != nil else { return }
                            transaction.animation = nil
                            let start = Int((event.startLocation.x + gap/2) / stride)
                            let raw = start == index
                                ? CGFloat(index) + event.translation.width / stride
                                : (event.location.x + gap/2) / stride - 0.5
                            position = min(strideCount - 1,max(0,raw))
                        }
                        .onEnded { event in
                            guard enabled, event.location.y >= -24, event.location.y <= geo.size.height + 24 else { return }
                            let target = min(products.count - 1,max(0,Int((event.location.x + gap/2) / stride)))
                            if target != index { selection = products[target] }
                        })
            }.accessibilityHidden(true)
        }
        .padding(2).background(Capsule().fill(Color.secondary.opacity(0.10)))
    }
}

// Sample once per refresh. Time is measured in thirds of a second; a
// segment covers one, two or three 120° units. Endpoint velocities match.
struct OrbitRotation {
    let steps: [Int]
    private let period: Int

    init(steps: [Int] = (0..<96).map { _ in Int.random(in:1...3) }) {
        precondition(!steps.isEmpty && steps.allSatisfy { (1...3).contains($0) })
        self.steps = steps
        period = steps.reduce(0,+)
    }

    func degrees(at seconds: Double) -> Double {
        let units = seconds * 3
        var remaining = units.truncatingRemainder(dividingBy:Double(period))
        for step in steps {
            let length = Double(step)
            if remaining <= length {
                let phase = 2 * Double.pi * remaining / length
                return 120 * (units - 0.32 * length * sin(phase) / (2 * .pi))
            }
            remaining -= length
        }
        return 120 * units
    }
}

// A3b combines the hand and the upper-right sector in a single outline.
// Split that cubic at t=0.55. The other five SVG paths remain untouched.
struct OrbitLoader: View {
    let degrees: Double
    var stationary = false
    private static let track: NSImage = {
        let source = String(decoding:orbitSource,as:UTF8.self)
        let start = source.range(of:"<path")!.lowerBound
        let end = source.range(of:"/>",range:start..<source.endIndex)!.upperBound
        let cap = """
        <path d="M54.10065 28.01882 C57.38221 22.72290 60.04609 16.58836 60.3758 10.297
        A3.2 3.2 0 0 1 64.6104 7.4379 A45 45 0 0 1 92.5621 35.3896
        A3.2 3.2 0 0 1 89.703 39.6242 C83.41164 39.95391 77.27710 42.61779 71.98118 45.89935
        Q69 47.5 67.5 44 Q64 36 56 32.5 Q52.5 31 54.10065 28.01882Z"/>
        """
        return NSImage(data:Data(source.replacingCharacters(in:start..<end,with:cap).utf8))!
    }()

    var body: some View {
        if stationary {
            Image(nsImage:orbitArt).renderingMode(.original).resizable().interpolation(.high).aspectRatio(1,contentMode:.fit)
        } else {
            Canvas { ctx, size in
                let scale = min(size.width,size.height)/100
                ctx.scaleBy(x:scale,y:scale)
                let ring = ctx.resolve(Image(nsImage:Self.track).renderingMode(.original))
                // Draw the six stationary A3b petals untouched; only the rotating hand connects to them.
                ctx.draw(ring,in:CGRect(x:0,y:0,width:100,height:100))
                for path in Self.pointerPaths(degrees:degrees) {
                    ctx.fill(path,with:.color(.black))
                }
            }
        }
    }

    // Endpoints of the six radius-45 arcs in Orbit.svg, measured from the home ray.
    static let arcs: [(Double, Double)] = [
        (-26.05,26.05), (44.78,92.05), (109.95,154.05),
        (171.95,212.05), (229.95,266.05), (283.95,316.67)
    ]

    // Smooth inner-arc bounds of each petal (strictly inside its rounded inner corners).
    private struct Sector {
        let lo: Double
        let hi: Double
        let inLo: Double
        let inHi: Double
        let isHome: Bool

        func innerRadius(at relDeg: Double) -> Double {
            if isHome {
                let d = abs(relDeg)
                if d <= 26.08 {
                    let t = d / 26.08
                    return 18.21 + 0.29 * t * t
                }
                let t = min(1, (d - 26.08) / 8.35)
                return 18.50 + 1.80 * t * t
            }
            return 17.45 + 0.0601 * relDeg
        }

        func innerTangent(at relDeg: Double, sign: Double) -> CGPoint {
            let eps = 0.20
            let p1 = OrbitLoader.polar(r:innerRadius(at:relDeg - eps), relDeg:relDeg - eps)
            let p2 = OrbitLoader.polar(r:innerRadius(at:relDeg + eps), relDeg:relDeg + eps)
            let dx = Double(p2.x - p1.x) * sign, dy = Double(p2.y - p1.y) * sign
            let len = hypot(dx, dy)
            return CGPoint(x:dx/len, y:dy/len)
        }
    }

    private static let sectors: [Sector] = [
        .init(lo:-26.05, hi:26.05,  inLo:-29.00, inHi:29.00,  isHome:true),
        .init(lo:44.78,  hi:92.05,  inLo:60.09,  inHi:87.50,  isHome:false),
        .init(lo:109.95, hi:154.05, inLo:115.59, inHi:151.15, isHome:false),
        .init(lo:171.95, hi:212.05, inLo:175.76, inHi:210.36, isHome:false),
        .init(lo:229.95, hi:266.05, inLo:232.41, inHi:265.28, isHome:false),
        .init(lo:283.95, hi:316.67, inLo:285.39, inHi:317.09, isHome:false)
    ]

    private static func normalize(_ degrees: Double) -> Double {
        let angle = degrees.truncatingRemainder(dividingBy:360)
        return angle < 0 ? angle + 360 : angle
    }

    private static func polar(r: Double, relDeg: Double) -> CGPoint {
        let a = (relDeg - 45) * .pi / 180
        return CGPoint(x:50 + r * cos(a), y:50 + r * sin(a))
    }

    private static func localPoint(u: Double, v: Double, relDeg: Double) -> CGPoint {
        let a = (relDeg - 45) * .pi / 180
        let ca = cos(a), sa = sin(a)
        return CGPoint(x:50 + u * ca - v * sa, y:50 + u * sa + v * ca)
    }

    private static func smoothstep(_ a: Double, _ b: Double, _ x: Double) -> Double {
        let t = min(1, max(0, (x - a) / (b - a)))
        return t * t * (3 - 2 * t)
    }

    // Intersect A + s1*tA = B - s2*tB to locate the tangent corner of a concave fillet.
    private static func intersectRays(_ a: CGPoint, _ tA: CGPoint, _ b: CGPoint, _ tB: CGPoint) -> (Double, Double)? {
        let det = Double(tA.x * tB.y - tA.y * tB.x)
        guard abs(det) > 0.08 else { return nil }
        let dx = Double(b.x - a.x), dy = Double(b.y - a.y)
        return ((dx * Double(tB.y) - dy * Double(tB.x)) / det,
                (Double(tA.x) * dy - Double(tA.y) * dx) / det)
    }

    // Blend the whole profile toward the next sector. The neck leads the
    // rim slightly without pulsing at each gap.
    static func profile(at degrees: Double) -> (span:Double, waist:Double, distance:Double) {
        let angle = normalize(degrees)
        var prior = 0.0
        var width = 26.05
        for (lo,hi) in arcs.dropFirst() + [(333.95,386.05)] {
            let center = (lo + hi)/2
            let next = (hi - lo)/2
            if angle <= center {
                let t = (angle - prior)/(center - prior)
                let blend = t*t*(3 - 2*t)
                let lead = blend + 0.13*pow(sin(.pi*t),2)
                let target = width + (next-width)*lead
                let strength = (target-16.36)/9.69
                let span = width + (next-width)*blend
                return (span, 5.15 + 1.75*strength, 19.0 - 6.0*strength)
            }
            prior = center
            width = next
        }
        return (26.05,6.90,13.0)
    }

    private static func pointerPaths(degrees:Double) -> [Path] {
        let alpha = normalize(degrees)
        let (sector,waist,reach) = profile(at:alpha)
        // Limit how much of a gap the foreground hand covers. Its circular
        // leading edge shares the exact center and radius of the SVG rim.
        let coreSpan = 8.2 + (sector - 16.36) * 0.28
        let rim = 45.0, corner = 3.2, hub = 10.7
        func local(_ u:Double,_ v:Double) -> CGPoint {
            localPoint(u:u, v:v, relDeg:alpha)
        }
        // Shared tangent directions at the hub, neck and rim keep the joins smooth.
        func side(_ sign:Double,_ span:Double) -> [CGPoint] {
            let theta = span * .pi/180
            func point(_ x:Double,_ y:Double) -> CGPoint { local(x,y*sign) }
            func radial(_ r:Double,_ d:Double) -> CGPoint {
                point(r*cos(theta)-d*sin(theta), r*sin(theta)+d*cos(theta))
            }
            let join = Double.pi/3
            let x = hub*cos(join), y = hub*sin(join)
            let start = point(x,y)
            let tangent = point(x+4.8*sin(join),y-4.8*cos(join))
            let end = radial(rim-corner,corner)
            let k = corner*0.55228475
            let reachIn = max(3.2, (reach - x) * 0.48)
            return [start,tangent,point(reach-reachIn,waist),point(reach,waist),
                    point(reach+7.5,waist),radial(max(reach+10,27),corner),end,
                    radial(rim-corner+k,corner),radial(rim,k),radial(rim,0)]
        }
        let l = side(-1,coreSpan), r = side(1,coreSpan)
        let svgCenter = alpha - 45
        var core = Path()
        core.move(to:l[0])
        for i in [0,3,6] { core.addCurve(to:l[i+3],control1:l[i+1],control2:l[i+2]) }
        core.addArc(center:CGPoint(x:50,y:50),radius:rim,
                    startAngle:.degrees(svgCenter - coreSpan),endAngle:.degrees(svgCenter + coreSpan),clockwise:false)
        for i in [6,3,0] { core.addCurve(to:r[i],control1:r[i+2],control2:r[i+1]) }
        core.addArc(center:CGPoint(x:50,y:50),radius:hub,
                    startAngle:.degrees(svgCenter + 60),endAngle:.degrees(svgCenter + 300),clockwise:false)
        core.closeSubpath()

        var paths = [core]
        let radialUnit = CGPoint(x:cos(svgCenter * .pi/180), y:sin(svgCenter * .pi/180))
        let vAtRim = rim * sin(coreSpan * .pi/180)

        // Add concave organic fillets strictly where the hand contacts a petal's inner arc.
        for sec in sectors {
            let mid = (sec.inLo + sec.inHi)/2
            var delta = mid - alpha
            while delta > 180 { delta -= 360 }
            while delta < -180 { delta += 360 }
            let alphaLocal = mid - delta
            if alphaLocal < sec.lo - 22 || alphaLocal > sec.hi + 22 { continue }

            for sign in [-1.0, 1.0] {
                let nearPhi = min(sec.inHi, max(sec.inLo, alphaLocal))
                let rInRef = sec.innerRadius(at:nearPhi)
                let frac = min(1, max(0, (rInRef - reach)/(rim - reach)))
                let vCore = waist + (vAtRim - waist) * (frac * frac)
                let betaCore = atan2(vCore, max(reach, rInRef)) * 180 / .pi

                let edge = alphaLocal + sign * betaCore
                let limit = sign > 0 ? sec.inHi : sec.inLo
                let near = sign > 0 ? sec.inLo : sec.inHi
                let overlap = sign * (edge - near)
                let room = sign * (limit - edge)
                guard overlap > 0.1, room > 0.1 else { continue }

                let fadeIn = smoothstep(0.1, 4.5, overlap)
                let axisMargin = sign > 0 ? (alphaLocal - (sec.lo - 6)) : ((sec.hi + 6) - alphaLocal)
                let weight = fadeIn * smoothstep(0.0, 6.5, axisMargin)
                guard weight > 0.01 else { continue }

                let secHalf = (sec.hi - sec.lo)/2
                let maxFlare = 11.5 + (secHalf - 16.36) * 0.55
                let flareAngle = min(room, maxFlare) * weight
                let phiLand = edge + sign * flareAngle
                let rLand = sec.innerRadius(at:phiLand) + 0.12
                let landPt = polar(r:rLand, relDeg:phiLand)
                let tanLand = sec.innerTangent(at:phiLand, sign:sign)
                let startPt = local(reach, sign * waist)

                let dist = hypot(Double(landPt.x - startPt.x), Double(landPt.y - startPt.y))
                let c1: CGPoint
                let c2: CGPoint
                if let (s1, s2) = intersectRays(startPt, radialUnit, landPt, tanLand),
                   s1 > 0.5, s2 > 0.5, s1 < dist * 2.5, s2 < dist * 2.5 {
                    c1 = CGPoint(x:startPt.x + radialUnit.x * (s1 * 0.34), y:startPt.y + radialUnit.y * (s1 * 0.34))
                    c2 = CGPoint(x:landPt.x - tanLand.x * (s2 * 0.76), y:landPt.y - tanLand.y * (s2 * 0.76))
                } else {
                    c1 = CGPoint(x:startPt.x + radialUnit.x * (dist * 0.30), y:startPt.y + radialUnit.y * (dist * 0.30))
                    c2 = CGPoint(x:landPt.x - tanLand.x * (dist * 0.48), y:landPt.y - tanLand.y * (dist * 0.48))
                }

                let safePhi = phiLand - sign * min(1.5, flareAngle * 0.4)
                var fillet = Path()
                fillet.move(to:startPt)
                fillet.addCurve(to:landPt, control1:c1, control2:c2)
                fillet.addLine(to:polar(r:min(42.5, rLand + 3.5), relDeg:safePhi))
                fillet.addLine(to:local(min(42.5, rInRef + 3.5), 0))
                fillet.addLine(to:local(reach, 0))
                fillet.closeSubpath()
                paths.append(fillet)
            }
        }
        return paths
    }

}

private struct RefreshMark: View {
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var start = ProcessInfo.processInfo.systemUptime
    @State private var rotation = OrbitRotation()

    var body: some View {
        TimelineView(.animation(minimumInterval:1.0/30, paused:reduced)) { _ in
            let elapsed = ProcessInfo.processInfo.systemUptime - start
            accent.mask {
                OrbitLoader(degrees:rotation.degrees(at:elapsed / 1.6), stationary:reduced)
            }
        }
        .frame(width:21,height:21)
        .frame(width:28,height:28)
        .accessibilityElement(children:.ignore).accessibilityLabel("正在刷新额度")
        .help("正在刷新额度")
    }
}

struct Panel: View {
    @ObservedObject var store: Monitor
    var snapshot = false
    @State private var presentedProduct: Group?
    @State private var confirming = false
    @State private var editing = false
    @State private var drafts = ["","",""]
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduced
    private func slide(_ x: CGFloat) -> AnyTransition {
        let distance: CGFloat = reduced ? 0 : x
        return .modifier(active:PageReveal(animatableData:0,distance:distance),
                         identity:PageReveal(animatableData:1,distance:distance))
    }
    var body: some View {
        VStack(spacing:0) {
            ZStack {
                header.id(store.page).transition(slide(0))
            }.animation(Motion.fade,value:store.page)
            Divider()
            ZStack(alignment:.top) {
                if store.page == "home" {
                    dashboard.transition(slide(-8))
                } else {
                    detail.id(store.page).transition(slide(16))
                }
            }
            .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.top)
            .padding(.horizontal,16).padding(.vertical,14)
            .clipped()
            .animation(reduced ? Motion.fade : Motion.page,value:store.page)
        }
        .frame(width:386,height:522)
        .tint(accent)
    }
    private var refreshing: Bool {
        (store.panelOpen || snapshot) && store.activeBusy && (store.group != .antigravity || (store.phase == .idle && store.switching == nil) || store.phase == .verifying)
    }
    @ViewBuilder private var detail: some View {
        if store.page == "prefs" { preferences }
        else if store.page == "cli" {
            CLIUpdates(store:store)
        }
        else if store.page == "confirm" { signOutConfirmation }
        else {
            historyPage(store.page)
                .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
        }
    }
    private func tool(_ icon: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName:icon).font(.system(size:15,weight:.medium))
                .frame(width:28,height:28).contentShape(Rectangle())
        }.buttonStyle(PanelButton()).foregroundStyle(.secondary).help(help).accessibilityLabel(help)
    }
    private var header: some View {
        HStack(spacing:8) {
            if store.page == "home" {
                Image(nsImage: mark(30, template: true))
                    .renderingMode(.template)
                    .foregroundStyle(scheme == .dark ? Color.white : Color.black)
                    .frame(width: 29, height: 29)
                    .accessibilityHidden(true)
                Text("Orbit Quota").font(.system(size:18,weight:.semibold))
            } else {
                tool("chevron.left","返回") { store.page = store.page == "cli" ? "prefs":"home"; editing = false; confirming = false; store.notice = nil }
                Text(store.page == "cli" ? "CLI 更新" : store.page == "prefs" ? "设置" : store.page == "confirm" ? "重新登录" : "额度历史").font(.system(size:16,weight:.semibold))
            }
            Spacer()
            ZStack {
                if store.page == "home" && store.group == .antigravity {
                    if store.phase == .browser {
                        Button("取消等待") { store.cancelLogin() }.controlSize(.small)
                    } else {
                        Button { store.switchAccount() } label: {
                            Text("桌面端登录")
                                .font(.system(size:12,weight:.medium))
                        }.buttonStyle(.bordered).controlSize(.small)
                            .disabled(store.busy || store.accounts.isEmpty)
                            .help("切换桌面端共享登录，验证后会重新打开已运行的 Antigravity。")
                    }
                }
            }.animation(Motion.fade,value:store.group)
            if store.page == "home" {
                tool("chart.bar.xaxis","用量统计 · 请求、成本和 Token") { store.showUsage?() }
            }
            ZStack {
                if store.page == "cli" { EmptyView() }
                else if refreshing { RefreshMark().transition(.opacity) }
                else if store.activeBusy { Color.clear.frame(width:28,height:28) }
                else if store.page != "confirm" {
                    tool("arrow.clockwise","刷新全部账号 · Antigravity、ChatGPT 和 Grok") { store.refreshAll() }
                        .disabled(!store.canRefreshAll).opacity(store.canRefreshAll ? 1 : 0.4)
                }
            }.animation(Motion.feedback,value:store.activeBusy)
            if store.page == "prefs" {
                Button("CLI 更新"){ store.page="cli" }.controlSize(.small)
            } else if store.page != "cli" && store.page != "confirm" {
                tool("gearshape","设置") { store.page = "prefs" }.disabled(store.phase != .idle)
            }
        }.padding(.horizontal,16).frame(height:55)
    }
    private var signOutConfirmation: some View {
        VStack(spacing:18) {
            Spacer()
            Image(systemName:"person.crop.circle.badge.exclamationmark").font(.system(size:40)).foregroundStyle(.orange)
            Text("退出当前 CLI 账号并重新登录？").font(.headline)
            Text("只有在 Google 一直沿用原账号时才需要这一步。官方 agy 会先清除当前登录，再打开 Safari。共用登录的 T3 Code 等应用可能需要重新认证。")
            Text("如果取消后续授权，CLI 可能保持退出状态。已采集的额度历史会保留。").foregroundStyle(.secondary)
            HStack(spacing:14) {
                Button("返回") { store.page = "home" }
                Button("退出并重新登录",role:.destructive) { store.switchAccount(signOutFirst:true) }
                    .disabled(store.busy || !store.offerRelogin)
            }.controlSize(.large)
            Spacer()
        }.font(.system(size:13)).lineSpacing(3).padding(.horizontal,10)
    }
    private var productTransition: AnyTransition {
        guard !reduced else { return .opacity }
        let last = store.group == .antigravity ? min(3,store.ordered.count + 1) : 2
        return .asymmetric(
            insertion:.identity,
            removal:.modifier(active:TabRetreat(animatableData:1,lastRow:last),
                              identity:TabRetreat(animatableData:0,lastRow:last)))
    }

    private var dashboard: some View {
        VStack(spacing:8) {
            ProductTabs(selection:$store.group,snapshot:snapshot).disabled(store.phase != .idle)
            ZStack(alignment:.top) {
                EntryList(open:store.panelOpen && presentedProduct == store.group,instant:reduced || snapshot) { ready in
                    VStack(spacing:8) {
                        if store.group == .antigravity { googleCards(ready) }
                        else { subscriptions(ready) }
                    }
                }
                .id(store.group)
                .transition(productTransition)
            }
            .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.top)
            .animation(reduced ? Motion.fade : .linear(duration:Motion.retreat),value:store.group)
            .onAppear { presentedProduct = store.group }
            .task(id:store.group) {
                // Delay only the incoming wave. Reversing or leaving cancels this handoff.
                guard presentedProduct != store.group else { return }
                guard !reduced, store.panelOpen else { presentedProduct = store.group; return }
                let target = store.group
                do { try await Task.sleep(for:.seconds(Motion.retreat * 0.60)) }
                catch { return }
                if !Task.isCancelled && store.group == target { presentedProduct = target }
            }
            .onChange(of:store.panelOpen) { _, open in
                if !open { presentedProduct = store.group }
            }
        }
    }
    @ViewBuilder private func googleCards(_ ready: Bool) -> some View {
            HStack(spacing:5) {
                if store.phase == .browser {
                    Image(systemName:"safari"); Text("请在 Safari 中选择 Google 账号，授权后自动刷新")
                } else if store.phase == .signingOut { Text("正在退出当前 CLI 登录…") }
                else if let target = store.switching { Text("正在核对 T3 · " + alias(target)) }
                else if store.phase == .verifying { Text("正在核对登录邮箱…") }
                else if let warning = store.warning {
                    Image(systemName:"exclamationmark.circle.fill").foregroundStyle(.orange)
                    Text(warning).lineLimit(1).minimumScaleFactor(0.8).help(warning)
                } else if let message = store.switchMessage {
                    Image(systemName:"checkmark.circle.fill").foregroundStyle(mint)
                    Text(message)
                } else if store.accounts.isEmpty { Text("请先在设置中添加关注邮箱") }
                else if store.current == nil && !store.busy { Text("点右上角刷新，核对当前登录账号") }
                else { Text("剩余额度") }
                Spacer(minLength:0)
                if !store.busy && store.offerRelogin {
                    Button("重新登录…") { store.page = "confirm" }.buttonStyle(.link).fixedSize()
                } else if store.phase == .idle && store.switching == nil && store.current != nil && store.warning == nil {
                    Text("点卡片查看历史")
                }
            }.font(.system(size:11.5)).foregroundStyle(.secondary).frame(height:16).enter(ready,row:0)
            ForEach(Array(store.ordered.enumerated()),id:\.element) { row,email in
                ZStack(alignment:.topTrailing) {
                    Button { store.page = email } label: { card(email,ready,row+1) }
                        .buttonStyle(PanelButton(card:true)).help("查看额度历史")
                    let available = store.current == email || store.linked.contains(email)
                    if available && store.t3Email == email {
                        Label("T3 使用中",systemImage:"checkmark.circle.fill")
                            .font(.system(size:11,weight:.medium)).foregroundStyle(mint)
                            .padding(.top,12).padding(.trailing,14).allowsHitTesting(false)
                    } else if !available || Monitor.syncInstalled {
                        Button(available ? "切到 T3" : "连接账号") {
                            if available { store.useT3(email) } else { store.linkProfile(email) }
                        }.buttonStyle(.bordered).controlSize(.small)
                            .help(available ? "让 T3 Code 的新任务使用此账号，不切换桌面端" : "在 Safari 中独立授权 " + email)
                            .disabled(store.busy)
                            .padding(.top,8).padding(.trailing,12)
                    }
                }
                // The card and its independent T3 action share one transform and opacity.
                .compositingGroup()
                .enter(ready,row:row+1)
                .disabled(store.phase != .idle)
            }
            if store.accounts.count < 3 {
                Button { store.page = "prefs"; beginEdit() } label: {
                    Label("添加关注邮箱",systemImage:"plus.circle").frame(maxWidth:.infinity).frame(height:40)
                }.buttonStyle(.plain).foregroundStyle(accent).disabled(store.busy)
                    .enter(ready,row:store.accounts.count+1)
            }
    }
    private func subscriptions(_ ready: Bool) -> some View {
        let codex = store.group == .codex
        let sample = store.selectedSample
        let dual = codex && store.hasPlus
        return VStack(alignment:.leading,spacing:8) {
            HStack(spacing:5) {
                if !dual, let warning = store.activeWarning {
                    Image(systemName:"exclamationmark.circle.fill").foregroundStyle(.orange)
                    Text(warning).lineLimit(1).minimumScaleFactor(0.8).help(warning)
                } else {
                    Text("剩余额度")
                    Spacer(minLength:0)
                    if sample != nil || (dual && store.plusSample != nil) { Text("点卡片查看历史") }
                }
            }.font(.system(size:11.5)).foregroundStyle(.secondary).frame(maxWidth:.infinity,alignment:.leading).frame(height:16).enter(ready,row:0)
            subscriptionCard(sample,ready,plus:false)
            if dual {
                subscriptionCard(store.plusSample,ready,plus:true)
                VStack(spacing:8) {
                    subscriptionDetails(sample,store.codexWarning,"主账号")
                    subscriptionDetails(store.plusSample,store.plusWarning,"第二账号")
                }.padding(.horizontal,14).padding(.top,5).enter(ready,row:3)
            } else if codex {
                VStack(alignment:.leading,spacing:12) {
                    detailLine("可用额度重置次数",sample?.resetCount.map { "\($0) 次" } ?? "—")
                    detailLine("额外点数",sample?.balance ?? "—")
                    Divider()
                    Text("这里显示当前 ChatGPT 账号的 Codex 使用限额。普通聊天消息次数和 API 账户余额不包含在内。")
                        .font(.system(size:12)).foregroundStyle(.secondary).lineSpacing(3).fixedSize(horizontal:false,vertical:true)
                    if sample != nil && store.codexWarning != nil {
                        Text("保留上次记录，当前身份和额度尚未核实。").font(.caption).foregroundStyle(.orange)
                    }
                }.padding(14).enter(ready,row:2)
            } else { grokSummary.enter(ready,row:2) }
        }
    }
    private func subscriptionDetails(_ sample:Sample?,_ warning:String?,_ name:String) -> some View {
        HStack {
            Text(name).fontWeight(.medium)
            if let warning {
                Text(sample == nil ? warning : "上次记录 · " + warning)
                    .foregroundStyle(.orange).lineLimit(1).help(warning)
                Spacer(minLength:0)
            } else {
                Spacer()
                Text("可用重置 " + (sample?.resetCount.map { "\($0) 次" } ?? "—"))
                Spacer()
                Text("额外点数 " + (sample?.balance ?? "—"))
            }
        }.font(.system(size:11.5)).foregroundStyle(.secondary).monospacedDigit()
    }
    private func subscriptionCard(_ sample:Sample?, _ ready:Bool, plus:Bool) -> some View {
        let codex = store.group == .codex
        let plan = sample?.plan?.capitalized ?? ""
        let product = codex ? "ChatGPT" : "Grok"
        let tag = plan.isEmpty ? (codex ? "Codex" : "Grok Bot") :
            (plan.hasPrefix(product) ? plan : product + " " + plan)
        let warning = plus ? store.plusWarning : store.activeWarning
        let role = codex && store.hasPlus ? (plus ? "第二账号" : "主账号") : (codex ? "Codex" : "Grok Build CLI")
        return Button { if let sample { store.page = sample.email } } label: {
            accountCard(sample, title:sample.map { alias($0.displayAccount) } ?? role,
                        tag:tag, account:sample?.displayAccount ?? (plus ? "等待 Plus 授权" : codex ? "读取本机 Codex 登录" : "读取本机 Grok 登录"),
                        active:sample != nil && warning == nil, highlighted:false,
                        badge:warning != nil ? (sample == nil ? "读取失败" : "上次记录") : role,
                        ready:ready,row:plus ? 2:1)
        }.buttonStyle(PanelButton(card:true)).disabled(sample == nil)
            .help(sample == nil ? "暂无历史记录" : "查看额度历史")
            .enter(ready,row:plus ? 2:1)
    }
    private var grokSummary: some View {
        VStack(alignment:.leading,spacing:12) {
            detailLine("查询频率",store.interval == 0 ? "仅手动" : "每 \(store.interval) 分钟")
            HStack {
                Text("套餐周额度").fontWeight(.semibold)
                Spacer()
                Link("官方用量 ↗",destination:URL(string:"https://grok.com/dashboard/usage")!)
            }
            Text("使用当前 CLI 账号的周额度。共享套餐包含同一席位下 Grok、Grok Bot 和 Grok Build 的第一方用量，不计额外付费部分。")
                .foregroundStyle(.secondary).lineSpacing(2).fixedSize(horizontal:false,vertical:true)
            if store.grokWarning != nil && store.selectedSample != nil {
                Text("查询失败，上方仅显示上次记录。").foregroundStyle(.orange)
            }
        }.font(.system(size:12)).padding(.horizontal,10)
    }
    private func detailLine(_ label:String,_ value:String) -> some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(value).fontWeight(.medium).monospacedDigit()
        }.font(.system(size:12))
    }
    private func card(_ email: String, _ ready: Bool, _ row: Int) -> some View {
        let active = store.current == email
        let s = store.history[email]?.first
        let tag = active ? "桌面端" : store.failedProfiles.contains(email) ? "更新失败" : store.linked.contains(email) ? "已连接" : (s == nil ? "待连接" : "上次记录")
        return accountCard(s,title:alias(email),tag:tag,account:email,active:active,
                           highlighted:(store.t3Email ?? store.current) == email,
                           badge:nil,ready:ready,row:row)
    }
    private func accountCard(_ s:Sample?,title:String,tag:String,account:String,
                             active:Bool,highlighted:Bool,badge:String?,ready:Bool,row:Int) -> some View {
        return VStack(alignment:.leading,spacing:7) {
            HStack(spacing:6) {
                Circle().fill(active ? mint : Color.secondary.opacity(0.42)).frame(width:7,height:7)
                Text(title).font(.system(size:15,weight:.semibold)).lineLimit(1)
                Text(tag).lineLimit(1).layoutPriority(1).font(.system(size:10.5,weight:.medium)).foregroundStyle(active ? mint : Color.secondary)
                Spacer()
                if let badge {
                    Text(badge).font(.system(size:11,weight:.medium))
                        .foregroundStyle(active ? Color.secondary : Color.orange).lineLimit(1).fixedSize()
                } else { Color.clear.frame(width:92,height:1) }
            }
            HStack {
                Text(account).lineLimit(1).truncationMode(.middle)
                Spacer()
                if let s { Text(updated(s.date,at:store.now)).monospacedDigit() }
                Image(systemName:"chevron.right").font(.system(size:10))
            }.font(.system(size:11.5)).foregroundStyle(.secondary)
            meter(s?.value(store.group,.short),.short,ready,row,missing:s == nil ? "待采集" : (store.group == .grok ? "仅提供周额度" : "官方未返回"))
            meter(s?.value(store.group,.long),.long,ready,row,missing:s == nil ? "待采集" : "官方未返回")
        }.padding(.horizontal,14).frame(maxWidth:.infinity,alignment:.leading).frame(height:118)
            .background { OrbitTile(radius:14) }
            .overlay(RoundedRectangle(cornerRadius:14).stroke(highlighted ? accent.opacity(0.65) : Color.primary.opacity(0.08),lineWidth:highlighted ? 1.4 : 1))
            .contentShape(Rectangle())
    }
    private func quotaBar(_ value: Double?, _ color: Color, _ ready: Bool, _ row: Int) -> some View {
        GeometryReader { geo in
            Capsule().fill(Color.secondary.opacity(0.14))
                .overlay(alignment:.leading) {
                    if let value {
                        Capsule().fill(color)
                            .frame(width:geo.size.width * (ready ? value : 0))
                            .animation(reduced ? nil : Motion.travel,value:value)
                            .animation(ready ? Motion.fill.delay(Motion.delay(row) + 0.055) : nil,value:ready)
                    }
                }
        }
    }
    private func meter(_ item: Reading?, _ w: Window, _ ready: Bool, _ row: Int, missing:String = "暂无数据") -> some View {
        let stale = item?.expired(store.now) == true
        let value = item?.remaining ?? 0
        let color: Color = value <= 0.1 ? .red : (value <= 0.2 ? .orange : (w == .short ? accent : mint))
        return HStack(spacing:7) {
            Text(w.title).frame(width:39,alignment:.leading)
            quotaBar(stale ? nil : item?.remaining,color,ready,row).frame(height:6)
            Text(stale ? "—" : item?.percent ?? "—").font(.system(size:12,weight:.semibold,design:.rounded)).monospacedDigit().frame(width:52,alignment:.trailing)
            Text(item == nil ? missing : resets(item?.reset,at:store.now)).monospacedDigit().frame(width:118,alignment:.trailing)
                .font(.system(size:10.8)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.85)
        }.font(.system(size:12)).frame(height:18)
        .help(item?.reset.map { "重置时间 " + clock($0,"yyyy-MM-dd HH:mm:ss") } ?? "官方未返回重置时间")
    }
    private func historyPage(_ email: String) -> some View {
        let all = store.history[email] ?? []
        let days = Dictionary(grouping: all.filter { $0.date >= Calendar.current.date(byAdding:.day,value:-29,to:Calendar.current.startOfDay(for:store.now))! },
                              by: { Calendar.current.startOfDay(for:$0.date) }).values.compactMap { $0.first }.sorted { $0.date > $1.date }
        let windows: [Window] = store.group == .antigravity || days.contains { $0.value(store.group,.short) != nil } ? Window.allCases : [.long]
        return VStack(alignment:.leading,spacing:14) {
            Text((all.first?.displayAccount ?? email)).font(.headline).lineLimit(1)
            Text(store.group == .codex ? "ChatGPT · Codex" : store.group.productName).foregroundStyle(.secondary)
            Text("最近 30 天 · 每天最后一次记录的剩余额度").font(.caption).foregroundStyle(.secondary)
            HStack { Text("采集时间").frame(width:104,alignment:.leading); if windows.contains(.short) { Text("5 小时").frame(maxWidth:.infinity) }; Text("本周").frame(maxWidth:.infinity) }
                .font(.caption).foregroundStyle(.secondary)
            Divider()
            if days.isEmpty {
                Text("暂无记录").foregroundStyle(.secondary).frame(maxWidth:.infinity).padding(.top,50)
            } else {
                ScrollView {
                    EntryList(open:store.panelOpen,instant:reduced || snapshot) { ready in
                        VStack(spacing:13) {
                            ForEach(Array(days.enumerated()),id:\.element.date) { row,day in
                                HStack {
                                    Text(clock(day.date,"MM/dd HH:mm")).frame(width:104,alignment:.leading)
                                    ForEach(windows,id:\.self) { w in
                                        let r = day.value(store.group,w)
                                        VStack(spacing:5) {
                                            Text(r?.percent ?? "—").bold()
                                            quotaBar(r?.remaining,w == .short ? accent : mint,ready,row).frame(height:4)
                                        }.frame(maxWidth:.infinity)
                                    }
                                }.font(.system(size:12)).monospacedDigit().enter(ready,row:row)
                            }
                        }.padding(.trailing,5)
                    }
                }
            }
        }
    }
    private func beginEdit() {
        drafts = Array((store.accounts + ["","",""]).prefix(3))
        editing = true
        store.notice = nil
    }
    private func save() {
        let values = drafts.map { $0.trimmingCharacters(in:.whitespacesAndNewlines).lowercased() }.filter { !$0.isEmpty }
        guard !values.isEmpty, Set(values).count == values.count, values.allSatisfy({ $0.wholeMatch(of: /^[^\s@]+@[^\s@]+\.[^\s@]+$/) != nil }) else {
            store.notice = "请填写 1 至 3 个不同的有效邮箱"; return
        }
        store.accounts = values
        if !values.contains(store.current ?? "") { store.current = nil }
        editing = false; store.page = "home"; store.notice = nil
        if store.interval > 0 { store.refresh() }
    }
    private var preferences: some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Text("Antigravity 关注邮箱").bold()
                Spacer()
                if !editing {
                    Button("编辑") { beginEdit() }.disabled(store.busy)
                } else {
                    Button("取消") { editing = false; store.notice = nil }
                    Button("保存") { save() }.disabled(store.busy)
                }
            }
            if editing {
                ForEach(0..<3,id:\.self) { i in TextField("邮箱 \(i+1)",text:$drafts[i]).textFieldStyle(.roundedBorder) }
            } else {
                ForEach(store.accounts,id:\.self) { Text($0).lineLimit(1).font(.system(size:12)).foregroundStyle(.secondary) }
                if store.accounts.isEmpty { Text("点“编辑”添加邮箱。只用 ChatGPT 或 Grok 可直接返回。").foregroundStyle(.secondary) }
            }
            Divider()
            HStack {
                Text("自动查询"); Spacer()
                Picker("频率",selection:$store.interval) {
                    Text("仅手动").tag(0)
                    ForEach([15,30,60],id:\.self) { Text("每 \($0) 分钟").tag($0) }
                }.labelsHidden().frame(width:151)
            }
            HStack {
                Text("菜单栏显示"); Spacer()
                Picker("菜单栏显示",selection:$store.bar) {
                    Text("仅图标").tag(0)
                    Text("全部产品").tag(1)
                    Text("当前产品").tag(2)
                }.labelsHidden().frame(width:151)
            }
            Toggle("低额度通知 · 20%、10%、5%",isOn:Binding(get:{ store.notifications },set:{ store.request($0) })).toggleStyle(.switch).controlSize(.small)
            Text("单排显示周额度。双排上方为 5 小时，下方为本周。横线表示暂无有效额度。自动查询适用于 Antigravity、Codex 和 Grok Build CLI。")
                .font(.system(size:11.5)).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            if let notice = store.notice { Text(notice).font(.caption).foregroundStyle(.secondary) }
            Spacer(minLength:0)
            HStack {
                if confirming {
                    Text("删除本机全部历史？").font(.caption)
                    Spacer(); Button("取消") { confirming = false }
                    Button("确认清除",role:.destructive) { store.clear(); confirming = false }.disabled(store.busy || store.codexBusy || store.grokBusy)
                } else {
                    Button("清除额度历史…") { confirming = true }.disabled(store.busy)
                    Spacer()
                    Text("Orbit Quota " + (Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "")).foregroundStyle(.tertiary).font(.caption)
                }
            }.animation(Motion.fade,value:confirming)
            Divider()
            HStack(spacing:8) {
                Image(systemName: "lock.shield")
                Text("额度与历史仅保存在本机")
                Spacer()
                Button("退出 Orbit Quota") { NSApplication.shared.terminate(nil) }.buttonStyle(.plain)
            }.font(.system(size:11.5)).foregroundStyle(.secondary)
                .frame(height:22)
        }.font(.system(size:13))
    }
}
