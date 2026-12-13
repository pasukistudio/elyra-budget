// Puts headlines around raw simulator screenshots.
// usage: swift compose.swift <raw folder> <output folder> <iphone|ipad> [de|en]
import AppKit

typealias Caption = (raw: String, title: String, subtitle: String)

let german: [Caption] = [
    ("1-overview", "Dein Geld\nim Blick", "Sieh sofort, was diesen Monat noch bleibt."),
    ("3-budgets", "Budgets,\ndie helfen", "Für Wohnen, Lebensmittel, Freizeit und mehr."),
    ("7-day", "Jeder Tag\nzählt", "Kalender und Tagesbudget."),
    ("5-fixedcosts", "Fixkosten\nim Griff", "Monatlich und jährlich, mit nächstem Termin."),
    ("4-savings", "Sparziele\nerreichen", "Urlaub, Fahrrad, Notgroschen."),
    ("2-transactions", "Ausgaben\nschnell erfasst", "Übersichtlich nach Tag und Budget."),
    ("6-statistics", "Mit Pro:\nStatistiken", "Auswertungen und Monatsbericht als PDF.")
]
let english: [Caption] = [
    ("1-overview", "Your money\nat a glance", "See right away what is left this month."),
    ("3-budgets", "Budgets\nthat help", "For housing, groceries, leisure and more."),
    ("7-day", "Every day\ncounts", "Calendar and daily budget."),
    ("5-fixedcosts", "Fixed costs\nunder control", "Monthly and yearly, with the next date."),
    ("4-savings", "Reach your\nsavings goals", "Vacation, bike, rainy-day fund."),
    ("2-transactions", "Expenses\nadded fast", "Sorted by day and budget."),
    ("6-statistics", "With Pro:\nstatistics", "Insights and a monthly PDF report.")
]

let arguments = CommandLine.arguments
let source = URL(fileURLWithPath: arguments[1])
let target = URL(fileURLWithPath: arguments[2])
let isPad = arguments[3] == "ipad"
let captions = arguments.count > 4 && arguments[4] == "en" ? english : german
// Sizes App Store Connect accepts for the largest iPhone and iPad.
let size = isPad ? CGSize(width: 2064, height: 2752) : CGSize(width: 1320, height: 2868)
try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)

func color(_ hex: UInt32) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
}

/// `top` is measured from the upper edge. Returns the height used.
func draw(_ text: String, size fontSize: CGFloat, weight: NSFont.Weight, color: NSColor, top: CGFloat) -> CGFloat {
    let style = NSMutableParagraphStyle()
    style.alignment = .center
    style.lineHeightMultiple = 0.95
    let string = NSAttributedString(string: text, attributes: [
        .font: NSFont.systemFont(ofSize: fontSize, weight: weight),
        .foregroundColor: color,
        .paragraphStyle: style
    ])
    let width = size.width - 100
    let height = ceil(string.boundingRect(with: CGSize(width: width, height: 2_000), options: .usesLineFragmentOrigin).height)
    string.draw(with: CGRect(x: 50, y: size.height - top - height, width: width, height: height), options: .usesLineFragmentOrigin)
    return height
}

for (index, caption) in captions.enumerated() {
    let file = source.appendingPathComponent("\(caption.raw).png")
    guard let data = try? Data(contentsOf: file),
          var shot = NSBitmapImageRep(data: data)?.cgImage else {
        FileHandle.standardError.write("missing \(file.path)\n".data(using: .utf8)!)
        exit(1)
    }
    if isPad {
        // The simulator shows the app name and a window handle; cut both off.
        shot = shot.cropping(to: CGRect(x: 0, y: 60, width: shot.width, height: shot.height - 120))!
    }
    // No alpha channel: App Store Connect rejects it.
    let context = CGContext(
        data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
        bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
    )!
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)

    NSGradient(colors: [color(0x0F231D), color(0x1F4A39)])!
        .draw(in: CGRect(origin: .zero, size: size), angle: 90)

    var top: CGFloat = isPad ? 130 : 170
    top += draw(caption.title, size: isPad ? 130 : 128, weight: .bold, color: .white, top: top) + 36
    top += draw(caption.subtitle, size: isPad ? 54 : 50, weight: .medium, color: color(0xA9E3C1), top: top) + (isPad ? 80 : 100)

    let width = size.width * (isPad ? 0.80 : 0.84)
    let height = width * CGFloat(shot.height) / CGFloat(shot.width)
    // The lower edge may run out of the picture.
    let frame = CGRect(x: (size.width - width) / 2, y: size.height - top - height, width: width, height: height)
    let radius: CGFloat = isPad ? 44 : 96
    let border = NSBezierPath(roundedRect: frame.insetBy(dx: -14, dy: -14), xRadius: radius + 14, yRadius: radius + 14)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -20), blur: 60, color: NSColor.black.withAlphaComponent(0.45).cgColor)
    color(0x0A0A0A).setFill()
    border.fill()
    context.restoreGState()
    context.saveGState()
    NSBezierPath(roundedRect: frame, xRadius: radius, yRadius: radius).addClip()
    context.draw(shot, in: frame)
    context.restoreGState()

    let image = NSBitmapImageRep(cgImage: context.makeImage()!)
    let name = String(format: "%02d-%@.png", index + 1, String(caption.raw.dropFirst(2)))
    try image.representation(using: .png, properties: [:])!.write(to: target.appendingPathComponent(name))
    print(name)
}
