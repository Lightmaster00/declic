import Foundation

/// Strings for the Studio editor and captions.
extension S {
    static var studio: String { tr("Studio", "Studio", "Estudio", "Studio", "スタジオ") }
    static var openStudioProject: String { tr("Open Studio Project…", "Ouvrir un projet Studio…", "Abrir proyecto de Estudio…", "Studio-Projekt öffnen …", "スタジオプロジェクトを開く…") }
    static var openStudioProjectHelp: String {
        tr("Choose a Studio project folder.", "Choisissez le dossier d'un projet Studio.", "Elige la carpeta de un proyecto de Estudio.",
           "Wähle den Ordner eines Studio-Projekts.", "スタジオプロジェクトのフォルダを選択してください。")
    }
    static var export: String { tr("Export", "Exporter", "Exportar", "Exportieren", "書き出す") }
    static var playPause: String { tr("Play / Pause", "Lecture / Pause", "Reproducir / Pausa", "Wiedergabe / Pause", "再生 / 一時停止") }
    static var addZoom: String { tr("Zoom", "Zoom", "Zoom", "Zoom", "ズーム") }
    static var addCut: String { tr("Cut", "Coupe", "Corte", "Schnitt", "カット") }
    static var speed: String { tr("Speed", "Vitesse", "Velocidad", "Geschwindigkeit", "速度") }
    static var trim: String { tr("Trim", "Rogner", "Recortar", "Trimmen", "トリム") }
    static var zooms: String { tr("Zooms", "Zooms", "Zooms", "Zooms", "ズーム") }
    static var cuts: String { tr("Cuts", "Coupes", "Cortes", "Schnitte", "カット") }
    static var zoom: String { tr("Zoom", "Zoom", "Zoom", "Zoom", "ズーム") }
    static var cutSegment: String { tr("Cut", "Coupe", "Corte", "Schnitt", "カット") }
    static var captions: String { tr("Captions", "Sous-titres", "Subtítulos", "Untertitel", "字幕") }
    static var cursor: String { tr("Cursor", "Curseur", "Cursor", "Zeiger", "カーソル") }
    static var cursorSize: String { tr("Size", "Taille", "Tamaño", "Größe", "サイズ") }
    static var smoothing: String { tr("Smoothing", "Lissage", "Suavizado", "Glättung", "スムージング") }
    static var clickEffect: String { tr("Show clicks", "Afficher les clics", "Mostrar clics", "Klicks zeigen", "クリックを表示") }
    static var zoomLevel: String { tr("Zoom level", "Grossissement", "Aumento", "Vergrößerung", "倍率") }
    static var zoomOnClicks: String { tr("Zoom on Clicks Again", "Refaire les zooms sur les clics", "Rehacer zooms en los clics", "Zooms auf Klicks neu erstellen", "クリックでズームを再生成") }
    static var zoomOnClicksHelp: String {
        tr("Replaces the zooms with automatic zooms where you clicked.", "Remplace les zooms par des zooms automatiques là où vous avez cliqué.",
           "Sustituye los zooms por zooms automáticos donde hiciste clic.", "Ersetzt die Zooms durch automatische Zooms an deinen Klicks.",
           "ズームをクリック位置の自動ズームに置き換えます。")
    }
    static var followCursor: String { tr("Follow the cursor", "Suivre le curseur", "Seguir el cursor", "Dem Zeiger folgen", "カーソルを追従") }
    static var resolution: String { tr("Resolution", "Résolution", "Resolución", "Auflösung", "解像度") }
    static var format: String { tr("Format", "Format", "Formato", "Format", "フォーマット") }
    static var language: String { tr("Language", "Langue", "Idioma", "Sprache", "言語") }
    static var generateCaptions: String { tr("Generate Captions", "Générer les sous-titres", "Generar subtítulos", "Untertitel erstellen", "字幕を生成") }
    static var regenerateCaptions: String { tr("Generate Again", "Régénérer", "Volver a generar", "Neu erstellen", "再生成") }
    static var captionsOnDevice: String {
        tr("Transcribed on your Mac: nothing is sent anywhere.", "Transcrit sur votre Mac : rien n'est envoyé.",
           "Transcrito en tu Mac: no se envía nada.", "Auf deinem Mac transkribiert: nichts wird gesendet.",
           "Mac 上で文字起こしされ、何も送信されません。")
    }
    static var showCaptions: String { tr("Show captions", "Afficher les sous-titres", "Mostrar subtítulos", "Untertitel zeigen", "字幕を表示") }
    static var bottom: String { tr("Bottom", "En bas", "Abajo", "Unten", "下") }
    static var top: String { tr("Top", "En haut", "Arriba", "Oben", "上") }
    static var textSize: String { tr("Text size", "Taille du texte", "Tamaño del texto", "Textgröße", "文字サイズ") }
    static var exportSRT: String { tr("Export Subtitles (.srt)…", "Exporter les sous-titres (.srt)…", "Exportar subtítulos (.srt)…", "Untertitel exportieren (.srt) …", "字幕を書き出す (.srt)…") }
    static var speechNotAuthorized: String {
        tr("Speech recognition isn't allowed. Turn it on in System Settings › Privacy & Security › Speech Recognition.",
           "La reconnaissance vocale n'est pas autorisée. Activez-la dans Réglages Système › Confidentialité et sécurité › Reconnaissance vocale.",
           "El reconocimiento de voz no está permitido. Actívalo en Ajustes del Sistema › Privacidad y seguridad › Reconocimiento de voz.",
           "Spracherkennung ist nicht erlaubt. Aktiviere sie in Systemeinstellungen › Datenschutz & Sicherheit › Spracherkennung.",
           "音声認識が許可されていません。システム設定 › プライバシーとセキュリティ › 音声認識 で許可してください。")
    }
    static var speechUnsupported: String {
        tr("This language can't be transcribed on this Mac. Add it in System Settings › Keyboard › Dictation, or choose another language.",
           "Cette langue ne peut pas être transcrite sur ce Mac. Ajoutez-la dans Réglages Système › Clavier › Dictée, ou choisissez une autre langue.",
           "Este idioma no se puede transcribir en este Mac. Añádelo en Ajustes del Sistema › Teclado › Dictado o elige otro idioma.",
           "Diese Sprache kann auf diesem Mac nicht transkribiert werden. Füge sie unter Systemeinstellungen › Tastatur › Diktieren hinzu oder wähle eine andere Sprache.",
           "この言語はこの Mac で文字起こしできません。システム設定 › キーボード › 音声入力 で追加するか、別の言語を選んでください。")
    }
    static var speechNoAudio: String {
        tr("This recording has no sound. Turn on the microphone in the recording options.",
           "Cet enregistrement n'a pas de son. Activez le micro dans les options d'enregistrement.",
           "Esta grabación no tiene sonido. Activa el micrófono en las opciones de grabación.",
           "Diese Aufnahme hat keinen Ton. Aktiviere das Mikrofon in den Aufnahmeoptionen.",
           "この収録には音声がありません。収録オプションでマイクをオンにしてください。")
    }
    static var speechNothingHeard: String { tr("No speech was found.", "Aucune parole n'a été trouvée.", "No se encontró voz.", "Keine Sprache gefunden.", "音声が見つかりませんでした。") }
}
