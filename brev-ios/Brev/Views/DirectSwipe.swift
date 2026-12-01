import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

extension SwipeAction {
    var color: Color {
        switch self {
        case .none: return .gray
        case .archive: return Theme.archive
        case .trash: return .red
        case .toggleRead: return Theme.accent
        case .flag: return Theme.flag
        case .move: return .indigo
        case .task: return .teal
        case .snooze: return .purple
        }
    }

    var icon: String {
        switch self {
        case .none: return "circle"
        case .archive: return "archivebox.fill"
        case .trash: return "trash.fill"
        case .toggleRead: return "envelope.open.fill"
        case .flag: return "pin.fill"
        case .move: return "folder.fill"
        case .task: return "checklist"
        case .snooze: return "clock.fill"
        }
    }

    /// Handlinger som fjerner e-posten fra lista (raden glir ut av skjermen)
    var removesRow: Bool { self == .archive || self == .trash }
}

/// Sveip som gjør handlingen med en gang du slipper – uten knapper, som i Spark og Airmail.
///
/// Sveipet er en UIKit-gest som bare starter når fingeren beveger seg mest sidelengs. Går den
/// mest nedover (også på skrå), gir gesten opp med en gang og lista ruller helt som vanlig.
/// Raden følger fingeren, og slipper du raskt eller forbi terskelen, glir den ut med fart.
struct DirectSwipe: ViewModifier {
    let enabled: Bool
    /// Handling ved sveip mot venstre
    let left: SwipeAction
    /// Handling ved sveip mot høyre
    let right: SwipeAction
    var insets = EdgeInsets(top: 10, leading: 14, bottom: 10, trailing: 14)
    /// Satt når e-posten arkiveres/slettes fra leseren: raden glir ut som et sveip når lista er fremme
    var leaving: SwipeAction? = nil
    let perform: (SwipeAction) -> Void

    @State private var offset: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var armed = false
    @State private var width: CGFloat = 390
    @State private var committed = false
    /// Handlingen som vises bak raden mens den glir ut fra leseren
    @State private var forced: SwipeAction?
    @State private var removed = 0

    private var threshold: CGFloat { max(72, width * 0.22) }

    func body(content: Content) -> some View {
        rows(content)
            .task(id: leaving) { await slideOut(leaving) }
            .sensoryFeedback(.success, trigger: removed)
    }

    @ViewBuilder
    private func rows(_ content: Content) -> some View {
        if enabled {
            content
                .padding(insets)
                // Bare tett bakgrunn mens raden er dratt (ellers vises trykk-markeringen i lista)
                .background(offset == 0 ? Color.clear : Theme.background)
                .offset(x: offset)
                .background { indicator }
                .clipped()
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
                .gesture(HorizontalSwipeGesture(
                    allows: { dx in !committed && action(for: dx) != .none },
                    began: { began() },
                    changed: { dx in changed(dx) },
                    ended: { dx, vx in ended(dx, vx) }))
                .listRowInsets(EdgeInsets())
                // VoiceOver: sveipene som egne handlinger (sveip opp/ned med én finger på raden)
                .accessibilityActions {
                    if left != .none { Button(left.title) { perform(left) } }
                    if right != .none && right != left { Button(right.title) { perform(right) } }
                }
        } else {
            // Uten direkte sveip: samme utgliding når e-posten arkiveres fra leseren
            content
                .padding(insets)
                .background(offset == 0 ? Color.clear : Theme.background)
                .offset(x: offset)
                .background { indicator }
                .clipped()
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
                .listRowInsets(EdgeInsets())
        }
    }

    private func action(for dx: CGFloat) -> SwipeAction {
        if let forced { return forced }
        return dx < 0 ? left : right
    }

    /// Fra leseren: vent til lista er fremme, og la raden gli rolig ut mot venstre med fargen bak
    private func slideOut(_ kind: SwipeAction?) async {
        guard let kind else {
            if forced != nil {
                forced = nil
                withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { offset = 0; armed = false }
            }
            return
        }
        try? await Task.sleep(for: .seconds(MailStore.leaveDelay))
        guard !Task.isCancelled else { return }
        forced = kind
        if reduceMotion {
            armed = true
            return
        }
        withAnimation(.easeIn(duration: 0.12)) { offset = -min(threshold, width * 0.3); armed = true }
        try? await Task.sleep(for: .seconds(0.12))
        withAnimation(.timingCurve(0.3, 0, 0.2, 1, duration: MailStore.leaveDuration - 0.12)) {
            offset = -(width + 40)
        }
    }

    // MARK: Gest

    @State private var haptic = UIImpactFeedbackGenerator(style: .medium)

    private func began() {
        haptic.prepare()
    }

