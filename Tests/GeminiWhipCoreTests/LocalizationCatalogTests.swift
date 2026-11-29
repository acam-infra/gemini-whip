import XCTest
@testable import GeminiWhipCore

final class LocalizationCatalogTests: XCTestCase {
    func testParseProcArgs2ExtractsAppleLanguagesAndEnvLang() {
        var bytes: [UInt8] = []
        var argc: Int32 = 3
        withUnsafeBytes(of: &argc) { bytes.append(contentsOf: $0) }

        // exec_path + padding NULs
        bytes.append(contentsOf: "/Applications/Gemini.app/Contents/MacOS/Gemini".utf8)
        bytes.append(contentsOf: [0, 0, 0])

        // argv[0..2]
        for arg in ["Gemini", "-AppleLanguages", "(ja, zh-Hans)"] {
            bytes.append(contentsOf: arg.utf8)
            bytes.append(0)
        }

        // envp
        for env in ["PATH=/usr/bin", "LANG=de_DE.UTF-8"] {
            bytes.append(contentsOf: env.utf8)
            bytes.append(0)
        }

        let detected = ProcessLocaleDetector.parseProcArgs2Buffer(bytes)
        XCTAssertEqual(detected, ["ja", "zh-Hans", "de_DE"])
    }

    func testRealGeminiAppBundleLocalizationsIfInstalled() throws {
        let appURL = URL(fileURLWithPath: "/Applications/Gemini.app")
        try XCTSkipUnless(
            FileManager.default.fileExists(atPath: appURL.path),
            "Skipping real bundle test because /Applications/Gemini.app is not installed"
        )

        // Test targeted locales including CJK, European, RTL (Arabic), and Catalan (non-⇧ shift shortcut).
        for (langTag, expectedLproj, sampleAllow, sampleStop) in [
            ("zh-Hans-CN", "zh_CN", "允许一次，键盘快捷键为 Command Return", "停止回答"),
            ("zh-Hant-TW", "zh_TW", "允許一次，鍵盤快速鍵為 Command + Return 鍵", "停止回覆"),
            ("ja-JP", "ja", "許可、キーボード ショートカットは Command+Return キー", "回答を停止"),
            ("ko-KR", "ko", "한 번 허용, 키보드 단축키 Command Return", "대답 생성 중지"),
            ("de-DE", "de", "Nur dieses Mal erlauben, Tastenkombination: Befehls-\u{00A0}+ Eingabetaste", "Generieren beenden"),
            ("fr-FR", "fr", "Autoriser une fois, raccourci clavier Commande Retour", "Arrêter la réponse"),
            ("ca-ES", "ca", "Permet, tecles de drecera Ordre+Retorn", "Atura la resposta"),
        ] {
            let catalog = LocalizationCatalog.load(bundleURL: appURL, preferredLanguages: [langTag])
            XCTAssertTrue(
                catalog.loadedLocales.contains(expectedLproj),
                "Expected \(expectedLproj) to be loaded for \(langTag), got \(catalog.loadedLocales)"
            )

            let matcher = ButtonMatcher(catalog: catalog)
            let allowHit = matcher.matchPermissionButton(
                ButtonDescriptor(descriptionText: sampleAllow),
                action: .allow
            )
            XCTAssertEqual(allowHit?.tier, .shortcutAnnotated, "Failed shortcut allow match for \(langTag)")

            let stopHit = matcher.matchStopButton(ButtonDescriptor(descriptionText: sampleStop))
            XCTAssertNotNil(stopHit, "Failed stop match for \(langTag)")
        }

        // Verify loading ALL 100 .lproj directories succeeds and every single locale matches its rendered allow-once shortcut & stop labels.
        let allCatalog = LocalizationCatalog.load(bundleURL: appURL, preferredLanguages: [], loadAllLocales: true)
        XCTAssertGreaterThanOrEqual(allCatalog.loadedLocales.count, 50)
        XCTAssertGreaterThan(allCatalog.permissionAccessibilityTemplates[.allow]?.count ?? 0, 30)

        let bundle = try XCTUnwrap(Bundle(url: appURL))
        let allMatcher = ButtonMatcher(catalog: allCatalog)
        for lproj in allCatalog.loadedLocales {
            let shared = LocalizationCatalog.loadStringsTable(bundle: bundle, table: "Shared", localization: lproj)
            let app = LocalizationCatalog.loadStringsTable(bundle: bundle, table: "App", localization: lproj)

            if let fmt = shared["PERMISSION_BUTTON_SHORTCUT_ALLOW_ONCE_ACCESSIBILITY_LABEL_FORMAT"],
               let title = app["ComputerUsePermissionAllowOnce"] ?? app["COMPUTER_CONTROL_ALLOW"]
            {
                let rendered = fmt.contains("%1$@")
                    ? fmt.replacingOccurrences(of: "%1$@", with: title)
                    : fmt.replacingOccurrences(of: "%@", with: title)
                let hit = allMatcher.matchPermissionButton(
                    ButtonDescriptor(descriptionText: rendered),
                    action: .allow
                )
                XCTAssertEqual(hit?.tier, .shortcutAnnotated, "Failed all-locale allow-once shortcut match for \(lproj): \(rendered)")
            }

            if let stopTitle = app["CHAT_INPUT_STOP_RESPONSE"] {
                let stopHit = allMatcher.matchStopButton(ButtonDescriptor(descriptionText: stopTitle))
                XCTAssertNotNil(stopHit, "Failed all-locale stop match for \(lproj): \(stopTitle)")
            }
        }
    }
}
