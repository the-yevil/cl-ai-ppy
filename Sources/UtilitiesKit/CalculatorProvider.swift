import Foundation
import LauncherCore

public struct CalculationOutput: Equatable, Sendable {
    public let expression: String
    public let formattedResult: String
    public let category: String
    public let details: [PreviewKeyValue]

    public init(
        expression: String,
        formattedResult: String,
        category: String,
        details: [PreviewKeyValue]
    ) {
        self.expression = expression
        self.formattedResult = formattedResult
        self.category = category
        self.details = details
    }
}

/// Safe, zero-dependency inline calculator, unit converter, and base/timestamp converter.
public final class CalculatorProvider: CommandProvider, Sendable {
    public static let providerID = "utilities.calculator"

    public let id: String = CalculatorProvider.providerID
    public let displayName: String = "Calculator & Converter"
    public let icon: CommandIcon = .sfSymbol("function")
    public let priority: Int = 100

    public init() {}

    public func results(for query: String) async -> [CommandItem] {
        guard let output = Self.evaluate(query) else { return [] }

        let resultText = output.formattedResult
        let equationText = "\(output.expression) = \(output.formattedResult)"

        let copyAndPaste = CommandAction(
            id: "calc.paste",
            title: "Copy Answer",
            subtitle: resultText,
            icon: "doc.on.doc",
            shortcutDisplay: "↵"
        ) {
            .copyAndPaste(resultText)
        }

        let copyOnly = CommandAction(
            id: "calc.copyOnly",
            title: "Copy Answer (Keep Open)",
            icon: "doc.on.clipboard"
        ) {
            .copyOnly(resultText, toast: "Copied \(resultText)")
        }

        let copyEquation = CommandAction(
            id: "calc.copyEquation",
            title: "Copy Full Equation",
            subtitle: equationText,
            icon: "equal.square"
        ) {
            .copyAndPaste(equationText)
        }

        return [
            CommandItem(
                id: "calc.instant",
                providerID: id,
                sectionTitle: "Calculator",
                title: output.formattedResult,
                subtitle: output.expression,
                icon: .sfSymbol("equal.circle.fill"),
                badge: output.category,
                score: 1250,
                preview: .keyValue(
                    title: output.formattedResult,
                    subtitle: output.expression,
                    pairs: output.details
                ),
                primaryAction: copyAndPaste,
                secondaryActions: [copyOnly, copyEquation]
            ),
        ]
    }

    // MARK: - Public Evaluation Entry Point

    public static func evaluate(_ rawQuery: String) -> CalculationOutput? {
        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 200 else { return nil }

        // 1. Base conversion (e.g., "0xff", "255 to hex", "0b10110")
        if let baseResult = evaluateBaseConversion(trimmed) {
            return baseResult
        }

        // 2. Unit conversion (e.g., "100 km to mi", "72 f in c", "2.5 gb to mb")
        if let unitResult = evaluateUnitConversion(trimmed) {
            return unitResult
        }

        // 3. Percentage phrases (e.g., "15% of 240", "200 + 15%", "200 - 20%")
        if let percentResult = evaluatePercentageExpression(trimmed) {
            return percentResult
        }

        // 4. General math expression (requires at least one operator or function call)
        if let mathResult = evaluateMathExpression(trimmed) {
            return mathResult
        }

        return nil
    }

    // MARK: - Precompiled Regexes (zero per-keystroke compilation overhead)

    private static let baseConversionRegex = try! NSRegularExpression(
        pattern: #"^([0-9a-fxbo]+)\s+(?:to|in)\s+(hex|dec|decimal|bin|binary|oct|octal)$"#,
        options: .caseInsensitive
    )
    private static let unitConversionRegex = try! NSRegularExpression(
        pattern: #"^(-?[0-9][0-9,]*(?:\.[0-9]+)?)\s*([a-z°]+)\s+(?:to|in)\s+([a-z°]+)$"#,
        options: .caseInsensitive
    )
    private static let percentOfRegex = try! NSRegularExpression(
        pattern: #"^(-?[0-9]+(?:\.[0-9]+)?)\s*%\s+of\s+(-?[0-9][0-9,]*(?:\.[0-9]+)?)$"#,
        options: .caseInsensitive
    )
    private static let percentAddSubRegex = try! NSRegularExpression(
        pattern: #"^(-?[0-9][0-9,]*(?:\.[0-9]+)?)\s*([+-])\s*([0-9]+(?:\.[0-9]+)?)\s*%$"#
    )

    // MARK: - Base Conversions

