import SwiftUI
import UIKit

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
        }
    }

    var icon: String {
        switch self {
        case .none: return "circle"
        case .archive: return "archivebox.fill"
        case .trash: return "trash.fill"
        case .toggleRead: return "envelope.open.fill"
        case .flag: return "flag.fill"
        case .move: return "folder.fill"
        case .task: return "checklist"
        }
    }

    /// Handlinger som fjerner e-posten fra lista (raden glir ut av skjermen)
    var removesRow: Bool { self == .archive || self == .trash }
}

/// Sveip som gjør handlingen med en gang du slipper – uten knapper.
/// Et kort sveip (forbi terskelen) holder; fargen blir sterk når handlingen er «låst».
struct DirectSwipe: ViewModifier {
    let enabled: Bool
    /// Handling ved sveip mot venstre
    let left: SwipeAction
    /// Handling ved sveip mot høyre
    let right: SwipeAction
    let perform: (SwipeAction) -> Void

    @State private var offset: CGFloat = 0
    @State private var armed = false
    private let threshold: CGFloat = 60

    @ViewBuilder
    func body(content: Content) -> some View {
        if enabled {
            content
                .offset(x: offset)
                .background { indicator }
                .simultaneousGesture(drag)
        } else {
            content
        }
    }

    private func action(for dx: CGFloat) -> SwipeAction { dx < 0 ? left : right }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                let dx = value.translation.width
                // Bare vannrette sveip – loddrette er rulling
                guard abs(dx) > abs(value.translation.height) * 1.4,
                      action(for: dx) != .none else { return }
                offset = dx
                let nowArmed = abs(dx) > threshold
                if nowArmed != armed {
                    armed = nowArmed
                    if nowArmed { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
                }
            }
            .onEnded { value in
                let dx = value.translation.width
                let chosen = action(for: dx)
                let horizontal = abs(dx) > abs(value.translation.height)
                if horizontal, abs(dx) > threshold, chosen != .none {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    if chosen.removesRow {
                        withAnimation(.easeIn(duration: 0.18)) { offset = dx < 0 ? -700 : 700 }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
                            perform(chosen)
                            offset = 0
                            armed = false
                        }
                    } else {
                        withAnimation(.spring(duration: 0.25)) { offset = 0 }
                        armed = false
                        perform(chosen)
                    }
                } else {
                    withAnimation(.spring(duration: 0.25)) { offset = 0 }
                    armed = false
                }
            }
    }

    @ViewBuilder
    private var indicator: some View {
        let current = action(for: offset)
        if offset != 0, current != .none {
            ZStack(alignment: offset < 0 ? .trailing : .leading) {
                Rectangle().fill(current.color.opacity(armed ? 1 : 0.35))
                Image(systemName: current.icon)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white)
                    .scaleEffect(armed ? 1.15 : 0.9)
                    .padding(.horizontal, 22)
            }
            .padding(.horizontal, -14)
            .padding(.vertical, -10)
            .animation(.easeOut(duration: 0.12), value: armed)
        }
    }
}
