import UIKit

/// The PDF version of a backup-code sheet, laid out like Android's. Dart
/// supplies translated lines.
enum BackupSheet {
  private static let page = CGRect(x: 0, y: 0, width: 595, height: 842)
  private static let margin: CGFloat = 64

  static func isCode(_ line: String) -> Bool {
    line.range(
      of: "^\\d{1,2}\\. [2-9A-HJ-NP-Z]{5}-[2-9A-HJ-NP-Z]{5}.*$", options: .regularExpression) != nil
  }

  static func pdf(_ lines: [String]) -> Data {
    let dark = UIColor(red: 11 / 255, green: 14 / 255, blue: 19 / 255, alpha: 1)
    let grey = UIColor(red: 60 / 255, green: 70 / 255, blue: 85 / 255, alpha: 1)
    return UIGraphicsPDFRenderer(bounds: page).pdfData { context in
      context.beginPage()
      var y: CGFloat = 54
      for (i, line) in lines.prefix(40).enumerated() {
        if line.isEmpty { y += 10; continue }
        let code = isCode(line)
        let font: UIFont =
          i == 0
          ? .boldSystemFont(ofSize: 20)
          : code ? .monospacedSystemFont(ofSize: 17, weight: .bold) : .systemFont(ofSize: 11)
        let text = NSAttributedString(
          string: String(line.prefix(300)),
          attributes: [.font: font, .foregroundColor: i == 0 || code ? dark : grey])
        let room = CGSize(width: page.width - 2 * margin, height: page.height)
        let height = ceil(
          text.boundingRect(with: room, options: [.usesLineFragmentOrigin], context: nil).height)
        guard y + height <= page.height - margin else { break }
        text.draw(
          with: CGRect(x: margin, y: y, width: room.width, height: height),
          options: [.usesLineFragmentOrigin], context: nil)
        y += height + (i == 0 ? 8 : code ? 7 : 4)
      }
    }
  }
}
