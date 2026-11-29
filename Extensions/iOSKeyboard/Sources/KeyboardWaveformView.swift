import UIKit

/// 録音中のカードに描く音量の波形（iOS-04）。本体アプリが App Group に書いた音量（0〜1）を、
/// 中央から上下に伸びる棒として右端に新しいものが来るよう並べる。音量がないときは低い棒を並べる。
final class KeyboardWaveformView: UIView {
  /// 音量（0〜1）。古い順
  var levels: [Float] = [] {
    didSet {
      guard levels != oldValue else { return }
      setNeedsDisplay()
    }
  }

  var barColor: UIColor = .white {
    didSet { setNeedsDisplay() }
  }

  private let barWidth: CGFloat = 3
  private let barSpacing: CGFloat = 3
  /// 無音でも見える棒の高さ
  private let minimumBarHeight: CGFloat = 3

  override init(frame: CGRect) {
    super.init(frame: frame)
    isOpaque = false
    backgroundColor = .clear
    contentMode = .redraw
    isAccessibilityElement = false
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func draw(_ rect: CGRect) {
    let step = barWidth + barSpacing
    let count = max(1, Int((bounds.width + barSpacing) / step))
    // 右端に新しい音量を寄せる。足りない分は左を無音で埋める
    let recent = levels.suffix(count)
    let padded = Array(repeating: Float(0), count: count - recent.count) + recent
    let totalWidth = CGFloat(count) * step - barSpacing
    let originX = (bounds.width - totalWidth) / 2
    barColor.setFill()
    for (index, level) in padded.enumerated() {
      let height = max(minimumBarHeight, CGFloat(level) * bounds.height)
      let bar = CGRect(
        x: originX + CGFloat(index) * step, y: (bounds.height - height) / 2,
        width: barWidth, height: height)
      UIBezierPath(roundedRect: bar, cornerRadius: barWidth / 2).fill()
    }
  }
}
