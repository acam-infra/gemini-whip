import Foundation

/// Built-in multilingual fallback strings used when Gemini.app's native `.lproj` bundle
/// is unavailable (for example, when monitoring Gemini as a browser PWA or web tab).
public enum FallbackStrings {
    /// Exact button labels indicating Gemini is actively generating or running a task.
    public static let stopLabels: [String] = [
        // English
        "Stop", "Stop response", "Stop generating", "Stop task", "Stop replying",
        // Chinese (Simplified & Traditional)
        "停止", "停止回答", "停止回复", "停止回覆", "停止生成", "停止任务", "停止任務", "中断", "中止",
        // Japanese
        "停止", "回答を停止", "生成を停止", "タスクを停止",
        // Korean
        "중지", "대답 생성 중지", "응답 중지", "생성 중지", "태스크 중지",
        // German
        "Stopp", "Beenden", "Antwort beenden", "Generieren beenden", "Aufgabe beenden", "Anhalten",
        // French
        "Arrêter", "Arrêter la réponse", "Arrêter de générer", "Arrêter la tâche",
        // Spanish
        "Detener", "Detener respuesta", "Detener generación", "Detener tarea", "Parar",
        // Portuguese
        "Parar", "Parar resposta", "Interromper", "Interromper resposta", "Parar tarefa",
        // Italian
        "Interrompi", "Interrompi risposta", "Interrompi generazione", "Ferma",
        // Russian & Ukrainian
        "Остановить", "Остановить ответ", "Остановить генерацию", "Стоп", "Зупинити", "Зупинити відповідь",
        // Arabic
        "إيقاف", "إيقاف الرد", "إيقاف الإنشاء",
        // Dutch
        "Stoppen", "Antwoord stoppen",
        // Polish
        "Zatrzymaj", "Zatrzymaj odpowiedź",
        // Turkish
        "Durdur", "Yanıtı durdur",
        // Vietnamese
        "Dừng", "Dừng trả lời",
        // Thai
        "หยุด", "หยุดการตอบกลับ",
        // Indonesian / Malay
        "Hentikan", "Berhenti",
        // Hindi
        "रोकें", "जवाब रोकें",
        // Nordic & Czech & Hebrew
        "Avbryt", "Lopeta", "Zastavit", "עצור",
    ]

    /// Known non-generation stop buttons that should never be treated as active generation.
    public static let excludedStopLabels: [String] = [
        "Stop reading aloud", "Stop voice sample", "Stop sharing screen",
        "Stop voice input", "Stop selecting", "Stop loading",
        "停止朗读", "停止屏幕共享", "停止语音输入", "停止选择",
        "読み上げを停止", "画面共有を停止", "音声入力を停止",
        "소리 내어 읽기 중지", "화면 공유 중지", "음성 입력 중지",
    ]

    /// Fallback exact permission button labels grouped by action.
    public static func permissionLabels(for action: PermissionAction) -> [String] {
        switch action {
        case .allow:
            return [
                // English
                "Allow", "Allow once",
                // Chinese
                "允许", "允许一次", "允許", "允許一次",
                // Japanese
                "許可", "1回のみ許可", "今回のみ許可",
                // Korean
                "허용", "한 번 허용",
                // German
                "Erlauben", "Zulassen", "Nur dieses Mal erlauben",
                // French
                "Autoriser", "Autoriser une fois",
                // Spanish
                "Permitir", "Permitir una vez",
                // Portuguese
                "Permitir", "Permitir uma vez",
                // Italian
                "Consenti", "Consenti una volta",
                // Russian & Ukrainian
                "Разрешить", "Разрешить один раз", "Дозволити", "Дозволити один раз",
                // Arabic
                "السماح", "السماح مرة واحدة",
                // Dutch / Polish / Turkish / Vietnamese / Thai / Indonesian / Hindi
                "Toestaan", "Zezwól", "İzin ver", "Cho phép", "อนุญาต", "Izinkan", "अनुमति दें",
            ]
        case .allowChat:
            return [
                "Allow for this chat",
                "允许在此对话中使用", "在這個對話中允許",
                "このチャットで許可",
                "이 채팅에 허용",
                "Für diesen Chat zulassen",
                "Autoriser pour cette discussion",
                "Permitir en este chat",
                "Permitir neste chat",
                "Consenti per questa chat",
                "Разрешить для этого чата",
            ]
        case .allowAlways:
            return [
                "Always allow",
                "始终允许", "一律允許",
                "常に許可",
                "항상 허용",
                "Immer zulassen", "Immer erlauben",
                "Toujours autoriser",
                "Permitir siempre",
                "Sempre permitir",
                "Consenti sempre",
                "Всегда разрешать",
            ]
        case .deny:
            return [
                "Deny", "Don't allow", "Don’t allow",
                "拒绝", "不允许", "拒絕", "不允許",
                "拒否", "許可しない",
                "거부", "허용 안함",
                "Ablehnen", "Nicht erlauben",
                "Refuser", "Ne pas autoriser",
                "Denegar", "No permitir",
                "Recusar", "Não permitir",
                "Nega", "Non consentire",
                "Отклонить", "Запретить", "Відхилити",
                "رفض", "عدم السماح",
            ]
        }
    }

