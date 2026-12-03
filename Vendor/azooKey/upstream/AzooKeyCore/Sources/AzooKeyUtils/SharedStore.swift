//
//  SharedStore.swift
//  azooKey
//
//  Created by ensan on 2020/11/20.
//  Copyright © 2020 ensan. All rights reserved.
//

import Foundation
import KeyboardViews
import SwiftUtils

public enum SharedStore {
    // utter: 本体アプリとの共有（App Group）は後の Issue で決めるため、キーボード拡張自身の領域だけを使う
    // （azooKey の App Group は utter の Entitlement にない。設定・学習を App Group に置かない。iOS-IME-04・07）
    @MainActor public static let userDefaults = UserDefaults.standard
    public static let bundleName = "DevEn3.azooKey.keyboard"
    /// utter: azooKey の App Group の代わりに使う、キーボード拡張自身の Library ディレクトリ
    public static var containerURL: URL {
        (try? FileManager.default.url(for: .libraryDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? FileManager.default.temporaryDirectory
    }

    private static var appVersionString: String? {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    }
    private static let initialAppVersionKey = "InitialAppVersion"
    private static let lastAppVersionKey = "LastAppVersion"
    private static let resolvedKeyboardSizeVerticalKey = "ResolvedKeyboardSizeVertical"
    private static let resolvedKeyboardSizeHorizontalKey = "ResolvedKeyboardSizeHorizontal"

    private static func resolvedKeyboardSizeKey(
        orientation: KeyboardOrientation
    ) -> String {
        switch orientation {
        case .vertical:
            resolvedKeyboardSizeVerticalKey
        case .horizontal:
            resolvedKeyboardSizeHorizontalKey
        }
    }

    @MainActor
    public static func resolvedKeyboardSize(
        orientation: KeyboardOrientation
    ) -> CGSize? {
        guard let value = userDefaults.dictionary(
            forKey: resolvedKeyboardSizeKey(orientation: orientation)
        ),
        let width = value["width"] as? NSNumber,
        let height = value["height"] as? NSNumber,
        width.doubleValue > 0,
        height.doubleValue > 0 else {
            return nil
        }
        return CGSize(width: width.doubleValue, height: height.doubleValue)
    }

    @MainActor
    public static func setResolvedKeyboardSize(
        _ size: CGSize,
        orientation: KeyboardOrientation
    ) {
        guard size.width > 0, size.height > 0 else {
            return
        }
        userDefaults.set(
            [
                "width": size.width,
                "height": size.height,
            ],
            forKey: resolvedKeyboardSizeKey(orientation: orientation)
        )
    }

    public static var currentAppVersion: AppVersion? {
        if let appVersionString = appVersionString {
            return AppVersion(appVersionString)
        }
        return nil
    }
    // this value will be 1.7.1 at minimum
    @MainActor public static var initialAppVersion: AppVersion? {
        if let appVersionString = userDefaults.string(forKey: initialAppVersionKey) {
            return AppVersion(appVersionString)
        }
        return nil
    }

    // this value will be 2.0.0 at minimum
    @MainActor public static var lastAppVersion: AppVersion? {
        if let appVersionString = userDefaults.string(forKey: lastAppVersionKey) {
            return AppVersion(appVersionString)
        }
        return nil
    }

    @MainActor public static func setInitialAppVersion() {
        if initialAppVersion == nil, let appVersionString = appVersionString {
            SharedStore.userDefaults.set(appVersionString, forKey: initialAppVersionKey)
        }
    }

    @MainActor public static func setLastAppVersion() {
        if let appVersionString = appVersionString {
            SharedStore.userDefaults.set(appVersionString, forKey: lastAppVersionKey)
        }
    }

    public enum ShareThisWordOptions: String, Sendable {
        case 人・動物・会社などの名前
        case 場所・建物などの名前
        case 五段活用
    }

    // utter: 単語の共有（sendSharedWord。Google フォームへ送る）は取り込まない（iOS-IME-03）
}