    private func changed(_ dx: CGFloat) {
        // Mot en side uten handling: gummistrikk
        var x = dx
        if action(for: dx) == .none { x = dx / 4 }
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) { offset = x }
        let nowArmed = abs(x) > threshold && action(for: x) != .none
        if nowArmed != armed {
            withAnimation(.snappy(duration: 0.18)) { armed = nowArmed }
            haptic.impactOccurred(intensity: nowArmed ? 1 : 0.5)
            haptic.prepare()
        }
    }

    private func ended(_ dx: CGFloat, _ vx: CGFloat) {
        let chosen = action(for: dx)
        // Et raskt kast i samme retning teller, selv om raden ikke er dratt langt
        let flick = abs(vx) > 700 && (vx < 0) == (dx < 0) && abs(dx) > 24
        let reversing = abs(vx) > 300 && (vx < 0) != (dx < 0)
        guard chosen != .none, (armed || flick), !reversing else {
            withAnimation(.spring(response: 0.38, dampingFraction: 0.82)) {
                offset = 0
                armed = false
            }
            return
        }
        if !armed { haptic.impactOccurred() }
        // «Reduser bevegelse»: ingen utgliding, raden settes tilbake og handlingen gjøres med en gang
        if reduceMotion {
            var t = Transaction()
            t.disablesAnimations = true
            withTransaction(t) { offset = 0; armed = false }
            perform(chosen)
            return
        }
        if chosen.removesRow {
            committed = true
            let target = (dx < 0 ? -1 : 1) * (width + 40)
            // Rolig nok til at du ser den gå (Tor 1.12.2026: «går for fort, føles som noe galt»):
            // fart fra fingeren tas med, men raden bruker alltid ca. 0,4 s ut, og lista lukker seg etterpå
            let remaining = max(abs(target - dx), 1)
            let velocity = min(abs(vx) / remaining, 2.5)
            withAnimation(.interpolatingSpring(duration: 0.42, bounce: 0, initialVelocity: velocity)) {
                offset = target
                armed = true
            } completion: {
                removed += 1
                perform(chosen)
                // Feilet handlingen og raden står igjen, kommer den tilbake
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(1.2))
                    committed = false
                    withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { offset = 0; armed = false }
                }
            }
        } else {
            withAnimation(.spring(response: 0.42, dampingFraction: 0.72)) {
                offset = 0
                armed = false
            }
            perform(chosen)
        }
    }

    // MARK: Bakgrunn

    @ViewBuilder
    private var indicator: some View {
        let current = action(for: offset)
        if offset != 0, current != .none {
            let progress = min(abs(offset) / threshold, 1)
            ZStack(alignment: offset < 0 ? .trailing : .leading) {
                Rectangle().fill(armed ? current.color : Color(.systemGray3))
                Image(systemName: current.icon)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white)
                    .scaleEffect(armed ? 1.1 : 0.6 + 0.4 * progress)
                    .opacity(Double(0.3 + 0.7 * progress))
                    // Ikonet holder seg like ved kanten av raden når den dras langt
                    .offset(x: iconShift)
                    .padding(.horizontal, 26)
            }
        }
    }

    private var iconShift: CGFloat {
        let beyond = abs(offset) - (threshold + 0)
        guard beyond > 0 else { return 0 }
        return offset < 0 ? -beyond : beyond
    }
}

/// Vannrett panorering som bestemmer seg selv, uten å stole på delegat-kall (SwiftUI kan bytte ut delegaten).
/// Etter de første 8 punktene: tydelig sidelengs → sveip; ellers gir den opp med en gang og lista ruller.
final class HorizontalPanRecognizer: UIPanGestureRecognizer {
    var allows: (CGFloat) -> Bool = { _ in true }
    private var start: CGPoint?
    private var decided = false
    private weak var linkedScroll: UIScrollView?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        start = touches.first?.location(in: view)
        decided = false
        linkScrollView()
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        if !decided, state == .possible, let start, let p = touches.first?.location(in: view) {
            let dx = p.x - start.x, dy = p.y - start.y
            // Vent til fingeren har flyttet seg litt før vi bestemmer retning
            guard hypot(dx, dy) >= 8 else { return }
            decided = true
            // Mindre enn ca. 35° fra vannrett, og det finnes en handling den veien
            guard abs(dx) > abs(dy) * 1.4, allows(dx) else {
                state = .failed
                return
            }
        }
        super.touchesMoved(touches, with: event)
    }

    override func reset() {
        super.reset()
        start = nil
        decided = false
    }

    /// Lista skal vente på at sveipet gir opp før den ruller
    private func linkScrollView() {
        guard linkedScroll == nil else { return }
        var v = view?.superview
        while let current = v {
            if let scroll = current as? UIScrollView {
                scroll.panGestureRecognizer.require(toFail: self)
                linkedScroll = scroll
                return
            }
            v = current.superview
        }
    }
}

struct HorizontalSwipeGesture: UIGestureRecognizerRepresentable {
    let allows: (CGFloat) -> Bool
    let began: () -> Void
    let changed: (CGFloat) -> Void
    let ended: (CGFloat, CGFloat) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> HorizontalPanRecognizer {
        let pan = HorizontalPanRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.allows = allows
        return pan
    }

    func updateUIGestureRecognizer(_ recognizer: HorizontalPanRecognizer, context: Context) {
        recognizer.allows = allows
    }

    func handleUIGestureRecognizerAction(_ recognizer: HorizontalPanRecognizer, context: Context) {
        let view = recognizer.view
        let tx = recognizer.translation(in: view).x
        switch recognizer.state {
        case .began:
            context.coordinator.startX = tx
            began()
            changed(0)
        case .changed:
            changed(tx - context.coordinator.startX)
        case .ended:
            ended(tx - context.coordinator.startX, recognizer.velocity(in: view).x)
        case .cancelled, .failed:
            ended(0, 0)
        default:
            break
        }
    }

    final class Coordinator {
        var startX: CGFloat = 0
    }
}
