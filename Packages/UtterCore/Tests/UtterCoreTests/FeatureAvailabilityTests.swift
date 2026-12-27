import Testing

@testable import UtterCore

struct FeatureAvailabilityTests {
  /// Phase 0 の結果を仮に置いた要件。テストごとに必要な部分だけ変える
  private static func requirements(
    transcription: Set<AppPermission> = [.speechRecognition],
    insertionRoutes: [InsertionRoute: Set<AppPermission>] = [
      .accessibility: [.accessibility], .pasteboard: [.accessibility], .keyEvents: [.accessibility],
    ],
    modifierOnlyShortcut: Set<AppPermission> = [.inputMonitoring],
    escapeCancel: Set<AppPermission> = []
  ) -> PermissionRequirements {
    PermissionRequirements(
      transcription: transcription, insertionRoutes: insertionRoutes,
      modifierOnlyShortcut: modifierOnlyShortcut, escapeCancel: escapeCancel)
  }

  private static let basicFeatures: Set<AppFeature> = [
    .recording, .insertion(.accessibility), .escapeCancel,
  ]

  private static let allGranted = PermissionSnapshot(
    Dictionary(uniqueKeysWithValues: AppPermission.allCases.map { ($0, .granted) }))

  // MARK: PERM-02

  @Test("PERM-02: Accessibility を取り消すと、それが要る経路だけが外れる")
  func accessibilityRevocationDisablesOnlyDependentRoutes() {
    let requirements = Self.requirements(insertionRoutes: [
      .accessibility: [.accessibility], .pasteboard: [], .keyEvents: [.accessibility],
    ])
    let features = Self.basicFeatures.union([.insertion(.pasteboard), .insertion(.keyEvents)])
    var current = Self.allGranted
    current.statuses[.accessibility] = .denied

    let availability = FeatureAvailability(
      features: features, permissions: current, requirements: requirements,
      previous: Self.allGranted)

    #expect(availability.permittedRoutes == [.pasteboard])
    #expect(availability.canStartRecording)
    #expect(availability.availableFeatures.contains(.escapeCancel))
    #expect(
      availability.unavailableFeatures == [
        .insertion(.accessibility): .missingPermissions([.accessibility]),
        .insertion(.keyEvents): .missingPermissions([.accessibility]),
      ])
    #expect(
      availability.notices == [
        PermissionNotice(
          permission: .accessibility,
          disabledFeatures: [.insertion(.accessibility), .insertion(.keyEvents)],
          wasRevoked: true, action: .openSystemSettings)
      ])
  }

  @Test(
    "REC-04: マイクか、使う STT が要する音声認識の権限が許可されていない間は録音を始めない",
    arguments: [
      (AppPermission.microphone, PermissionStatus.denied),
      (.microphone, .notDetermined),
      (.speechRecognition, .denied),
    ])
  func microphoneDeniedBlocksRecording(_ permission: AppPermission, _ status: PermissionStatus) {
    var current = Self.allGranted
    current.statuses[permission] = status

    let availability = FeatureAvailability(
      features: Self.basicFeatures, permissions: current, requirements: Self.requirements())

    #expect(!availability.canStartRecording)
    #expect(availability.unavailableFeatures == [.recording: .missingPermissions([permission])])
    #expect(availability.permittedRoutes == [.accessibility])
    #expect(
      availability.notices.map(\.action)
        == [status == .denied ? .openSystemSettings : .requestFromSystem])
  }

  @Test("REC-04: 音声認識の権限が要らない STT では、その権限がなくても録音を始められる")
  func speechRecognitionNotRequired() {
    let availability = FeatureAvailability(
      features: Self.basicFeatures, permissions: PermissionSnapshot([.microphone: .granted]),
      requirements: Self.requirements(transcription: [], escapeCancel: [.inputMonitoring]))

    #expect(availability.canStartRecording)
    #expect(
      Set(availability.unavailableFeatures.keys) == [.escapeCancel, .insertion(.accessibility)])
    #expect(availability.notices.map(\.permission) == [.accessibility, .inputMonitoring])
  }

  @Test("PERM-02: 取り消された権限を要する機能を使っていなければ案内しない")
  func revokedButUnused() {
    var current = Self.allGranted
    current.statuses[.inputMonitoring] = .denied

    let availability = FeatureAvailability(
      features: Self.basicFeatures, permissions: current, requirements: Self.requirements(),
      previous: Self.allGranted)

    #expect(availability.availableFeatures == Self.basicFeatures)
    #expect(availability.notices.isEmpty)
  }

  @Test("PERM-02: 要る権限が分からない経路は使わず、権限の案内も出さない")
  func unknownRouteIsUnavailable() {
    let availability = FeatureAvailability(
      features: [.insertion(.accessibility), .insertion(.pasteboard)],
      permissions: Self.allGranted,
      requirements: Self.requirements(insertionRoutes: [.accessibility: [.accessibility]]))

    #expect(availability.permittedRoutes == [.accessibility])
    #expect(availability.unavailableFeatures == [.insertion(.pasteboard): .unknownRequirements])
    #expect(availability.notices.isEmpty)
  }

  @Test("PERM-02: 前回から許可が外れた権限を取り消しとして検出する")
  func detectsRevocation() {
    let previous = PermissionSnapshot([
      .microphone: .granted, .accessibility: .granted, .inputMonitoring: .denied,
    ])
    let current = PermissionSnapshot([
      .microphone: .granted, .accessibility: .notDetermined, .speechRecognition: .denied,
      .inputMonitoring: .denied,
    ])

    #expect(current.revokedPermissions(since: previous) == [.accessibility])
    #expect(previous.revokedPermissions(since: previous).isEmpty)
  }
}
