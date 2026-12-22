import SwiftUI

// The panel under the menu bar mascot: one pixel dialog box in the bubbles' style.
// Uses ObservableObject rather than @State: that is a macro now, and its plugin only ships with Xcode,
// while this app builds with the Command Line Tools alone.

/// What the panel shows. AppDelegate fills it in; the view only draws it.
final class PanelStore: ObservableObject {
    @Published var model = PanelModel()
    @Published var limits: PlanLimits?     // nil: none reported (an API key, or no reply yet)
    @Published var now = 0.0               // when the panel was last refreshed
    @Published var undo: PanelRow?         // the row just marked "Got it", while Undo is offered
    @Published var showIdle = false
    @Published var showTail = true
    var onOpen: (String) -> Void = { _ in }
    var onClear: (PanelRow) -> Void = { _ in }
    var onUndo: () -> Void = {}
    var onSettings: () -> Void = {}
    var onDismiss: () -> Void = {}
}

@available(macOS 14.0, *)
private struct PixelBox: Shape {
    var step: CGFloat = 4
    func path(in r: CGRect) -> Path { Path(pixelRect(r, step: step).cgPath) }
}

private struct PixelTail: Shape {
    let points: [(CGFloat, CGFloat)]
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.addLines(points.map { CGPoint(x: r.minX + $0.0, y: r.minY + $0.1) })
        p.closeSubpath()
        return p
    }
}

/// Pixelify Sans with its numbers in the system font (see textRuns).
private func pixel(_ s: String, _ size: CGFloat, _ color: NSColor) -> AttributedString {
    var out = AttributedString()
    for run in textRuns(s) {
        var a = AttributedString(run.text)
        a.font = Font(PixelFont.face(size, digits: run.digits))
        a.foregroundColor = Color(nsColor: color)
        out += a
    }
    return out
}

private final class Hovering: ObservableObject { @Published var on = false }

private struct Hover<Content: View>: View {
    @StateObject private var over = Hovering()
    @ViewBuilder let content: (Bool) -> Content
    var body: some View { content(over.on).onHover { over.on = $0 } }
}

@available(macOS 14.0, *)
struct PanelView: View {
    static let width: CGFloat = 340, line: CGFloat = 3, tailH: CGFloat = 12, shadow: CGFloat = 4
    /// The tail's tip, from the view's left edge: the window is placed so this is under the mascot.
    static let tipX: CGFloat = width + 2 * line - BubbleView.tailRight - 1.5
    static let totalWidth: CGFloat = width + 2 * line + shadow

    @ObservedObject var store: PanelStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var pal: Palette { scheme == .dark ? .night : .cream }
    private var ink: Color { Color(nsColor: pal.ink) }
    private var detail: Color { Color(nsColor: pal.detail) }
    private var wash: Color { ink.opacity(scheme == .dark ? 0.08 : 0.06) }

