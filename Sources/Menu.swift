import AppKit

struct MenuStrip: Equatable {
    struct Column: Equatable {
        let group: Group
        let short, week: String
        var twoRows: Bool { group == .antigravity || short != "—" }
    }
    let columns: [Column]
    static let stride: CGFloat = 63
    var width:CGFloat { columns.isEmpty ? 18 : CGFloat(columns.count - 1) * Self.stride + 56 }
    var length:CGFloat { width + 10 }
    func image() -> NSImage {
        if columns.isEmpty { return mark(18,template:true) }
        let image = NSImage(size:.init(width:width,height:22),flipped:false) { _ in
            func line(_ text:String, x:CGFloat, center:CGFloat, single:Bool = false) {
                let size: CGFloat = text.count > 5 ? 8.5 : (single && text.count <= 4 ? 11.5 : 10)
                let font = NSFont.monospacedDigitSystemFont(ofSize:size,weight:.semibold)
                let attrs:[NSAttributedString.Key:Any] = [.font:font,.foregroundColor:NSColor.black]
                let s = text as NSString
                let width = s.size(withAttributes:attrs).width
                let left = single ? x + 22 : x + 56 - width
                // Align the visible digits, not the font's ascender/descender box.
                let y = center - font.ascender + font.capHeight/2
                s.draw(at:NSPoint(x:round(left*2)/2,y:round(y*2)/2),withAttributes:attrs)
            }
            for (i,c) in columns.enumerated() {
                let x = CGFloat(i) * Self.stride
                ProductGlyph.image(c.group).draw(in:NSRect(x:x,y:2,width:18,height:18))
                if c.twoRows {
                    line(c.short,x:x,center:16.5)
                    line(c.week,x:x,center:5.5)
                } else {
                    line(c.week,x:x,center:11,single:true)
                }
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}

extension Monitor {
    func menuSample(_ g:Group) -> Sample? {
        switch g {
        case .antigravity:
            guard let email = t3Email ?? current, accounts.contains(email),
                  !failedProfiles.contains(email), email == current || linked.contains(email) else { return nil }
            return history[email]?.first
        case .codex: return codexKey.flatMap { history[$0]?.first }
        case .grok: return grokKey.flatMap { history[$0]?.first }
        case .legacy: return nil
        }
    }
    var strip:MenuStrip {
        let groups:[Group] = bar == 0 ? [] : (bar == 2 ? [group] : Group.allCases)
        return MenuStrip(columns:groups.map { g in
            let sample = menuSample(g)
            @MainActor func percent(_ window:Window) -> String {
                guard !(g == .codex && codexWarning != nil), !(g == .grok && grokWarning != nil),
                      let r = sample?.value(g,window), !r.expired(now) else { return "—" }
                return r.percent
            }
            return .init(group:g,short:percent(.short),week:percent(.long))
        })
    }
    var menuDescription:String {
        var parts = ["Orbit Quota · 剩余额度"]
        let currentStrip = strip
        for g in Group.allCases {
            let s = menuSample(g)
            var detail = s?.displayAccount ?? ""
            if g == .grok {
                detail = grokWarning ?? ("Grok Build CLI · " + (s?.displayAccount ?? "等待查询"))
            }
            if g == .antigravity && phase != .idle { detail = phase == .browser ? "等待 Safari 授权" : "核对中" }
            if g == .antigravity, let warning { detail = warning }
            if g == .codex, let codexWarning { detail = codexWarning }
            if let col = currentStrip.columns.first(where:{$0.group == g}) {
                if col.twoRows { detail += " · 5h " + col.short }
                detail += " · 周 " + col.week
            }
            if let s { detail += " · " + s.date.formatted(.dateTime.month().day().hour().minute()) }
            parts.append(g.productName + "  " + detail)
        }
        return parts.joined(separator:"\n")
    }
}