    private static func evaluateBaseConversion(_ query: String) -> CalculationOutput? {
        let lower = query.lowercased()

        // Explicit "255 to hex" / "255 in bin" / "0xff to dec"
        if let match = baseConversionRegex.firstMatch(in: lower, range: NSRange(lower.startIndex..., in: lower)),
           let numRange = Range(match.range(at: 1), in: lower),
           let targetRange = Range(match.range(at: 2), in: lower),
           let intVal = parseIntegerLiteral(String(lower[numRange])) {
            let target = String(lower[targetRange])
            let formatted: String
            switch target {
            case "hex":
                formatted = "0x" + String(intVal, radix: 16, uppercase: true)
            case "bin", "binary":
                formatted = "0b" + String(intVal, radix: 2)
            case "oct", "octal":
                formatted = "0o" + String(intVal, radix: 8)
            default:
                formatted = String(intVal)
            }

            return CalculationOutput(
                expression: query,
                formattedResult: formatted,
                category: "Base",
                details: [
                    PreviewKeyValue(label: "Decimal", value: String(intVal)),
                    PreviewKeyValue(label: "Hex", value: "0x" + String(intVal, radix: 16, uppercase: true)),
                    PreviewKeyValue(label: "Binary", value: "0b" + String(intVal, radix: 2)),
                    PreviewKeyValue(label: "Octal", value: "0o" + String(intVal, radix: 8)),
                ]
            )
        }

        // Bare hex or binary literal (e.g. "0xff" or "0b101010")
        if (lower.hasPrefix("0x") || lower.hasPrefix("0b")),
           lower.count >= 3,
           let intVal = parseIntegerLiteral(lower) {
            return CalculationOutput(
                expression: query,
                formattedResult: String(intVal),
                category: "Base",
                details: [
                    PreviewKeyValue(label: "Decimal", value: String(intVal)),
                    PreviewKeyValue(label: "Hex", value: "0x" + String(intVal, radix: 16, uppercase: true)),
                    PreviewKeyValue(label: "Binary", value: "0b" + String(intVal, radix: 2)),
                ]
            )
        }

        return nil
    }

    private static func parseIntegerLiteral(_ token: String) -> Int64? {
        if token.hasPrefix("0x") {
            return Int64(token.dropFirst(2), radix: 16)
        }
        if token.hasPrefix("0b") {
            return Int64(token.dropFirst(2), radix: 2)
        }
        if token.hasPrefix("0o") {
            return Int64(token.dropFirst(2), radix: 8)
        }
        return Int64(token, radix: 10)
    }

    // MARK: - Unit Conversions

    private enum UnitKind {
        case length(metersPerUnit: Double, symbol: String)
        case weight(gramsPerUnit: Double, symbol: String)
        case data(bytesPerUnit: Double, symbol: String)
        case time(secondsPerUnit: Double, symbol: String)
        case tempC, tempF, tempK
    }

    private static func resolveUnit(_ raw: String) -> UnitKind? {
        switch raw.lowercased() {
        // Length
        case "mm", "millimeter", "millimeters": return .length(metersPerUnit: 0.001, symbol: "mm")
        case "cm", "centimeter", "centimeters": return .length(metersPerUnit: 0.01, symbol: "cm")
        case "m", "meter", "meters": return .length(metersPerUnit: 1, symbol: "m")
        case "km", "kilometer", "kilometers": return .length(metersPerUnit: 1000, symbol: "km")
        case "in", "inch", "inches": return .length(metersPerUnit: 0.0254, symbol: "in")
        case "ft", "foot", "feet": return .length(metersPerUnit: 0.3048, symbol: "ft")
        case "yd", "yard", "yards": return .length(metersPerUnit: 0.9144, symbol: "yd")
        case "mi", "mile", "miles": return .length(metersPerUnit: 1609.344, symbol: "mi")

        // Weight
        case "mg", "milligram", "milligrams": return .weight(gramsPerUnit: 0.001, symbol: "mg")
        case "g", "gram", "grams": return .weight(gramsPerUnit: 1, symbol: "g")
        case "kg", "kilogram", "kilograms": return .weight(gramsPerUnit: 1000, symbol: "kg")
        case "oz", "ounce", "ounces": return .weight(gramsPerUnit: 28.349523125, symbol: "oz")
        case "lb", "lbs", "pound", "pounds": return .weight(gramsPerUnit: 453.59237, symbol: "lb")

        // Data
        case "b", "byte", "bytes": return .data(bytesPerUnit: 1, symbol: "B")
        case "kb": return .data(bytesPerUnit: 1_000, symbol: "KB")
        case "mb": return .data(bytesPerUnit: 1_000_000, symbol: "MB")
        case "gb": return .data(bytesPerUnit: 1_000_000_000, symbol: "GB")
        case "tb": return .data(bytesPerUnit: 1_000_000_000_000, symbol: "TB")
        case "kib": return .data(bytesPerUnit: 1024, symbol: "KiB")
        case "mib": return .data(bytesPerUnit: 1_048_576, symbol: "MiB")
        case "gib": return .data(bytesPerUnit: 1_073_741_824, symbol: "GiB")
        case "tib": return .data(bytesPerUnit: 1_099_511_627_776, symbol: "TiB")

        // Time
        case "ms", "millisecond", "milliseconds": return .time(secondsPerUnit: 0.001, symbol: "ms")
        case "s", "sec", "secs", "second", "seconds": return .time(secondsPerUnit: 1, symbol: "s")
        case "min", "mins", "minute", "minutes": return .time(secondsPerUnit: 60, symbol: "min")
        case "h", "hr", "hrs", "hour", "hours": return .time(secondsPerUnit: 3600, symbol: "hr")
        case "d", "day", "days": return .time(secondsPerUnit: 86_400, symbol: "d")
        case "wk", "week", "weeks": return .time(secondsPerUnit: 604_800, symbol: "wk")

        // Temperature
        case "c", "°c", "celsius": return .tempC
        case "f", "°f", "fahrenheit": return .tempF
        case "k", "kelvin": return .tempK

        default: return nil
        }
    }

