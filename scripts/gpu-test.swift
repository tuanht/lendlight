// Shows the same three minutes on the iMac's virtual screen for every app that is compared:
// one minute still, one minute of scrolling text, one minute of full-screen video.
// Usage: gpu-test <video file>
import AppKit
import AVFoundation

let minute = 60.0
guard CommandLine.arguments.count == 2 else { print("usage: gpu-test <video file>"); exit(2) }
let video = URL(fileURLWithPath: CommandLine.arguments[1])

setvbuf(stdout, nil, _IOLBF, 0)
let app = NSApplication.shared
app.setActivationPolicy(.accessory)

let others = NSScreen.screens.filter {
    let id = $0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as! CGDirectDisplayID
    return CGDisplayIsBuiltin(id) == 0
}
guard others.count == 1, let screen = others.first else {
    print("Expected one screen besides the built-in one, found \(others.count).")
    exit(1)
}
let pixels = screen.convertRectToBacking(screen.frame).size
print("screen \(screen.localizedName): \(Int(screen.frame.width)) x \(Int(screen.frame.height)) points, "
    + "\(Int(pixels.width)) x \(Int(pixels.height)) pixels")
guard pixels == CGSize(width: 5120, height: 2880) else {
    print("Set it to 2560 x 1440 (5120 x 2880 pixels) first.")
    exit(1)
}

let size = screen.frame.size
let window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
window.level = .floating
window.ignoresMouseEvents = true
window.backgroundColor = .white
window.animationBehavior = .none
let view = NSView(frame: NSRect(origin: .zero, size: size))
view.wantsLayer = true
view.layer!.masksToBounds = true
window.contentView = view

/// The same text every time, three screens high.
func page() -> CALayer {
    let words = ["the", "picture", "tile", "window", "cable", "screen", "frame", "light", "color", "number"]
    let height = size.height * 3
    let image = NSImage(size: NSSize(width: size.width, height: height), flipped: true) { rect in
        NSColor.white.setFill()
        rect.fill()
        var next = 7
        for y in stride(from: CGFloat(0), to: height, by: 18) {
            var line = ""
            while line.count < Int(size.width / 7) {
                next = (next * 1103 + 12345) % 65536
                line += words[next % words.count] + " "
            }
            (line as NSString).draw(at: NSPoint(x: 10, y: y), withAttributes: [.font: NSFont.systemFont(ofSize: 13)])
        }
        return true
    }
    let layer = CALayer()
    layer.contents = image.layerContents(forContentsScale: 2)
    layer.contentsScale = 2
    layer.frame = NSRect(x: 0, y: 0, width: size.width, height: height)
    return layer
}

let text = page()
view.layer!.addSublayer(text)
window.orderFrontRegardless()

func phase(_ name: String) { print("phase \(name) \(Int(Date().timeIntervalSince1970))") }

phase("idle")
var player: AVPlayer?
var loop: Any?
DispatchQueue.main.asyncAfter(deadline: .now() + minute) {
    phase("scroll")
    let move = CABasicAnimation(keyPath: "position.y")
    move.fromValue = text.position.y
    move.toValue = text.position.y - 2 * size.height
    move.duration = 6
    move.autoreverses = true
    move.repeatCount = .infinity
    text.add(move, forKey: "scroll")
}
DispatchQueue.main.asyncAfter(deadline: .now() + 2 * minute) {
    phase("video")
    text.removeFromSuperlayer()
    let movie = AVPlayer(url: video)
    movie.isMuted = true
    movie.actionAtItemEnd = .none
    loop = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: nil, queue: .main) { _ in
        movie.seek(to: .zero)
    }
    let layer = AVPlayerLayer(player: movie)
    layer.frame = view.bounds
    layer.videoGravity = .resizeAspectFill
    view.layer!.addSublayer(layer)
    movie.play()
    player = movie
}
DispatchQueue.main.asyncAfter(deadline: .now() + 3 * minute) {
    phase("end")
    exit(0)
}
app.run()
