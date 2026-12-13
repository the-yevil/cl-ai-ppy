import Foundation

#if canImport(FoundationModels)
import FoundationModels
#endif

public enum AITransformPreset: String, CaseIterable, Identifiable, Sendable {
    case cleanPDFText = "Fix Broken Line Wraps"
    case markdownTable = "Turn into Markdown Table"
    case extractActionItems = "Extract Action Items"
    case extractErrors = "Extract Core Error / Code"
    case summarize = "Summarize Concisely"

    public var id: String { rawValue }

    public var systemImage: String {
        switch self {
        case .cleanPDFText: return "text.alignleft"
        case .markdownTable: return "tablecells"
        case .extractActionItems: return "checklist"
        case .extractErrors: return "ladybug"
        case .summarize: return "sparkles"
        }
    }

    public var instructions: String {
        switch self {
        case .cleanPDFText:
            return "You clean up text copied from PDFs or terminals. Fix awkward mid-sentence line breaks and hyphenated word wraps while preserving paragraphs, punctuation, and original meaning. Return only the cleaned text with no preamble."
        case .markdownTable:
            return "Convert the provided text into a clean GitHub-flavored Markdown table. Return only the Markdown table with no extra explanation."
        case .extractActionItems:
            return "Extract concrete action items and tasks from the provided text as a concise Markdown bullet list (`- [ ] ...`). Return only the checklist with no preamble."
        case .extractErrors:
            return "Extract only the root error message, key stack frame, or relevant code snippet from the provided log or output. Omit noise and return only the essential excerpt."
        case .summarize:
            return "Summarize the provided text into 1 to 3 crisp, factual bullet points. Return only the bullets with no preamble."
        }
    }
}

public enum OnDeviceAIAvailability: Equatable, Sendable {
    case available
    case unavailable(reason: String)

    public var isAvailable: Bool {
        if case .available = self { return true }
        return false
    }
}

public enum OnDeviceAIError: LocalizedError, Sendable {
    case unavailable(String)
    case emptyInput

    public var errorDescription: String? {
        switch self {
        case .unavailable(let reason):
            return reason
        case .emptyInput:
            return "No text available to transform."
        }
    }
}

public enum OnDeviceAITransformer {
    public static func availability() -> OnDeviceAIAvailability {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            let model = SystemLanguageModel.default
            if model.isAvailable {
                return .available
            }
            return .unavailable(reason: "Enable Apple Intelligence in System Settings to use offline AI transforms.")
        }
        #endif
        return .unavailable(reason: "Requires macOS 26 with Apple Intelligence.")
    }

    public static func transform(
        _ text: String,
        preset: AITransformPreset
    ) async throws -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw OnDeviceAIError.emptyInput
        }

        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            guard SystemLanguageModel.default.isAvailable else {
                throw OnDeviceAIError.unavailable(
                    "Apple Intelligence is currently unavailable on this Mac."
                )
            }
            let session = LanguageModelSession(instructions: preset.instructions)
            let response = try await session.respond(to: trimmed)
            return response.content.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        #endif

        throw OnDeviceAIError.unavailable("On-device AI transforms require macOS 26 or later.")
    }
}