    var body: some View {
        VStack(spacing: 0) {
            if let l = store.limits { limits(l); rule }
            // The list scrolls only when it's taller than the screen; the footer always stays.
            ViewThatFits(in: .vertical) {
                groups
                ScrollView { groups }
            }
            rule
            footer
        }
        .frame(width: Self.width)
        .padding(Self.line)
        .background { box }
        .padding(.top, Self.tailH).padding([.trailing, .bottom], Self.shadow)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: store.model.jumpOrder)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: store.showIdle)
        .frame(maxHeight: .infinity, alignment: .top)
        .background { Color.clear.contentShape(Rectangle()).onTapGesture { store.onDismiss() } }   // below the box
    }

    private var box: some View {
        let shade = Color(nsColor: hex(0x140C08, 0.32)), outline = Color(nsColor: pal.outline), fill = Color(nsColor: pal.fill)
        func tail(_ points: [(CGFloat, CGFloat)], _ color: Color) -> some View {
            PixelTail(points: points).fill(color).frame(width: BubbleView.tailW, height: 15)
                .offset(x: -BubbleView.tailRight, y: -Self.tailH)
        }
        return ZStack(alignment: .topTrailing) {
            PixelBox().fill(shade).offset(x: Self.shadow, y: Self.shadow)
            if store.showTail { tail(BubbleView.tailOuter, outline) }
            PixelBox().fill(outline)
            PixelBox().fill(fill).padding(Self.line)
            if store.showTail { tail(BubbleView.tailInner, fill) }
        }
    }

    private var rule: some View { ink.opacity(0.14).frame(height: 2) }

    // MARK: Limits

    private func limits(_ l: PlanLimits) -> some View {
        HStack(alignment: .top, spacing: 18) {
            if let w = l.five { window("5-hour", w) }
            if let w = l.week { window("Weekly", w) }
        }
        .padding(.horizontal, 16).padding(.top, 13).padding(.bottom, 12)
    }

    /// A health bar: what's left is filled, in whole blocks.
    private func window(_ name: String, _ w: PlanWindow) -> some View {
        let left = w.left(now: store.now), blocks = 14
        let on = left == 0 ? 0 : max(1, Int((Double(left) / 100 * Double(blocks)).rounded()))
        let low = Color(nsColor: hex(scheme == .dark ? 0xF0705F : 0xC93A2B))
        return VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(name).foregroundStyle(ink)
                Spacer()
                Text("\(left)%").monospacedDigit().foregroundStyle(left < 15 ? low : Color(nsColor: pal.highlight))
            }.font(.system(size: 13, weight: .bold))
            HStack(spacing: 2) {
                ForEach(0..<blocks, id: \.self) { i in
                    Rectangle().fill(i < on ? (left < 15 ? low : Color(nsColor: hex(0xD97757))) : ink.opacity(0.14))
                }
            }.frame(height: 9)
            Text(w.resets <= store.now ? "left, has reset" : "left, resets \(Self.resetTime(w.resets, now: store.now))")
                .font(.system(size: 11)).foregroundStyle(detail)
        }
        .accessibilityElement(children: .combine)
    }

    /// "17:00" within a day, otherwise the weekday: "Sun".
    static func resetTime(_ at: Double, now: Double) -> String {
        let f = DateFormatter()
        if at - now < 86400 { f.setLocalizedDateFormatFromTemplate("jmm") } else { f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "EEE" }
        return f.string(from: Date(timeIntervalSince1970: at))
    }

    // MARK: Sessions

    @ViewBuilder private var groups: some View {
        let m = store.model
        VStack(spacing: 0) {
            if m.needs.isEmpty && m.done.isEmpty {
                Text(pixel("Nothing needs you", 15, pal.ink)).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16).padding(.vertical, 15)
            }
            if !m.needs.isEmpty { group(m.needs) { card($0) } }
            if !m.done.isEmpty {
                if !m.needs.isEmpty { rule }
                group(m.done) { card($0) }
            }
            if !m.running.isEmpty { rule; group(m.running) { compact($0) } }
            if !m.idle.isEmpty { rule; idle(m.idle) }
        }
    }

    private func group<V: View>(_ rows: [PanelRow], @ViewBuilder _ row: @escaping (PanelRow) -> V) -> some View {
        VStack(spacing: 2) { ForEach(rows) { row($0) } }.padding(.horizontal, 6).padding(.vertical, 7)
    }

    private func label(_ r: PanelRow, _ size: CGFloat) -> Text {
        // A renamed session leads with its name; otherwise the project takes the highlight.
        if r.name.isEmpty { return Text(pixel(r.project, size, pal.highlight)) }
        return Text(pixel(r.name, size, pal.highlight) + pixel(r.project.isEmpty ? "" : " · \(r.project)", size, pal.ink))
    }

    /// A clickable row: a wash on hover, one element for VoiceOver.
    private func clickable<V: View>(_ r: PanelRow, @ViewBuilder _ content: @escaping () -> V) -> some View {
        Hover { over in
            content()
                .background(PixelBox(step: 2).fill(over ? wash : .clear))
                .contentShape(Rectangle())
                .onTapGesture { store.onOpen(r.id) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { store.onOpen(r.id) }
    }

    private func card(_ r: PanelRow) -> some View {
        clickable(r) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    tag(r.tag)
                    Spacer()
                    if r.canClear { gotIt(r) }
                    Text(r.time).font(.system(size: 12, weight: .medium)).monospacedDigit().foregroundStyle(detail)
                }
                label(r, 15).lineLimit(1)
                Text(r.detail).font(.system(size: 13)).foregroundStyle(detail).lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
        }
    }

    private func compact(_ r: PanelRow) -> some View {
        clickable(r) {
            HStack(spacing: 8) {
                label(r, 14).lineLimit(1)
                Spacer(minLength: 8)
                Text(r.time.isEmpty ? r.detail : "\(r.detail) · \(r.time)").font(.system(size: 12)).monospacedDigit()
                    .foregroundStyle(detail).lineLimit(1).fixedSize()
            }
            .padding(.horizontal, 10).padding(.vertical, 5)
        }
    }

    private func idle(_ rows: [PanelRow]) -> some View {
        VStack(spacing: 2) {
            Hover { over in
                Button { store.showIdle.toggle() } label: {
                    HStack {
                        Text(rows.count == 1 ? "1 idle session" : "\(rows.count) idle sessions")
                        Spacer()
                        Text(store.showIdle ? "Hide" : "Show")
                    }
                    .font(.system(size: 12)).foregroundStyle(detail)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(PixelBox(step: 2).fill(over ? wash : .clear)).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            if store.showIdle { ForEach(rows) { compact($0) } }
        }
        .padding(.horizontal, 6).padding(.vertical, 5)
    }

    private func tag(_ t: PanelTag) -> some View {
        let kind: NeedKind = t == .question ? .question : t == .permission ? .permission : .done
        let words = t == .question ? "QUESTION" : t == .permission ? "NEEDS YOUR OK" : "DONE"
        let a = accent(kind)
        return Text(pixel(words, 12, a.tagInk)).kerning(0.7)
            .padding(.horizontal, 8).padding(.vertical, 2.5)
            .background(PixelBox(step: 2).fill(Color(nsColor: a.tag)))
    }

    private func gotIt(_ r: PanelRow) -> some View {
        let done = accent(.done)
        return Hover { over in
            Button { store.onClear(r) } label: {
                Text(pixel("Got it", 12, over ? done.tagInk : pal.ink))
                    .padding(.horizontal, 9).padding(.vertical, 3)
                    .background {
                        PixelBox(step: 2).fill(Color(nsColor: over ? done.tagInk : pal.outline))
                        PixelBox(step: 2).fill(Color(nsColor: over ? done.tag : pal.fill)).padding(1.5)
                    }
                    .contentShape(Rectangle())
            }.buttonStyle(.plain)
        }
    }

    private var footer: some View {
        HStack(spacing: 6) {
            if store.undo != nil {
                Text("Marked done").foregroundStyle(detail)
                Button("Undo") { store.onUndo() }.buttonStyle(.plain).fontWeight(.semibold)
                    .foregroundStyle(Color(nsColor: pal.highlight))
            } else if let l = store.limits {
                Text(limitsAge(at: l.at, now: store.now)).foregroundStyle(detail)
            }
            Spacer(minLength: 8)
            Button { store.onSettings() } label: {
                Text(pixel("Settings", 12, pal.ink)).contentShape(Rectangle())
            }.buttonStyle(.plain)
        }
        .font(.system(size: 11)).padding(.horizontal, 16).frame(height: 33)
    }
}