    private static func evaluateUnitConversion(_ query: String) -> CalculationOutput? {
        guard let match = unitConversionRegex.firstMatch(in: query, range: NSRange(query.startIndex..., in: query)),
              let valRange = Range(match.range(at: 1), in: query),
              let fromRange = Range(match.range(at: 2), in: query),
              let toRange = Range(match.range(at: 3), in: query) else {
            return nil
        }

        let cleanNum = String(query[valRange]).replacingOccurrences(of: ",", with: "")
        guard let value = Double(cleanNum),
              let fromUnit = resolveUnit(String(query[fromRange])),
              let toUnit = resolveUnit(String(query[toRange])) else {
            return nil
        }

        let converted: Double
        let targetSymbol: String
        let category: String

        switch (fromUnit, toUnit) {
        case (.length(let fromScale, _), .length(let toScale, let sym)):
            converted = (value * fromScale) / toScale
            targetSymbol = sym
            category = "Length"
        case (.weight(let fromScale, _), .weight(let toScale, let sym)):
            converted = (value * fromScale) / toScale
            targetSymbol = sym
            category = "Weight"
        case (.data(let fromScale, _), .data(let toScale, let sym)):
            converted = (value * fromScale) / toScale
            targetSymbol = sym
            category = "Data"
        case (.time(let fromScale, _), .time(let toScale, let sym)):
            converted = (value * fromScale) / toScale
            targetSymbol = sym
            category = "Time"
        case (.tempC, .tempF):
            converted = value * 9.0 / 5.0 + 32.0
            targetSymbol = "°F"
            category = "Temperature"
        case (.tempF, .tempC):
            converted = (value - 32.0) * 5.0 / 9.0
            targetSymbol = "°C"
            category = "Temperature"
        case (.tempC, .tempK):
            converted = value + 273.15
            targetSymbol = "K"
            category = "Temperature"
        case (.tempK, .tempC):
            converted = value - 273.15
            targetSymbol = "°C"
            category = "Temperature"
        case (.tempF, .tempK):
            converted = (value - 32.0) * 5.0 / 9.0 + 273.15
            targetSymbol = "K"
            category = "Temperature"
        case (.tempK, .tempF):
            converted = (value - 273.15) * 9.0 / 5.0 + 32.0
            targetSymbol = "°F"
            category = "Temperature"
        case (.tempC, .tempC):
            converted = value
            targetSymbol = "°C"
            category = "Temperature"
        case (.tempF, .tempF):
            converted = value
            targetSymbol = "°F"
            category = "Temperature"
        case (.tempK, .tempK):
            converted = value
            targetSymbol = "K"
            category = "Temperature"
        default:
            return nil
        }

        let formattedNumber = formatNumber(converted)
        let formatted = "\(formattedNumber) \(targetSymbol)"
        return CalculationOutput(
            expression: query,
            formattedResult: formatted,
            category: category,
            details: [
                PreviewKeyValue(label: "Result", value: formatted),
                PreviewKeyValue(label: "Exact", value: String(format: "%.6g %@", converted, targetSymbol)),
            ]
        )
    }

    // MARK: - Percentage Helpers

