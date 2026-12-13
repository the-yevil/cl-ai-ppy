import Foundation

public struct DetectedColor: Equatable, Hashable, Sendable {
    public let red: Double
    public let green: Double
    public let blue: Double
    public let alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1.0) {
        self.red = min(max(red, 0), 1)
        self.green = min(max(green, 0), 1)
        self.blue = min(max(blue, 0), 1)
        self.alpha = min(max(alpha, 0), 1)
    }

    public var hexString: String {
        let r = Int(round(red * 255))
        let g = Int(round(green * 255))
        let b = Int(round(blue * 255))
        if alpha < 0.999 {
            let a = Int(round(alpha * 255))
            return String(format: "#%02X%02X%02X%02X", r, g, b, a)
        }
        return String(format: "#%02X%02X%02X", r, g, b)
    }

    public var rgbString: String {
        let r = Int(round(red * 255))
        let g = Int(round(green * 255))
        let b = Int(round(blue * 255))
        if alpha < 0.999 {
            return String(format: "rgba(%d, %d, %d, %.2f)", r, g, b, alpha)
        }
        return "rgb(\(r), \(g), \(b))"
    }

    public var hslString: String {
        let maxC = max(red, green, blue)
        let minC = min(red, green, blue)
        let delta = maxC - minC
        let lightness = (maxC + minC) / 2.0

        var hue: Double = 0
        var saturation: Double = 0
        if delta > 0.0001 {
            saturation = lightness > 0.5
                ? delta / (2.0 - maxC - minC)
                : delta / (maxC + minC)
            if maxC == red {
                hue = ((green - blue) / delta) + (green < blue ? 6 : 0)
            } else if maxC == green {
                hue = ((blue - red) / delta) + 2
            } else {
                hue = ((red - green) / delta) + 4
            }
            hue *= 60
        }

        let h = Int(round(hue))
        let s = Int(round(saturation * 100))
        let l = Int(round(lightness * 100))
        return "hsl(\(h), \(s)%, \(l)%)"
    }

    public var swiftUIColorString: String {
        if alpha < 0.999 {
            return String(
                format: "Color(red: %.3f, green: %.3f, blue: %.3f, opacity: %.2f)",
                red, green, blue, alpha
            )
        }
        return String(format: "Color(red: %.3f, green: %.3f, blue: %.3f)", red, green, blue)
    }
}

public struct ClipboardTransformOption: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let systemImage: String
    public let output: String

    public init(id: String, title: String, systemImage: String, output: String) {
        self.id = id
        self.title = title
        self.systemImage = systemImage
        self.output = output
    }
}

public struct ClipboardPipeAnalysis: Equatable, Hashable, Sendable {
    public let badgeLabel: String?
    public let detectedColor: DetectedColor?
    public let options: [ClipboardTransformOption]

    public var hasTransforms: Bool {
        !options.isEmpty
    }
}

public enum ClipboardTransformer {
    private static let trackingParamExact: Set<String> = [
        "fbclid", "gclid", "dclid", "gbraid", "wbraid", "msclkid",
        "mc_cid", "mc_eid", "igshid", "si", "ref_src", "ref_url",
        "_hsenc", "_hsmi", "mkt_tok", "yclid", "vero_id", "oly_anon_id",
        "oly_enc_id", "s_cid", "spm"
    ]

    public static func analyze(_ text: String, timeZone: TimeZone = .current) -> ClipboardPipeAnalysis {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return ClipboardPipeAnalysis(badgeLabel: nil, detectedColor: nil, options: [])
        }

        // 1. Color (Hex or RGB/RGBA)
        if let color = parseColor(trimmed) {
            let options = [
                ClipboardTransformOption(id: "color.hex", title: "Hex  \(color.hexString)", systemImage: "number", output: color.hexString),
                ClipboardTransformOption(id: "color.rgb", title: "RGB  \(color.rgbString)", systemImage: "paintpalette", output: color.rgbString),
                ClipboardTransformOption(id: "color.hsl", title: "HSL  \(color.hslString)", systemImage: "circle.lefthalf.filled", output: color.hslString),
                ClipboardTransformOption(id: "color.swiftui", title: "SwiftUI Color", systemImage: "swift", output: color.swiftUIColorString)
            ]
            return ClipboardPipeAnalysis(badgeLabel: color.hexString, detectedColor: color, options: options)
        }

