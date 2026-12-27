#if !os(watchOS)
import SwiftUI

public extension View {
    /// A sideways drag reports where the finger is: 0 at the left edge, 1 at the right. An up-or-down drag
    /// stays with the page, so it still scrolls from here.
    func onSlideAcross(inset: CGFloat = 0, isEnabled: Bool = true, _ perform: @escaping (Double) -> Void) -> some View {
        modifier(SlideAcross(inset: inset, isEnabled: isEnabled, perform: perform))
    }
}

private struct SlideAcross: ViewModifier {
    let inset: CGFloat
    let isEnabled: Bool
    let perform: (Double) -> Void
    @State private var width: CGFloat = 1
    @GestureState private var sliding = false

    func body(content: Content) -> some View {
        content
            .background(GeometryReader { geo in
                Color.clear
                    .onAppear { width = geo.size.width }
                    .onChangeCompat(of: geo.size.width) { width = $0 }
            })
            .contentShape(Rectangle())
            .simultaneousGesture(slide, including: isEnabled ? .all : .subviews)
    }

    private var slide: some Gesture {
        func sideways(_ drag: DragGesture.Value) -> Bool {
            abs(drag.translation.width) > abs(drag.translation.height)
        }
        return DragGesture(minimumDistance: 8)
            .updating($sliding) { drag, state, _ in if sideways(drag) { state = true } }
            .onChanged { drag in
                guard sliding || sideways(drag) else { return }
                perform(min(1, max(0, Double((drag.location.x - inset) / max(1, width - 2 * inset)))))
            }
    }
}
#endif
