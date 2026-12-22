import OdyKit
import SwiftUI

/// Whether the end of a transcript is in view. Out of view, a button over the composer goes back to it, and a reply
/// streaming in is no longer followed — whoever scrolled up is reading, as on the desktop.
enum TranscriptEnd {
    /// This close to the end still counts as there: the last line of a streaming reply grows past it by a few points
    /// between frames, and a bounce overshoots.
    static let slack: CGFloat = 80

    /// How far the end is below what is on screen: the content and the room kept under it for the composer's bar,
    /// less the bottom of the screen. Negative in a bounce past the end, or when everything fits.
    static func distance(
        contentHeight: CGFloat, offsetY: CGFloat, containerHeight: CGFloat, bottomInset: CGFloat
    ) -> CGFloat {
        contentHeight + bottomInset - (offsetY + containerHeight)
    }

    static func isAtEnd(distance: CGFloat) -> Bool { distance <= slack }

    /// Following uses a tighter tolerance than the button's visibility.
    /// Being partway up the transcript must not resume following.
    static let followTolerance: CGFloat = 2

    /// `visibleRect` is the whole screen, bars included, in content coordinates; `containerSize` is not (it is the
    /// screen less the bars' insets), so the screen is read from the former.
    static func distance(_ geometry: ScrollGeometry) -> CGFloat {
        distance(
            contentHeight: geometry.contentSize.height, offsetY: geometry.visibleRect.minY,
            containerHeight: geometry.visibleRect.height, bottomInset: geometry.contentInsets.bottom)
    }

    /// A lazy layout can shrink after estimating offscreen rows. Its previous
    /// offset is then past the new end, leaving a blank screen. The screen
    /// owner checks touch/follow intent before correcting it.
    static func isPastEnd(_ geometry: ScrollGeometry) -> Bool {
        distance(geometry) < -2
            && geometry.visibleRect.minY > 0
    }

    static func isAtEnd(_ geometry: ScrollGeometry) -> Bool { isAtEnd(distance: distance(geometry)) }

    /// Observe only content-size changes that actually leave a gap at the end.
    /// A lazy card can grow faster than SwiftUI's default size anchor adjusts.
    static func followCorrectionHeight(_ geometry: ScrollGeometry) -> CGFloat {
        distance(geometry) > followTolerance ? geometry.contentSize.height : 0
    }
}

/// The reader's intent is independent of the current viewport: a card can grow and temporarily put
/// the end off screen even though the reader hasn't scrolled away.
struct TranscriptFollow {
    private(set) var followsEnd = true
    private(set) var isUserScrolling = false
    private var isTrackingTouch = false
    private(set) var userScrollCount = 0

    var anchorsToEnd: Bool { followsEnd && !isTrackingTouch }

    mutating func resumeFollowing() {
        followsEnd = true
        isUserScrolling = false
    }

    mutating func stopFollowing() { followsEnd = false }

    /// Returns true when a user scroll finishes at the end and the position can follow that edge again.
    mutating func update(phase: ScrollPhase, distance: CGFloat) -> Bool {
        isTrackingTouch = phase == .tracking
        switch phase {
        case .interacting, .decelerating:
            if !isUserScrolling { userScrollCount += 1 }
            followsEnd = false
            isUserScrolling = true
        case .idle where isUserScrolling:
            isUserScrolling = false
            followsEnd = distance <= TranscriptEnd.followTolerance
            return followsEnd
        default:
            break
        }
        return false
    }
}

/// The way back to the end of the transcript: a round glass button, centred over the composer.
struct TranscriptEndButton: View {
    let action: () -> Void
    @State private var taps = 0

    var body: some View {
        Button {
            taps += 1
            action()
        } label: {
            Label("chat:messageList.scrollToBottom", systemImage: "arrow.down")
                .labelStyle(.iconOnly)
                .font(.body.weight(.semibold))
                .frame(width: 40, height: 40)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
        .glassEffect(.regular.interactive(), in: .circle)
        .accessibilityIdentifier("scrollToEnd")
        .actoviaFeedback(.impact(weight: .light), trigger: taps)
    }
}

extension View {
    /// Tracks whether the transcript's end is in view, and shows `TranscriptEndButton` over the bottom of the
    /// scroll view while it is not. Visibility updates are local to the control.
    func transcriptEnd(scrollToEnd: @escaping () -> Void) -> some View {
        modifier(TranscriptEndModifier(scrollToEnd: scrollToEnd))
    }
}

private struct TranscriptEndModifier: ViewModifier {
    @State private var isAtEnd = true
    let scrollToEnd: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: Bool.self, of: TranscriptEnd.isAtEnd) { _, atEnd in
                isAtEnd = atEnd
            }
            .overlay(alignment: .bottom) {
                Group {
                    if !isAtEnd {
                        TranscriptEndButton(action: scrollToEnd)
                            .padding(.bottom, 12)
                            .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.9)))
                    }
                }
                .animation(.easeOut(duration: 0.2), value: isAtEnd)
            }
    }
}