        // 2. URL
        if let urlResult = analyzeURL(trimmed) {
            return urlResult
        }

        // 3. JSON (object, array, or stringified JSON)
        if let jsonResult = analyzeJSON(trimmed) {
            return jsonResult
        }

        // 4. Timestamp or ISO-8601 Date
        if let dateResult = analyzeDateOrTimestamp(trimmed, timeZone: timeZone) {
            return dateResult
        }

        // 5. Multi-line list
        if let listResult = analyzeMultilineList(text) {
            return listResult
        }

        return ClipboardPipeAnalysis(badgeLabel: nil, detectedColor: nil, options: [])
    }

    // MARK: - Color Parsing

    public static func parseColor(_ text: String) -> DetectedColor? {
        if text.hasPrefix("#") {
            let hex = String(text.dropFirst())
            guard hex.allSatisfy(\.isHexDigit) else { return nil }
            switch hex.count {
            case 3:
                let chars = Array(hex)
                let expanded = "\(chars[0])\(chars[0])\(chars[1])\(chars[1])\(chars[2])\(chars[2])"
                return parseHex6or8(expanded)
            case 6, 8:
                return parseHex6or8(hex)
            default:
                return nil
            }
        }

        let pattern = "^rgba?\\(\\s*(\\d{1,3})\\s*,\\s*(\\d{1,3})\\s*,\\s*(\\d{1,3})(?:\\s*,\\s*([0-9]*\\.?[0-9]+))?\\s*\\)$"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let nsText = text as NSString
        guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: nsText.length)) else {
            return nil
        }

        guard let r = Double(nsText.substring(with: match.range(at: 1))),
              let g = Double(nsText.substring(with: match.range(at: 2))),
              let b = Double(nsText.substring(with: match.range(at: 3))),
              r <= 255, g <= 255, b <= 255 else {
            return nil
        }

        var alpha = 1.0
        let alphaRange = match.range(at: 4)
        if alphaRange.location != NSNotFound,
           let parsedAlpha = Double(nsText.substring(with: alphaRange)) {
            alpha = parsedAlpha
        }

        return DetectedColor(red: r / 255.0, green: g / 255.0, blue: b / 255.0, alpha: alpha)
    }

    private static func parseHex6or8(_ hex: String) -> DetectedColor? {
        guard let value = UInt64(hex, radix: 16) else { return nil }
        if hex.count == 6 {
            let r = Double((value >> 16) & 0xFF) / 255.0
            let g = Double((value >> 8) & 0xFF) / 255.0
            let b = Double(value & 0xFF) / 255.0
            return DetectedColor(red: r, green: g, blue: b, alpha: 1.0)
        } else {
            let r = Double((value >> 24) & 0xFF) / 255.0
            let g = Double((value >> 16) & 0xFF) / 255.0
            let b = Double((value >> 8) & 0xFF) / 255.0
            let a = Double(value & 0xFF) / 255.0
            return DetectedColor(red: r, green: g, blue: b, alpha: a)
        }
    }

    // MARK: - URL Analysis

    private static func analyzeURL(_ text: String) -> ClipboardPipeAnalysis? {
        guard !text.contains("\n"), !text.contains(" "),
              let components = URLComponents(string: text),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty else {
            return nil
        }

        var options: [ClipboardTransformOption] = []

        if let queryItems = components.queryItems, !queryItems.isEmpty {
            let cleanedItems = queryItems.filter { item in
                let lower = item.name.lowercased()
                return !lower.hasPrefix("utm_") && !trackingParamExact.contains(lower)
            }
            if cleanedItems.count < queryItems.count {
                var cleanComponents = components
                cleanComponents.queryItems = cleanedItems.isEmpty ? nil : cleanedItems
                if let cleanURL = cleanComponents.url?.absoluteString {
                    options.append(ClipboardTransformOption(
                        id: "url.clean",
                        title: "Strip Tracking Params",
                        systemImage: "sparkles",
                        output: cleanURL
                    ))
                }
            }

            // Extract query params as JSON
            var dict: [String: String] = [:]
            for item in queryItems {
                dict[item.name] = item.value ?? ""
            }
            if let data = try? JSONSerialization.data(withJSONObject: dict, options: [.prettyPrinted, .sortedKeys]),
               let json = String(data: data, encoding: .utf8) {
                options.append(ClipboardTransformOption(
                    id: "url.queryJson",
                    title: "Query Params → JSON",
                    systemImage: "curlybraces",
                    output: json
                ))
            }
        }

        let cleanHost = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        let trimmedPath = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let linkTitle = trimmedPath.isEmpty ? cleanHost : "\(cleanHost)/\(trimmedPath)"
        options.append(ClipboardTransformOption(
            id: "url.markdown",
            title: "Copy as Markdown Link",
            systemImage: "link",
            output: "[\(linkTitle)](\(text))"
        ))

        return ClipboardPipeAnalysis(badgeLabel: "URL", detectedColor: nil, options: options)
    }

    // MARK: - JSON Analysis

    private static func analyzeJSON(_ text: String) -> ClipboardPipeAnalysis? {
        guard let data = text.data(using: .utf8) else { return nil }

        // Check for stringified JSON (e.g. "{\"a\":1}")
        if text.hasPrefix("\""), text.hasSuffix("\"") {
            if let unescapedString = try? JSONDecoder().decode(String.self, from: data),
               let innerData = unescapedString.data(using: .utf8),
               let innerObj = try? JSONSerialization.jsonObject(with: innerData),
               JSONSerialization.isValidJSONObject(innerObj),
               let prettyData = try? JSONSerialization.data(withJSONObject: innerObj, options: [.prettyPrinted, .sortedKeys]),
               let pretty = String(data: prettyData, encoding: .utf8) {
                var options = [
                    ClipboardTransformOption(
                        id: "json.unescape",
                        title: "Unescape & Pretty-Print JSON",
                        systemImage: "text.alignleft",
                        output: pretty
                    )
                ]
                if let miniData = try? JSONSerialization.data(withJSONObject: innerObj, options: [.sortedKeys]),
                   let minified = String(data: miniData, encoding: .utf8) {
                    options.append(ClipboardTransformOption(
                        id: "json.unescapeMinify",
                        title: "Unescape JSON",
                        systemImage: "arrow.right.to.line.compact",
                        output: minified
                    ))
                }
                return ClipboardPipeAnalysis(badgeLabel: "JSON String", detectedColor: nil, options: options)
            }
            return nil
        }

        guard (text.hasPrefix("{") && text.hasSuffix("}")) || (text.hasPrefix("[") && text.hasSuffix("]")) else {
            return nil
        }

        guard let obj = try? JSONSerialization.jsonObject(with: data),
              JSONSerialization.isValidJSONObject(obj) else {
            return nil
        }

        var options: [ClipboardTransformOption] = []
        if let prettyData = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]),
           let pretty = String(data: prettyData, encoding: .utf8) {
            options.append(ClipboardTransformOption(
                id: "json.pretty",
                title: "Pretty-Print JSON",
                systemImage: "text.alignleft",
                output: pretty
            ))
        }
        if let miniData = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys]),
           let minified = String(data: miniData, encoding: .utf8) {
            options.append(ClipboardTransformOption(
                id: "json.minify",
                title: "Minify JSON",
                systemImage: "arrow.right.to.line.compact",
                output: minified
            ))
        }

        guard !options.isEmpty else { return nil }
        return ClipboardPipeAnalysis(badgeLabel: "JSON", detectedColor: nil, options: options)
    }

    // MARK: - Date / Unix Timestamp Analysis

    private static func analyzeDateOrTimestamp(_ text: String, timeZone: TimeZone) -> ClipboardPipeAnalysis? {
        guard !text.contains("\n") else { return nil }

        var parsedDate: Date?
        var isUnixInput = false

        // 10-digit (seconds) or 13-digit (milliseconds) Unix timestamp
        if text.allSatisfy(\.isNumber) && (text.count == 10 || text.count == 13),
           let numeric = Double(text) {
            let seconds = text.count == 13 ? numeric / 1000.0 : numeric
            // Reasonable range: 2000-01-01 to 2100-01-01
            if seconds >= 946_684_800 && seconds <= 4_102_444_800 {
                parsedDate = Date(timeIntervalSince1970: seconds)
                isUnixInput = true
            }
        }

        if parsedDate == nil {
            let isoWithFractional = ISO8601DateFormatter()
            isoWithFractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            let isoStandard = ISO8601DateFormatter()
            isoStandard.formatOptions = [.withInternetDateTime]

            parsedDate = isoWithFractional.date(from: text) ?? isoStandard.date(from: text)
        }

        guard let date = parsedDate else { return nil }

        let localFormatter = DateFormatter()
        localFormatter.dateStyle = .medium
        localFormatter.timeStyle = .medium
        localFormatter.timeZone = timeZone
        let localString = localFormatter.string(from: date)

        let isoFormatter = ISO8601DateFormatter()
        isoFormatter.formatOptions = [.withInternetDateTime]
        isoFormatter.timeZone = TimeZone(secondsFromGMT: 0)
        let isoString = isoFormatter.string(from: date)

        let unixSeconds = String(Int(date.timeIntervalSince1970))
        let unixMillis = String(Int(date.timeIntervalSince1970 * 1000))

        var options = [
            ClipboardTransformOption(
                id: "date.local",
                title: "Local: \(localString)",
                systemImage: "clock",
                output: localString
            ),
            ClipboardTransformOption(
                id: "date.iso",
                title: "ISO-8601: \(isoString)",
                systemImage: "calendar",
                output: isoString
            )
        ]

        if !isUnixInput {
            options.append(ClipboardTransformOption(
                id: "date.unix",
                title: "Unix (s): \(unixSeconds)",
                systemImage: "number",
                output: unixSeconds
            ))
        } else {
            options.append(ClipboardTransformOption(
                id: "date.unixMs",
                title: "Unix (ms): \(unixMillis)",
                systemImage: "number",
                output: unixMillis
            ))
        }

        return ClipboardPipeAnalysis(badgeLabel: localString, detectedColor: nil, options: options)
    }

    // MARK: - Multi-Line List Analysis

    private static func analyzeMultilineList(_ text: String) -> ClipboardPipeAnalysis? {
        guard text.contains("\n") else { return nil }
        let rawLines = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        guard rawLines.count >= 2 && rawLines.count <= 500 else { return nil }

        var options: [ClipboardTransformOption] = []

        // Deduplicate preserving order
        var seen = Set<String>()
        let deduplicated = rawLines.filter { seen.insert($0).inserted }
        if deduplicated.count < rawLines.count {
            options.append(ClipboardTransformOption(
                id: "list.dedupe",
                title: "Deduplicate Lines (\(rawLines.count) → \(deduplicated.count))",
                systemImage: "line.3.horizontal.decrease",
                output: deduplicated.joined(separator: "\n")
            ))
        }

        let sorted = rawLines.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        options.append(ClipboardTransformOption(
            id: "list.sort",
            title: "Sort Lines A → Z",
            systemImage: "arrow.up.arrow.down",
            output: sorted.joined(separator: "\n")
        ))

        options.append(ClipboardTransformOption(
            id: "list.comma",
            title: "Join with Commas",
            systemImage: "text.append",
            output: rawLines.joined(separator: ", ")
        ))

        let sqlItems = rawLines.map { line in
            let escaped = line.replacingOccurrences(of: "'", with: "''")
            return "'\(escaped)'"
        }
        options.append(ClipboardTransformOption(
            id: "list.sqlIn",
            title: "SQL IN (...)",
            systemImage: "cylinder.split.1x2",
            output: "IN (\(sqlItems.joined(separator: ", ")))"
        ))

        if let jsonData = try? JSONSerialization.data(withJSONObject: rawLines, options: []),
           let jsonArray = String(data: jsonData, encoding: .utf8) {
            options.append(ClipboardTransformOption(
                id: "list.jsonArray",
                title: "JSON Array",
                systemImage: "curlybraces.square",
                output: jsonArray
            ))
        }

        return ClipboardPipeAnalysis(badgeLabel: "\(rawLines.count) lines", detectedColor: nil, options: options)
    }
}
