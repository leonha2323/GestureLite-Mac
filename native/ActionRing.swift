import AppKit
import SwiftUI

struct ActionRing: Codable {
    var enabled = true
    var slots: [String?] = ["CTRL+UP","CMD+SHIFT+4","CMD+V","CMD+SPACE","CMD+TAB","CMD+Z","CMD+C","CMD+SHIFT+Z"]
    static let directions = ["Up","Up right","Right","Down right","Down","Down left","Left","Up left"]
    mutating func rotate(right: Bool) {
        guard slots.count == 8 else { return }
        if right { let v = slots.removeLast(); slots.insert(v, at: 0) }
        else { let v = slots.removeFirst(); slots.append(v) }
    }
}

private struct Wheel: View {
    let slots: [String?]
    let selection: Int?
    var body: some View {
        ZStack {
            Circle().fill(Color(red: 0.09, green: 0.13, blue: 0.18))
            ForEach(0..<8, id: \.self) { i in
                let angle = Double(i) * Double.pi / 4
                let on = selection == i && slots[i] != nil
                Text(slots[i] ?? "—").font(.system(size: 13, weight: .semibold))
                    .minimumScaleFactor(0.7).lineLimit(2).multilineTextAlignment(.center)
                    .foregroundColor(on ? .black : .white)
                    .frame(width: 94, height: 52)
                    .background(on ? Color.mint : Color.white.opacity(0.09))
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .offset(x: CGFloat(sin(angle))*134, y: -CGFloat(cos(angle))*134)
            }
            VStack(spacing: 5) {
                Text("GestureLite").foregroundColor(.mint).bold()
                Text(selection.flatMap { slots[$0] } == nil ? "Cancel" : "Release to run")
                    .foregroundColor(.white).font(.caption)
            }.frame(width: 132,height: 132).background(Color.black.opacity(0.35)).clipShape(Circle())
        }.frame(width: 392,height: 392)
    }
}

// Coordinates here are AppKit screen points (positive Y points up).
func ringIndex(_ point: CGPoint, center: CGPoint, start: CGPoint) -> Int? {
    let dx = point.x-center.x, dy = point.y-center.y
    guard hypot(dx,dy) >= 66, hypot(point.x-start.x,point.y-start.y) >= 12 else { return nil }
    return (Int((atan2(dx,dy) * 4 / CGFloat.pi).rounded()) + 8) % 8
}

final class RingSession {
    let index: UInt32
    let slots: [String?]
    private let start = NSEvent.mouseLocation
    private let app = NSWorkspace.shared.frontmostApplication?.processIdentifier
    private var panel: NSPanel?
    private var selection: Int?
    private var center = CGPoint.zero
    init(index: UInt32, slots: [String?]) { self.index = index; self.slots = slots }
    func show() {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(start) }) else { return }
        let box = screen.visibleFrame.insetBy(dx: 196, dy: 196)
        guard box.width > 0, box.height > 0 else { return }
        center = CGPoint(x: min(max(start.x,box.minX),box.maxX),y: min(max(start.y,box.minY),box.maxY))
        let p = NSPanel(contentRect: NSRect(x:center.x-196,y:center.y-196,width:392,height:392),
                        styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        p.level = .popUpMenu
        p.isOpaque = false
        p.backgroundColor = .clear
        p.ignoresMouseEvents = true
        p.hidesOnDeactivate = false
        p.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
        selection = ringIndex(NSEvent.mouseLocation,center:center,start:start)
        p.contentView = NSHostingView(rootView: Wheel(slots:slots,selection:selection))
        panel = p
        p.orderFrontRegardless()
    }
    private var pending = false
    func move() {
        guard panel != nil, !pending else { return }
        let next = ringIndex(NSEvent.mouseLocation,center:center,start:start)
        guard next != selection else { return }
        pending = true
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.pending = false
            self.selection = ringIndex(NSEvent.mouseLocation,center:self.center,start:self.start)
            (self.panel?.contentView as? NSHostingView<Wheel>)?.rootView = Wheel(slots:self.slots,selection:self.selection)
        }
    }
    func finish() -> Int? {
        guard panel?.isVisible == true, let pid = app,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return nil }
        return ringIndex(NSEvent.mouseLocation,center:center,start:start)
    }
    func hide() { panel?.orderOut(nil); panel = nil }
}
