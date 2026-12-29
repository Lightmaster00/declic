import Foundation

/// Strings of the editor additions and of the links that drive Declic from other apps.
extension S {
    // MARK: Editor
    static var toolPen: String { tr("Pen", "Crayon", "Lápiz", "Stift", "ペン") }
    static var toolSpotlight: String { tr("Spotlight", "Mise en lumière", "Foco", "Hervorheben", "スポットライト") }
    static var fillShapes: String { tr("Fill rectangles and ellipses", "Remplir les rectangles et les ellipses", "Rellenar rectángulos y elipses", "Rechtecke und Ellipsen füllen", "長方形と楕円を塗りつぶす") }
    static var duplicate: String { tr("Duplicate", "Dupliquer", "Duplicar", "Duplizieren", "複製") }
    static var unsavedTitle: String { tr("Save your annotations?", "Enregistrer tes annotations ?", "¿Guardar tus anotaciones?", "Anmerkungen sichern?", "注釈を保存しますか？") }
    static var unsavedDetail: String {
        tr("They have not been saved or copied, and will be lost if you close this window.",
           "Elles n'ont été ni enregistrées ni copiées : elles seront perdues si tu fermes cette fenêtre.",
           "No se han guardado ni copiado: se perderán si cierras esta ventana.",
           "Sie wurden weder gesichert noch kopiert und gehen beim Schließen verloren.",
           "保存もコピーもされていません。ウインドウを閉じると失われます。")
    }
    static var dontSave: String { tr("Don't Save", "Ne pas enregistrer", "No guardar", "Nicht sichern", "保存しない") }

    // MARK: Clipboard, folders, links
    static var annotateClipboard: String { tr("Annotate the Clipboard Image", "Annoter l'image du presse-papiers", "Anotar la imagen del portapapeles", "Bild aus der Zwischenablage kommentieren", "クリップボードの画像に注釈") }
    static var noClipboardImage: String { tr("No image in the clipboard", "Aucune image dans le presse-papiers", "No hay ninguna imagen en el portapapeles", "Kein Bild in der Zwischenablage", "クリップボードに画像がありません") }
    static var monthlyFolders: String { tr("Sort into one folder per month", "Ranger dans un dossier par mois", "Ordenar en una carpeta por mes", "In einen Ordner pro Monat sortieren", "月ごとのフォルダに整理") }
    static var linksSection: String { tr("Links for Raycast and Shortcuts", "Liens pour Raycast et Raccourcis", "Enlaces para Raycast y Atajos", "Links für Raycast und Kurzbefehle", "Raycast・ショートカット用リンク") }
    static var linksHelp: String {
        tr("Opening one of these links starts the capture, from any app that can open a link.",
           "Ouvrir un de ces liens lance la capture, depuis toute application capable d'ouvrir un lien.",
           "Abrir uno de estos enlaces inicia la captura desde cualquier app que pueda abrir enlaces.",
           "Das Öffnen eines Links startet die Aufnahme, aus jeder App, die Links öffnen kann.",
           "リンクを開ける任意のアプリからキャプチャを開始できます。")
    }
    static var copyLink: String { tr("Copy a Link", "Copier un lien", "Copiar un enlace", "Link kopieren", "リンクをコピー") }
    static func thenCopy(_ title: String) -> String { tr("\(title), then copy", "\(title), puis copier", "\(title) y copiar", "\(title), dann kopieren", "\(title)してコピー") }
}