    private static func evaluatePercentageExpression(_ query: String) -> CalculationOutput? {
        // "15% of 240"
        if let match = percentOfRegex.firstMatch(in: query, range: NSRange(query.startIndex..., in: query)),
           let pctRange = Range(match.range(at: 1), in: query),
           let baseRange = Range(match.range(at: 2), in: query),
           let pct = Double(query[pctRange]),
           let base = Double(String(query[baseRange]).replacingOccurrences(of: ",", with: "")) {
            let value = (pct / 100.0) * base
            let formatted = formatNumber(value)
            return CalculationOutput(
                expression: query,
                formattedResult: formatted,
                category: "Percent",
                details: [
                    PreviewKeyValue(label: "Answer", value: formatted),
                    PreviewKeyValue(label: "Formula", value: "\(formatNumber(base)) × \(formatNumber(pct / 100.0))"),
                ]
            )
        }

        // "200 + 15%" or "200 - 20%"
        if let match = percentAddSubRegex.firstMatch(in: query, range: NSRange(query.startIndex..., in: query)),
           let baseRange = Range(match.range(at: 1), in: query),
           let opRange = Range(match.range(at: 2), in: query),
           let pctRange = Range(match.range(at: 3), in: query),
           let base = Double(String(query[baseRange]).replacingOccurrences(of: ",", with: "")),
           let pct = Double(query[pctRange]) {
            let delta = base * (pct / 100.0)
            let isAdd = query[opRange] == "+"
            let value = isAdd ? (base + delta) : (base - delta)
            let formatted = formatNumber(value)
            return CalculationOutput(
                expression: query,
                formattedResult: formatted,
                category: "Percent",
                details: [
                    PreviewKeyValue(label: "Answer", value: formatted),
                    PreviewKeyValue(label: isAdd ? "Added" : "Subtracted", value: formatNumber(delta)),
                ]
            )
        }

        return nil
    }

    // MARK: - Recursive-Descent Math Parser

    private enum Token: Equatable {
        case number(Double)
        case identifier(String)
        case plus, minus, star, slash, percent, caret
        case lparen, rparen, comma
    }

    private static func evaluateMathExpression(_ query: String) -> CalculationOutput? {
        // Must contain at least one math operator or function call so plain numbers/words don't trigger calculator.
        let hasOperatorOrFunc = query.contains(where: { "+-*/^%(".contains($0) })
        guard hasOperatorOrFunc else { return nil }

        guard let tokens = tokenize(query), !tokens.isEmpty else { return nil }

        // Require at least one numeric literal or math constant/function.
        let hasNumericContent = tokens.contains { token in
            switch token {
            case .number: return true
            case .identifier(let name): return ["pi", "e", "sqrt", "abs", "round", "floor", "ceil", "sin", "cos", "tan", "log", "ln", "exp", "min", "max"].contains(name)
            default: return false
            }
        }
        guard hasNumericContent else { return nil }

        var parser = MathParser(tokens: tokens)
        guard let value = parser.parse(),
              parser.isAtEnd,
              value.isFinite else {
            return nil
        }

        let formatted = formatNumber(value)
        var details = [PreviewKeyValue(label: "Answer", value: formatted)]
        if abs(value) >= 1000 || (abs(value) > 0 && abs(value) < 0.001) {
            details.append(PreviewKeyValue(label: "Scientific", value: String(format: "%.4e", value)))
        }
        if value.rounded() == value, let intVal = Int64(exactly: value) {
            details.append(PreviewKeyValue(label: "Hex", value: "0x" + String(intVal, radix: 16, uppercase: true)))
        }

        return CalculationOutput(
            expression: query,
            formattedResult: formatted,
            category: "Math",
            details: details
        )
    }

    private static func tokenize(_ input: String) -> [Token]? {
        var tokens: [Token] = []
        let chars = Array(input)
        var i = 0

        while i < chars.count {
            let ch = chars[i]
            if ch.isWhitespace {
                i += 1
                continue
            }

            if ch.isNumber || (ch == "." && i + 1 < chars.count && chars[i + 1].isNumber) {
                let start = i
                var seenDot = (ch == ".")
                i += 1
                while i < chars.count {
                    let c = chars[i]
                    if c.isNumber || c == "," {
                        i += 1
                    } else if c == "." && !seenDot {
                        seenDot = true
                        i += 1
                    } else {
                        break
                    }
                }
                let raw = String(chars[start..<i]).replacingOccurrences(of: ",", with: "")
                guard let num = Double(raw) else { return nil }
                tokens.append(.number(num))
                continue
            }

            if ch.isLetter {
                let start = i
                while i < chars.count && chars[i].isLetter {
                    i += 1
                }
                let ident = String(chars[start..<i]).lowercased()
                tokens.append(.identifier(ident))
                continue
            }

            switch ch {
            case "+": tokens.append(.plus)
            case "-", "−": tokens.append(.minus)
            case "*", "×": tokens.append(.star)
            case "/", "÷": tokens.append(.slash)
            case "%": tokens.append(.percent)
            case "^": tokens.append(.caret)
            case "(": tokens.append(.lparen)
            case ")": tokens.append(.rparen)
            case ",": tokens.append(.comma)
            default:
                return nil
            }
            i += 1
        }

        return tokens
    }

