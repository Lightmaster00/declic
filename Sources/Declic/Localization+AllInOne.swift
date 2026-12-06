import Foundation

/// Strings for the All-in-One mode and text recognition.
extension S {
    static var allInOne: String { tr("All-in-One…", "Tout-en-un…", "Todo en uno…", "All-in-One …", "オールインワン…") }
    static var captureText: String { tr("Capture Text (OCR)", "Capturer du texte (OCR)", "Capturar texto (OCR)", "Text erkennen (OCR)", "テキストを認識 (OCR)") }
    static var hintAllInOne: String {
        tr("Drag to choose an area, or pick an action below · ↩ capture · ⌘C copy · ⌘S save · Esc: cancel",
           "Glissez pour choisir une zone, ou choisissez une action ci-dessous · ↩ capturer · ⌘C copier · ⌘S enregistrer · Échap : annuler",
           "Arrastra para elegir un área o elige una acción abajo · ↩ capturar · ⌘C copiar · ⌘S guardar · Esc: cancelar",
           "Ziehen, um einen Bereich zu wählen, oder unten eine Aktion wählen · ↩ aufnehmen · ⌘C kopieren · ⌘S sichern · Esc: abbrechen",
           "ドラッグで範囲を選択、または下のアクションを選択 · ↩ キャプチャ · ⌘C コピー · ⌘S 保存 · Esc: キャンセル")
    }
    static var aioImage: String { tr("Image", "Image", "Imagen", "Bild", "画像") }
    static var aioText: String { tr("Text", "Texte", "Texto", "Text", "テキスト") }
    static var aioScroll: String { tr("Scrolling", "Défilante", "Desplazar", "Scrollen", "スクロール") }
    static var aioCapture: String { tr("Capture", "Capturer", "Capturar", "Aufnehmen", "キャプチャ") }
    static var fullScreenShort: String { tr("Full screen", "Plein écran", "Pantalla completa", "Vollbild", "画面全体") }
    static var size: String { tr("Size", "Taille", "Tamaño", "Größe", "サイズ") }
    static var customSize: String { tr("Custom Size", "Taille personnalisée", "Tamaño personalizado", "Eigene Größe", "カスタムサイズ") }
    static var customSizeHelp: String {
        tr("Width and height in pixels.", "Largeur et hauteur en pixels.", "Ancho y alto en píxeles.",
           "Breite und Höhe in Pixeln.", "幅と高さ (ピクセル)。")
    }
    static var aspectRatio: String { tr("Aspect Ratio", "Proportions", "Proporción", "Seitenverhältnis", "縦横比") }
    static var aspectFree: String { tr("Free", "Libre", "Libre", "Frei", "自由") }
    static var selfTimer: String { tr("Self-Timer", "Retardateur", "Temporizador", "Selbstauslöser", "セルフタイマー") }
    static var off: String { tr("Off", "Non", "No", "Aus", "オフ") }
    static var textCopied: String { tr("Text copied", "Texte copié", "Texto copiado", "Text kopiert", "テキストをコピーしました") }
    static var noTextFound: String { tr("No text found", "Aucun texte trouvé", "No se encontró texto", "Kein Text gefunden", "テキストが見つかりません") }
    static var textRecognitionFailed: String {
        tr("Text recognition failed", "La reconnaissance du texte a échoué", "Error al reconocer el texto",
           "Texterkennung fehlgeschlagen", "テキスト認識に失敗しました")
    }
}

/// Strings for sound, camera and Studio recordings.
extension S {
    static var microphone: String { tr("Microphone", "Micro", "Micrófono", "Mikrofon", "マイク") }
    static var systemAudio: String { tr("Record System Sound", "Enregistrer le son du Mac", "Grabar el sonido del Mac", "Systemton aufnehmen", "システムサウンドを収録") }
    static var camera: String { tr("Camera", "Caméra", "Cámara", "Kamera", "カメラ") }
    static var cameraSize: String { tr("Camera Size", "Taille de la caméra", "Tamaño de la cámara", "Kameragröße", "カメラのサイズ") }
    static var small: String { tr("Small", "Petite", "Pequeño", "Klein", "小") }
    static var medium: String { tr("Medium", "Moyenne", "Mediano", "Mittel", "中") }
    static var large: String { tr("Large", "Grande", "Grande", "Groß", "大") }
    static var studioMode: String { tr("Studio Mode (edit after recording)", "Mode Studio (montage après l'enregistrement)", "Modo Estudio (editar tras grabar)", "Studio-Modus (danach bearbeiten)", "スタジオモード (収録後に編集)") }
}

/// Strings for backgrounds (screenshots and Studio).
extension S {
    static var beautify: String { tr("Beautify", "Embellir", "Embellecer", "Verschönern", "装飾") }
    static var beautifyHelp: String {
        tr("Background, padding, rounded corners and shadow", "Arrière-plan, marges, coins arrondis et ombre",
           "Fondo, márgenes, esquinas redondeadas y sombra", "Hintergrund, Rand, abgerundete Ecken und Schatten",
           "背景、余白、角丸、影")
    }
    static var background: String { tr("Background", "Arrière-plan", "Fondo", "Hintergrund", "背景") }
    static var padding: String { tr("Padding", "Marges", "Márgenes", "Rand", "余白") }
    static var corners: String { tr("Corners", "Coins", "Esquinas", "Ecken", "角丸") }
    static var shadow: String { tr("Shadow", "Ombre", "Sombra", "Schatten", "影") }
    static var aspectAuto: String { tr("Automatic", "Automatique", "Automático", "Automatisch", "自動") }
}
