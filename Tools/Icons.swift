// Run from the project root with "swift Tools/Icons.swift" to rebuild the app icons.
import AppKit

// Hand-lettered outlines in a 512-point drawing grid. All layers share one optical center.
let balloon = "M23 230 C58 157 203 94 329 91 C428 88 491 129 491 199 C491 281 365 360 216 362 Q197 405 144 421 Q171 389 149 357 C59 348 -6 299 23 230Z"
let b = """
M11 235 C24 223 46 214 63 214 C89 213 102 241 82 266 C109 267 119 297 98 319 Q80 338 41 346 Q38 347 37 343 L11 240 Q10 237 11 235Z
M42 249 L47 271 C69 264 71 236 42 249Z M52 294 L57 314 C94 304 86 273 52 294Z
"""
let o = """
M154 189 C190 182 214 214 209 259 C206 291 181 318 151 319 C122 320 101 289 102 253 C102 221 126 195 154 189Z
M158 223 C143 225 131 242 133 261 C135 281 145 291 159 287 C176 283 184 264 182 246 C180 229 172 220 158 223Z
"""
let m = """
M305 164 Q304 160 309 158 L333 150 Q337 148 339 152 L363 208 L370 147 Q370 143 374 142 L395 135 Q399 133 400 137 L434 245 Q435 248 432 250 L412 260 Q408 262 407 258 L388 199 L386 250 Q386 253 382 254 L365 260 Q361 262 360 259 L336 214 L345 267 Q346 270 343 271 L320 279 Q316 281 315 277Z
"""
let bang = """
M438 132 Q438 127 442 127 L466 123 Q471 122 470 127 L463 205 Q463 209 459 209 L443 212 Q439 213 439 209Z
M451 223 A16.7 16.7 0 1 1 450.99 223Z
"""
let letters = [(b,11,6,0),(o,102,97,0),(o,102,200,-24),(m,305,300,0),(bang,438,424,0)]
func lettering(_ fill: String, stroke: Int, dx: Int = 0, dy: Int = 0) -> String {
    letters.map { d,origin,start,y in
        let x = Double(start) + 10 - Double(origin) * 0.899
        return #"<path transform="translate(\#(x+Double(dx)) \#(y+dy)) scale(0.899 1)" d="\#(d)" fill="\#(fill)" fill-rule="evenodd" stroke="\#(fill)" stroke-width="\#(stroke)" stroke-linejoin="round"/>"#
    }.joined()
}

var dots = ""
for row in -7...7 {
    for col in -4...4 {
        let x = 251 + Double(col) * 70 + Double(row % 2) * 35
        let y = 257 + Double(row) * 35
        let r = max(6, min(22, 34 - hypot(x-251,y-257)*0.082))
        dots += ##"<circle cx="\##(x)" cy="\##(y)" r="\##(r)" fill="#126BC9"/>"##
    }
}

let outline = #"<path transform="translate(4 9)" d="\#(balloon)" stroke="black" stroke-width="10" stroke-linejoin="round"/><path d="\#(balloon)" stroke="black" stroke-width="12" stroke-linejoin="round"/>"#
let bubble = #"<path d="\#(balloon)" fill="white"/>"#
let logo = outline + bubble + lettering("black", stroke: 15, dx: 4, dy: 6)
    + lettering("black", stroke: 13) + lettering("#FFD600", stroke: 0)

let temp = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
defer { try? FileManager.default.removeItem(at: temp) }
for name in ["AppIcon", "Plain"] {
    let folder = temp.appending(path: name + ".iconset")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    for size in [16, 32, 128, 256, 512] {
        for scale in [1, 2] {
            let pixels = size * scale
            let svg = """
            <svg xmlns="http://www.w3.org/2000/svg" width="\(pixels)" height="\(pixels)" viewBox="0 0 512 512">
            <rect width="512" height="512" fill="#008CFF"/>
            \(name == "AppIcon" ? dots : "")
            <g transform="translate(256 256) scale(\(pixels <= 64 ? 0.966 : 0.934)) translate(-253 -255)">\(logo)</g></svg>
            """
            let image = NSImage(data: Data(svg.utf8))!
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                       bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                       colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            let rect = NSRect(x: 0, y: 0, width: pixels, height: pixels)
            let radius = rect.width * 0.223
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).addClip()
            image.draw(in: rect)
            NSGraphicsContext.restoreGraphicsState()
            let file = "icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png"
            try rep.representation(using: .png, properties: [:])!.write(to: folder.appending(path: file))
        }
    }
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
    task.arguments = ["-c", "icns", folder.path, "-o", "BOOM/\(name).icns"]
    try task.run()
    task.waitUntilExit()
    guard task.terminationStatus == 0 else { exit(task.terminationStatus) }
}
