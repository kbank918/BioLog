#if !os(watchOS)
import SwiftUI

public extension View {
    /// A sideways drag reports where the finger is: 0 at the left edge, 1 at the right. An up-or-down drag
    /// stays with the page, so it still scrolls from here. `leading` is a column of names before the chart, and
    /// with `taps` a tap reports its place too.
    func onSlideAcross(inset: CGFloat = 0, leading: CGFloat = 0, taps: Bool = false, isEnabled: Bool = true,
                       _ perform: @escaping (Double) -> Void) -> some View {
        modifier(SlideAcross(inset: inset, leading: leading, taps: taps, isEnabled: isEnabled, perform: perform))
    }
}

private struct SlideAcross: ViewModifier {
    let inset: CGFloat
    let leading: CGFloat
    let taps: Bool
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
            .simultaneousGesture(SpatialTapGesture().onEnded { report($0.location.x) },
                                 including: isEnabled && taps ? .all : .subviews)
    }

    private func report(_ x: CGFloat) {
        perform(min(1, max(0, Double((x - inset - leading) / max(1, width - 2 * inset - leading)))))
    }

    private var slide: some Gesture {
        func sideways(_ drag: DragGesture.Value) -> Bool {
            abs(drag.translation.width) > abs(drag.translation.height)
        }
        return DragGesture(minimumDistance: 8)
            .updating($sliding) { drag, state, _ in if sideways(drag) { state = true } }
            .onChanged { drag in
                guard sliding || sideways(drag) else { return }
                report(drag.location.x)
            }
    }
}
#endif
