import UtterCore

/// イベントタップのイベントから、修飾キー単独ショートカットの押下・解放を判定する（REC-01, REC-02, #390）。
///
/// 判定結果は Carbon のホットキーと同じ `HotKeyPhase` にし、`HotKeyEventTranslator` → `ShortcutInterpreter` に渡す。
/// 押下時に他の修飾キー（同じ種類の反対側を含む）が押されていれば、別のショートカットの途中とみなして扱わない。
/// 通常のキーは「修飾キーの押下中に押されたか」と「修飾キーを押した時点で押されていたか」だけを使う。
/// 後者のために、押されている間だけキーコードを持ち、離されたら捨てる（記録・ログには出さない）。
struct ModifierOnlyDetector: Hashable, Sendable {
  /// いつショートカットとして扱うか
  enum Firing: Hashable, Sendable {
    /// 押下で押下、解放で解放として渡す（Push-to-talk）
    case onPress
    /// 他のキー・マウス操作を挟まずに離したときだけ、押下＋解放として渡す（Toggle）。
    /// 右 Option での記号入力や Fn+F キー、⌘クリックなど、修飾キーとしての通常の使い方では反応しない
    case onCleanRelease

    init(mode: ShortcutTriggerMode) {
      self = mode == .pushToTalk ? .onPress : .onCleanRelease
    }
  }

  let key: ModifierOnlyKey
  let firing: Firing

  /// タップで受け取るイベント。押下で渡す Push-to-talk は、他のキー入力を見る必要がないため flagsChanged だけにする
  var observedEvents: Set<KeyTapEventKind> {
    firing == .onPress ? [.flagsChanged] : [.flagsChanged, .keyDown, .keyUp, .pointer]
  }
  private(set) var isDown = false
  /// 今回の押下をショートカットとして扱っているか
  private var accepted = false
  private var otherKeyDuringHold = false
  /// 今押されている通常のキー。先に通常のキーを押してから修飾キーを押した組み合わせ（← を押したまま Fn）を、
  /// 単独の押下とみなさないために持つ。Toggle（`onCleanRelease`）のときだけ届く
  private var heldKeys: Set<Int> = []
  /// 今回の押下を、通常のキーが押されていたために扱わなかったか
  private var rejectedByHeldKeys = false
  /// 今回の押下中に、通常のキーの押下・解放が届いたか
  private var keyEventDuringHold = false

  init(key: ModifierOnlyKey, firing: Firing) {
    self.key = key
    self.firing = firing
  }

  /// イベントを判定する。ショートカットとして渡すものがなければ空。
  mutating func handle(_ event: KeyTapEvent) -> [HotKeyPhase] {
    switch event.kind {
    case .keyDown:
      // 押下中の通常のキーは修飾キーとしての使用
      if isDown {
        otherKeyDuringHold = true
        keyEventDuringHold = true
      }
      heldKeys.insert(event.keyCode)
      return []
    case .pointer:
      // 押下中のクリック・スクロール（⌘クリック、⌥ドラッグ等）は修飾キーとしての使用
      if isDown { otherKeyDuringHold = true }
      return []
    case .keyUp:
      if isDown { keyEventDuringHold = true }
      heldKeys.remove(event.keyCode)
      return []
    case .flagsChanged:
      return handleFlagsChanged(event)
    }
  }

  /// タップの無効化などで押下状態が信用できなくなったときに呼ぶ。
  mutating func reset() {
    isDown = false
    accepted = false
    otherKeyDuringHold = false
    heldKeys.removeAll()
    rejectedByHeldKeys = false
    keyEventDuringHold = false
  }

  private mutating func handleFlagsChanged(_ event: KeyTapEvent) -> [HotKeyPhase] {
    guard event.keyCode == key.keyCode else {
      // 対象以外の修飾キーが押下中に変化した
      if isDown { otherKeyDuringHold = true }
      return []
    }
    let downNow = event.flags & key.downMask != 0
    if downNow, !isDown {
      isDown = true
      otherKeyDuringHold = false
      keyEventDuringHold = false
      rejectedByHeldKeys = !heldKeys.isEmpty
      accepted = !key.othersDown(flags: event.flags) && heldKeys.isEmpty
      return accepted && firing == .onPress ? [.pressed] : []
    }
    if !downNow, isDown {
      isDown = false
      defer { accepted = false }
      // 通常のキーの解放を取りこぼすと（セキュア入力の切り替わりなど）、押されたままと見なし続けてショートカットが効かなくなる。
      // 押されていたために扱わなかった押下の間に、そのキーのリピートも解放も届かなければ、取りこぼしとみなして捨てる
      if rejectedByHeldKeys, !keyEventDuringHold { heldKeys.removeAll() }
      rejectedByHeldKeys = false
      switch firing {
      case .onPress:
        return accepted ? [.released] : []
      case .onCleanRelease:
        return accepted && !otherKeyDuringHold ? [.pressed, .released] : []
      }
    }
    return []
  }
}