    /// Fallback shortcut accessibility-label format templates (used when Gemini.app bundle is absent).
    public static func shortcutAccessibilityTemplates(for action: PermissionAction) -> [String] {
        switch action {
        case .allow:
            return [
                "%@, keyboard shortcut Command Return",
                "%@，键盘快捷键为 Command Return",
                "%@，鍵盤快速鍵為 Command + Return 鍵",
                "%@、キーボード ショートカットは Command+Return キー",
                "%@, 키보드 단축키 Command Return",
                "%@, Tastenkombination: Befehls- + Eingabetaste",
                "%@, raccourci clavier Commande Retour",
            ]
        case .allowChat:
            return [
                "%@, keyboard shortcut Option Command Return",
                "%@，键盘快捷键为 Option Command Return",
                "%@，鍵盤快速鍵為 Option + Command + Return 鍵",
                "%@、キーボード ショートカットは Option+Command+Return キー",
                "%@, 키보드 단축키 Option Command Return",
                "%@, Tastenkombination: Wahl + Befehls- + Eingabetaste",
                "%@, raccourci clavier Option Commande Retour",
            ]
        case .allowAlways:
            return [
                "%@, keyboard shortcut Shift Command Return",
                "%@，键盘快捷键为 Shift Command Return",
                "%@，鍵盤快速鍵為 Shift + Command + Return 鍵",
                "%@、キーボード ショートカットは Shift+Command+Return キー",
                "%@, 키보드 단축키 Shift Command Return",
                "%@, Tastenkombination: Umschalttaste + Befehlstaste + Eingabetaste",
                "%@, raccourci clavier Maj Commande Retour",
            ]
        case .deny:
            return [
                "%@, keyboard shortcut Escape",
                "%@，键盘快捷键为 Escape",
                "%@，鍵盤快速鍵為 Escape 鍵",
                "%@、キーボード ショートカットは Escape キー",
                "%@, 키보드 단축키 Esc",
                "%@, Tastenkombination: Esc-Taste",
                "%@, raccourci clavier Échap",
            ]
        }
    }

    /// Fallback shortcut help-text format templates.
    public static func shortcutHelpTemplates(for action: PermissionAction) -> [String] {
        switch action {
        case .allow:
            return ["%@ (⌘ + Return)", "%@（⌘+Return キー）", "%@(⌘ + Return)", "%@ (⌘+Retour)"]
        case .allowChat:
            return ["%@ (⌥ + ⌘ + Return)", "%@（⌥+⌘+Return キー）", "%@(⌥ + ⌘ + Return)", "%@ (⌥+⌘+Retour)"]
        case .allowAlways:
            return ["%@ (⇧ + ⌘ + Return)", "%@（⇧+⌘+Return キー）", "%@(⇧ + ⌘ + Return)", "%@ (⇧+⌘+Retour)"]
        case .deny:
            return ["%@ (Esc)", "%@（Esc キー）", "%@(Esc)", "%@ (Échap)"]
        }
    }

    /// Fallback localized accessibility suffix/badge strings indicating a sidebar conversation needs attention.
    public static let sidebarNeedsAttentionLabels: [String] = [
        "Needs attention", "需要注意", "需要处理", "要注意", "주의 필요",
        "Erfordert Aufmerksamkeit", "Nécessite votre attention", "Requiere atención",
        "Requer atenção", "Richiede attenzione", "Требует внимания",
    ]

    /// Fallback localized accessibility strings indicating a sidebar conversation is actively in progress.
    public static let sidebarInProgressLabels: [String] = [
        "In progress", "进行中", "進行中", "進行中", "진행 중",
        "In Bearbeitung", "En cours", "En curso", "Em andamento", "In corso", "Выполняется",
    ]

    /// Fallback localized accessibility strings indicating a sidebar conversation is unread.
    public static let sidebarUnreadLabels: [String] = [
        "Unread", "未读", "未讀", "未読", "읽지 않음",
        "Ungelesen", "Non lu", "No leído", "Não lida", "Non letto", "Непрочитано",
    ]

    /// Fallback localized accessibility strings indicating a sidebar conversation failed.
    public static let sidebarFailedLabels: [String] = [
        "Failed", "失败", "失敗", "실패",
        "Fehlgeschlagen", "Échec", "Error", "Falhou", "Non riuscito", "Ошибка",
    ]
}
