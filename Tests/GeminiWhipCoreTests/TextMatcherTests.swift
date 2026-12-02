import XCTest
@testable import GeminiWhipCore

final class TextMatcherTests: XCTestCase {
    private let fallbackCatalog = LocalizationCatalog.load(bundleURL: nil, preferredLanguages: ["en"])

    func testTextNormalizerHandlesNBSPAndCurlyQuotes() {
        let germanNBSP = "Nur dieses Mal erlauben, Tastenkombination: Befehls-\u{00A0}+\u{00A0}Eingabetaste"
        XCTAssertEqual(
            TextNormalizer.normalize(germanNBSP),
            "nur dieses mal erlauben, tastenkombination: befehls- + eingabetaste"
        )

        XCTAssertEqual(
            TextNormalizer.normalize("  Don’t\t  allow \n "),
            "don't allow"
        )
    }

    func testFormatTemplateMatchesMultipleLanguages() throws {
        let en = try XCTUnwrap(FormatTemplate(raw: "%@, keyboard shortcut Command Return"))
        XCTAssertTrue(en.matchesNormalized(TextNormalizer.normalize("Allow, keyboard shortcut Command Return")))
        XCTAssertTrue(en.matchesNormalized(TextNormalizer.normalize("Allow once, keyboard shortcut Command Return")))
        XCTAssertFalse(en.matchesNormalized(TextNormalizer.normalize(", keyboard shortcut Command Return")))

        let zhCN = try XCTUnwrap(FormatTemplate(raw: "%@，键盘快捷键为 Command Return"))
        XCTAssertTrue(zhCN.matchesNormalized(TextNormalizer.normalize("允许一次，键盘快捷键为 Command Return")))
        XCTAssertTrue(zhCN.matchesNormalized(TextNormalizer.normalize("Allow，键盘快捷键为 Command Return")))

        let de = try XCTUnwrap(FormatTemplate(raw: "%@, Tastenkombination: Befehls-\u{00A0}+ Eingabetaste"))
        XCTAssertTrue(de.matchesNormalized(TextNormalizer.normalize("Nur dieses Mal erlauben, Tastenkombination: Befehls- + Eingabetaste")))
    }

    func testPermissionMatcherAcrossLanguagesAndTiers() {
        let matcher = ButtonMatcher(catalog: fallbackCatalog)

        // English shortcut-annotated Allow button
        let enShortcut = ButtonDescriptor(descriptionText: "Allow, keyboard shortcut Command Return")
        let enMatch = matcher.matchPermissionButton(enShortcut, action: .allow)
        XCTAssertEqual(enMatch?.tier, .shortcutAnnotated)
        XCTAssertEqual(enMatch?.action, .allow)

        // Japanese shortcut-annotated Allow button
        let jaShortcut = ButtonDescriptor(descriptionText: "許可、キーボード ショートカットは Command+Return キー")
        let jaMatch = matcher.matchPermissionButton(jaShortcut, action: .allow)
        XCTAssertEqual(jaMatch?.tier, .shortcutAnnotated)

        // Korean shortcut help-text match
        let koHelp = ButtonDescriptor(title: "한 번 허용", helpText: "한 번 허용(⌘ + Return)")
        let koMatch = matcher.matchPermissionButton(koHelp, action: .allow)
        XCTAssertEqual(koMatch?.tier, .shortcutAnnotated)

        // Standalone Allow button in French (exact tier)
        let frPlain = ButtonDescriptor(title: "Autoriser une fois")
        let frMatch = matcher.matchPermissionButton(frPlain, action: .allow)
        XCTAssertEqual(frMatch?.tier, .exactLabel)
        XCTAssertNil(matcher.matchPermissionButton(frPlain, action: .allow, strictShortcutOnly: true))

        // Settings button must NOT false-positive
        let settingsBtn = ButtonDescriptor(title: "Allow all apps")
        XCTAssertNil(matcher.matchPermissionButton(settingsBtn, action: .allow))

        // Disabled button must NOT match
        let disabledAllow = ButtonDescriptor(descriptionText: "Allow, keyboard shortcut Command Return", enabled: false)
        XCTAssertNil(matcher.matchPermissionButton(disabledAllow, action: .allow))

        // Deny action matches curly or straight apostrophe
        let denyBtn = ButtonDescriptor(title: "Don’t allow")
        XCTAssertEqual(matcher.matchPermissionButton(denyBtn, action: .deny)?.action, .deny)
    }

