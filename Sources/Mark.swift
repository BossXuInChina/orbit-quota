import AppKit

// A3b is a fixed silhouette. Render the same vector for the menu, title and Finder.
let orbitSource: Data = {
    // Standalone tools (icon generation and offline checks) run at the project root.
    let folder = Bundle.main.bundleURL.pathExtension == "app"
        ? Bundle.main.resourceURL!
        : URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Resources")
    guard let image = try? Data(contentsOf: folder.appendingPathComponent("Orbit.svg")) else {
        preconditionFailure("Unable to load Orbit.svg")
    }
    return image
}()

let orbitArt = NSImage(data:orbitSource)!

func mark(_ size: CGFloat, template: Bool = false, plate: Bool = false) -> NSImage {
    let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
        var glyph = rect
        if plate {
            let tile = rect.insetBy(dx: size * 0.08, dy: size * 0.08)
            let outline = NSBezierPath(roundedRect: tile, xRadius: size * 0.19, yRadius: size * 0.19)
            NSColor.white.setFill()
            outline.fill()
            NSColor(white: 0.85, alpha: 1).setStroke()
            outline.lineWidth = size * 0.006
            outline.stroke()
            glyph = rect.insetBy(dx: size * 0.16, dy: size * 0.16)
        }
        orbitArt.draw(in: glyph, from: .zero, operation: .sourceOver, fraction: 1)
        return true
    }
    image.isTemplate = template
    return image
}

enum ProductGlyph {
    private static let chat = NSImage(contentsOfFile:"/Applications/ChatGPT.app/Contents/Resources/chatgptTemplate@2x.png")
    static func image(_ group:Group) -> NSImage {
        let img = NSImage(size:NSSize(width:18,height:18),flipped:false) { r in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.saveGState()
            defer { ctx.restoreGState() }
            NSColor.black.setFill()
            if group == .codex, let chat {
                chat.draw(in:r)
                return true
            }
            ctx.scaleBy(x:r.width/100,y:r.height/100)
            let p = NSBezierPath()
            switch group {
            case .antigravity:
                // Single-colour Antigravity silhouette at menu-bar scale.
                p.move(to:.init(x:1,y:9))
                p.curve(to:.init(x:50,y:97),controlPoint1:.init(x:24,y:35),controlPoint2:.init(x:18,y:97))
                p.curve(to:.init(x:99,y:9),controlPoint1:.init(x:82,y:97),controlPoint2:.init(x:76,y:35))
                p.curve(to:.init(x:93,y:3),controlPoint1:.init(x:102,y:5),controlPoint2:.init(x:98,y:0))
                p.curve(to:.init(x:50,y:44),controlPoint1:.init(x:73,y:11),controlPoint2:.init(x:67,y:44))
                p.curve(to:.init(x:7,y:3),controlPoint1:.init(x:33,y:44),controlPoint2:.init(x:27,y:11))
                p.curve(to:.init(x:1,y:9),controlPoint1:.init(x:2,y:0),controlPoint2:.init(x:-2,y:5))
                p.close()
                p.fill()
            case .grok:
                // Grok Bot's tilted face, with the two eyes cut out.
                p.move(to:.init(x:3,y:54))
                p.curve(to:.init(x:97,y:18),controlPoint1:.init(x:38,y:90),controlPoint2:.init(x:96,y:78))
                p.curve(to:.init(x:73,y:4),controlPoint1:.init(x:97,y:9),controlPoint2:.init(x:87,y:4))
                p.line(to:.init(x:25,y:4))
                p.curve(to:.init(x:3,y:26),controlPoint1:.init(x:9,y:4),controlPoint2:.init(x:3,y:10))
                p.close()
                for (x,y) in [(48,35),(72,47)] {
                    let eye = NSBezierPath(roundedRect:NSRect(x:-6,y:-15,width:12,height:30),xRadius:6,yRadius:6)
                    eye.transform(using:AffineTransform(rotationByDegrees:34))
                    eye.transform(using:AffineTransform(translationByX:CGFloat(x),byY:CGFloat(y)))
                    p.append(eye)
                }
                p.windingRule = .evenOdd
                p.fill()
                let edge = NSBezierPath(roundedRect:NSRect(x:4,y:4,width:92,height:92),xRadius:22,yRadius:22)
                edge.lineWidth = 7
                NSColor.black.setStroke()
                edge.stroke()
            default:
                ("GPT" as NSString).draw(at:.init(x:0,y:23),withAttributes:[.font:NSFont.boldSystemFont(ofSize:43)])
            }
            return true
        }
        img.isTemplate = true
        return img
    }
}