    private struct MathParser {
        let tokens: [Token]
        var index: Int = 0

        var isAtEnd: Bool { index >= tokens.count }

        mutating func parse() -> Double? {
            parseAddSub()
        }

        private mutating func parseAddSub() -> Double? {
            guard var left = parseMulDiv() else { return nil }
            while !isAtEnd {
                switch tokens[index] {
                case .plus:
                    index += 1
                    guard let right = parseMulDiv() else { return nil }
                    left += right
                case .minus:
                    index += 1
                    guard let right = parseMulDiv() else { return nil }
                    left -= right
                default:
                    return left
                }
            }
            return left
        }

        private mutating func parseMulDiv() -> Double? {
            guard var left = parsePower() else { return nil }
            while !isAtEnd {
                switch tokens[index] {
                case .star:
                    index += 1
                    guard let right = parsePower() else { return nil }
                    left *= right
                case .slash:
                    index += 1
                    guard let right = parsePower(), right != 0 else { return nil }
                    left /= right
                case .percent:
                    index += 1
                    guard let right = parsePower(), right != 0 else { return nil }
                    left = left.truncatingRemainder(dividingBy: right)
                default:
                    return left
                }
            }
            return left
        }

        private mutating func parsePower() -> Double? {
            guard let base = parseUnary() else { return nil }
            if !isAtEnd, tokens[index] == .caret {
                index += 1
                guard let exponent = parsePower() else { return nil }
                return pow(base, exponent)
            }
            return base
        }

        private mutating func parseUnary() -> Double? {
            guard !isAtEnd else { return nil }
            if tokens[index] == .plus {
                index += 1
                return parseUnary()
            }
            if tokens[index] == .minus {
                index += 1
                guard let val = parseUnary() else { return nil }
                return -val
            }
            return parsePrimary()
        }

        private mutating func parsePrimary() -> Double? {
            guard !isAtEnd else { return nil }
            switch tokens[index] {
            case .number(let n):
                index += 1
                return n

            case .lparen:
                index += 1
                guard let inner = parseAddSub(), !isAtEnd, tokens[index] == .rparen else {
                    return nil
                }
                index += 1
                return inner

            case .identifier(let name):
                index += 1
                if name == "pi" { return Double.pi }
                if name == "e" { return M_E }

                guard !isAtEnd, tokens[index] == .lparen else { return nil }
                index += 1
                var args: [Double] = []
                if !isAtEnd && tokens[index] != .rparen {
                    while true {
                        guard let arg = parseAddSub() else { return nil }
                        args.append(arg)
                        if !isAtEnd && tokens[index] == .comma {
                            index += 1
                        } else {
                            break
                        }
                    }
                }
                guard !isAtEnd, tokens[index] == .rparen else { return nil }
                index += 1
                return applyFunction(name, args: args)

            default:
                return nil
            }
        }

        private func applyFunction(_ name: String, args: [Double]) -> Double? {
            switch (name, args.count) {
            case ("sqrt", 1): return args[0] >= 0 ? sqrt(args[0]) : nil
            case ("abs", 1): return abs(args[0])
            case ("round", 1): return args[0].rounded()
            case ("floor", 1): return floor(args[0])
            case ("ceil", 1): return ceil(args[0])
            case ("sin", 1): return sin(args[0])
            case ("cos", 1): return cos(args[0])
            case ("tan", 1): return tan(args[0])
            case ("log", 1): return args[0] > 0 ? log10(args[0]) : nil
            case ("ln", 1): return args[0] > 0 ? log(args[0]) : nil
            case ("exp", 1): return exp(args[0])
            case ("min", let c) where c >= 2: return args.min()
            case ("max", let c) where c >= 2: return args.max()
            default: return nil
            }
        }
    }

    // MARK: - Formatting

    public static func formatNumber(_ value: Double) -> String {
        if abs(value) < 1e-12 { return "0" }
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 6
        formatter.minimumFractionDigits = 0
        formatter.usesGroupingSeparator = abs(value) >= 10_000
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }
}
