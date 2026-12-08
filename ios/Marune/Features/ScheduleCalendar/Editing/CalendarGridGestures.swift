import SwiftUI
import UIKit

/// A press on a time grid: where it is in the grid, and where it is on the screen.
struct CalendarGridTouch: Equatable {
    let local: CGPoint
    let global: CGPoint
}

/// A long press that then follows the finger. UIKit's own recognizer, so a scroll that starts before
/// the press is held long enough goes on as a scroll, and one held long enough stops the scroll. It
/// runs beside the tap of the block under it, which the editor then leaves unanswered.
struct CalendarGridPressGesture: UIGestureRecognizerRepresentable {
    var minimumDuration: TimeInterval
    var isEnabled = true
    let began: (CalendarGridTouch) -> Void
    let changed: (CalendarGridTouch) -> Void
    let ended: (_ completed: Bool) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool { !(otherGestureRecognizer is UIPanGestureRecognizer) }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let recognizer = UILongPressGestureRecognizer()
        recognizer.minimumPressDuration = minimumDuration
        recognizer.isEnabled = isEnabled
        recognizer.delegate = context.coordinator
        return recognizer
    }

    func updateUIGestureRecognizer(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        if recognizer.isEnabled != isEnabled { recognizer.isEnabled = isEnabled }
    }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        let touch = CalendarGridTouch(
            local: context.converter.localLocation,
            global: context.converter.location(in: .global)
        )
        switch recognizer.state {
        case .began: began(touch)
        case .changed: changed(touch)
        case .ended: ended(true)
        case .cancelled, .failed: ended(false)
        default: break
        }
    }
}

/// Two fingers that stretch or squeeze the hours, beside the scroll.
struct CalendarGridPinchGesture: UIGestureRecognizerRepresentable {
    let began: () -> Void
    let changed: (_ scale: CGFloat, _ center: CGPoint) -> Void
    let ended: () -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool { true }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPinchGestureRecognizer {
        let recognizer = UIPinchGestureRecognizer()
        recognizer.delegate = context.coordinator
        return recognizer
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPinchGestureRecognizer, context: Context) {
        switch recognizer.state {
        case .began: began()
        case .changed: changed(recognizer.scale, context.converter.location(in: .global))
        case .ended, .cancelled, .failed: ended()
        default: break
        }
    }
}

/// How far the hours of 일 and 주 are stretched. Both keep it, and so does the next launch.
enum CalendarGridZoom {
    static let storageKey = "scheduleCalendar.zoom"
    static let range: ClosedRange<Double> = 0.55...1.8

    static func clamped(_ value: Double) -> Double {
        min(max(value, range.lowerBound), range.upperBound)
    }
}

/// How a grid follows a finger held at its edge.
enum CalendarGridAutoScroll {
    static let sideDelay: TimeInterval = 0.55
    private static let edge: CGFloat = 56
    private static let sideEdge: CGFloat = 30
    private static let fastest: CGFloat = 9

    /// The points to scroll in one frame, faster nearer the edge, and 0 away from both edges.
    static func step(_ finger: CGFloat, from top: CGFloat, to bottom: CGFloat) -> CGFloat {
        let above = top + edge - finger
        if above > 0 { return -min(above / edge, 1) * fastest }
        let below = finger - (bottom - edge)
        return below > 0 ? min(below / edge, 1) * fastest : 0
    }

    /// Which side a finger is at: -1, 0, or 1.
    static func side(_ finger: CGFloat, from leading: CGFloat, to trailing: CGFloat) -> Int {
        if finger < leading + sideEdge { return -1 }
        return finger > trailing - sideEdge ? 1 : 0
    }
}
