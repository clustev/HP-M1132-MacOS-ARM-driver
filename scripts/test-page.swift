// Build a single A4 sheet. Do not rely on the system text filter to paginate it.
import AppKit
import CoreText

let pdf = URL(fileURLWithPath: CommandLine.arguments[1]) as CFURL
var page = CGRect(x: 0, y: 0, width: 595, height: 842)
guard let context = CGContext(pdf, mediaBox: &page, nil) else { exit(1) }

func block(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ gray: CGFloat = 0) {
    context.setFillColor(gray: gray, alpha: 1)
    context.fill(CGRect(x: x, y: y, width: w, height: h))
}

func text(_ title: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat,
          _ weight: NSFont.Weight = .regular, gray: CGFloat = 0) {
    let line = NSAttributedString(string: title, attributes: [
        .font: NSFont.systemFont(ofSize: size, weight: weight),
        .foregroundColor: NSColor(white: gray, alpha: 1)])
    context.textPosition = CGPoint(x: x, y: y)
    CTLineDraw(CTLineCreateWithAttributedString(line as CFAttributedString), context)
}

context.beginPDFPage(nil)
for x: CGFloat in [36, 559] {
    for y: CGFloat in [36, 806] {
        block(x - 6, y, 12, 0.6)
        block(x, y - 6, 0.6, 12)
    }
}
text("HP LaserJet M1132", 58, 742, 28, .semibold)
text("Пробная страница", 58, 716, 15, .medium, gray: 0.35)
text("1 / 1", 509, 745, 12, .medium)
block(58, 690, 479, 1)
text("Оттенки серого", 58, 649, 14, .semibold)
for i in 0...10 {
    let x = 58 + CGFloat(i) * 44
    block(x, 584, 39, 43, 1 - CGFloat(i) / 10)
    if i == 0 { context.setStrokeColor(gray: 0.6, alpha: 1); context.stroke(CGRect(x: x, y: 584, width: 39, height: 43), width: 0.5) }
    text("\(i * 10)%", x, 568, 9)
}
text("Чёткость текста", 58, 509, 14, .semibold)
for (i, size) in [16, 12, 10, 8, 6].enumerated() {
    let y = CGFloat(470 - i * 28)
    text("\(size) пт", 58, y, 9, .medium, gray: 0.4)
    text("Аа Бб Вв Гг Дд Её Жж Яя   Aa Bb Cc Dd   0123456789", 113, y, CGFloat(size))
}
text("Тонкие линии", 58, 304, 14, .semibold)
for (i, thickness) in [0.25, 0.5, 0.75, 1.0, 1.5].enumerated() {
    let y = CGFloat(273 - i * 19)
    text("\(thickness) пт", 58, y - 3, 9, .medium, gray: 0.4)
    block(113, y, 424, CGFloat(thickness))
}
block(58, 109, 479, 0.6, 0.55)
text("HP M1132 Driver  ·  " + CommandLine.arguments[2], 58, 82, 10, .medium)
text("A4   /   1200 × 600 dpi", 429, 82, 10)
context.endPDFPage()
context.closePDF()
guard let check = CGPDFDocument(pdf), check.numberOfPages == 1 else { exit(2) }
