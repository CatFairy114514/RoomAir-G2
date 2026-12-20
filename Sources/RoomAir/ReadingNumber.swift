import SwiftUI

/// Move text in points at the final font size. Scaling each glyph by a
/// continuously changing amount fills the Core Graphics font cache when
/// several sensor values animate every five seconds.
struct ReadingNumber: View {
  let value: String
  let distance: CGFloat
  @Environment(\.airReduceMotion) private var reduce
  init(_ text: String, distance: CGFloat = 3) {
    value = text
    self.distance = distance
  }

  var body: some View {
    ZStack(alignment: .trailing) {
      Text(verbatim: value)
        .monospacedDigit()
        .id(value)
        .transition(
          reduce
            ? .identity
            : .asymmetric(
              insertion: .offset(y: distance).combined(with: .opacity),
              removal: .offset(y: -distance).combined(with: .opacity)))
    }
    .animation(reduce ? nil : .easeInOut(duration: 0.24), value: value)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(value)
  }
}