    func testCustomLabelsOverrideI18nMatching() {
        let matcher = ButtonMatcher(catalog: fallbackCatalog)
        let btn = ButtonDescriptor(title: "Run Tool Now")

        XCTAssertNil(matcher.matchPermissionButton(btn, action: .allow, customLabels: ["Run Tool"], containsMatch: false))
        XCTAssertNotNil(matcher.matchPermissionButton(btn, action: .allow, customLabels: ["Run Tool"], containsMatch: true))
    }

    func testStopButtonMatchingAndExclusions() {
        let matcher = ButtonMatcher(catalog: fallbackCatalog, customStopKeywords: ["abort"])

        XCTAssertNotNil(matcher.matchStopButton(ButtonDescriptor(descriptionText: "Stop response")))
        XCTAssertNotNil(matcher.matchStopButton(ButtonDescriptor(title: "停止回答")))
        XCTAssertNotNil(matcher.matchStopButton(ButtonDescriptor(title: "回答を停止")))
        XCTAssertNotNil(matcher.matchStopButton(ButtonDescriptor(title: "대답 생성 중지")))
        XCTAssertNotNil(matcher.matchStopButton(ButtonDescriptor(title: "Arrêter la réponse")))
        XCTAssertNotNil(matcher.matchStopButton(ButtonDescriptor(title: "Abort operation")))

        // Non-generation stop buttons must be excluded
        XCTAssertNil(matcher.matchStopButton(ButtonDescriptor(descriptionText: "Stop sharing screen")))
        XCTAssertNil(matcher.matchStopButton(ButtonDescriptor(descriptionText: "Stop reading aloud")))
        XCTAssertNil(matcher.matchStopButton(ButtonDescriptor(descriptionText: "Stop voice input")))
        XCTAssertNil(matcher.matchStopButton(ButtonDescriptor(descriptionText: "停止朗读")))
        XCTAssertNil(matcher.matchStopButton(ButtonDescriptor(descriptionText: "読み上げを停止")))
    }

    func testSidebarConversationStatusMatching() {
        let matcher = ButtonMatcher(catalog: fallbackCatalog)

        let zhAttention = ButtonDescriptor(
            identifier: "sidebar.conversation.c_448b36e101bb748b",
            title: "“Safierier 油猴脚本兼容性测试”，需要注意"
        )
        let zhMatch = matcher.matchSidebarConversation(zhAttention)
        XCTAssertEqual(zhMatch?.conversationID, "c_448b36e101bb748b")
        XCTAssertEqual(zhMatch?.status, .needsAttention)
        XCTAssertEqual(zhMatch?.matchesWindowTitle("Gemini - Safierier 油猴脚本兼容性测试"), true)
        XCTAssertEqual(zhMatch?.matchesWindowTitle("Gemini - 其他对话"), false)
        XCTAssertEqual(zhMatch?.matchesWindowTitle("Gemini - 其他对话 - Safierier 油猴脚本兼容性测试"), false)

        let enAttention = ButtonDescriptor(
            identifier: "sidebar.conversation.c_abc123",
            descriptionText: "Deploy pipeline, Needs attention"
        )
        XCTAssertEqual(matcher.matchSidebarConversation(enAttention)?.status, .needsAttention)

        let inProg = ButtonDescriptor(
            identifier: "sidebar.conversation.c_run1",
            title: "Deep research，进行中"
        )
        XCTAssertEqual(matcher.matchSidebarConversation(inProg)?.status, .inProgress)

        let plainHistory = ButtonDescriptor(
            identifier: "sidebar.conversation.c_plain",
            title: "Multica 项目进展评估"
        )
        XCTAssertNil(matcher.matchSidebarConversation(plainHistory))

        for title in ["Needs attention", "Deployments that need attention", "Deploy pipeline Needs attention", "“Planning， 需要注意”"] {
            XCTAssertNil(matcher.matchSidebarConversation(ButtonDescriptor(
                identifier: "sidebar.conversation.c_plain", title: title
            )), title)
        }

        // Non-sidebar buttons must not match
        let nonSidebar = ButtonDescriptor(identifier: "other.btn", title: "Needs attention")
        XCTAssertNil(matcher.matchSidebarConversation(nonSidebar))
    }
}
