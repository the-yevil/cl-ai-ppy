import Foundation
import NaturalLanguage

public protocol TextEmbeddingProviding: Sendable {
    func embed(_ text: String) -> [Float]
}

/// 100% local, zero-dependency semantic embedder powered by Apple's NaturalLanguage embeddings
/// with a deterministic n-gram hash vector fallback so semantic search always works offline.
public final class LocalEmbeddingService: TextEmbeddingProviding, @unchecked Sendable {
    private let lock = NSLock()
    private let sentenceEmbedding: NLEmbedding?
    private let wordEmbedding: NLEmbedding?
    private let fallbackDimensions: Int

    public init(fallbackDimensions: Int = 128) {
        self.fallbackDimensions = fallbackDimensions
        self.sentenceEmbedding = NLEmbedding.sentenceEmbedding(for: .english)
        self.wordEmbedding = NLEmbedding.wordEmbedding(for: .english)
    }

    public func embed(_ text: String) -> [Float] {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return [] }

        lock.lock()
        let nlVec: [Double]? = {
            if let sentenceEmbedding,
               let vector = sentenceEmbedding.vector(for: String(cleaned.prefix(1500))) {
                return vector
            }
            if let wordEmbedding {
                let tokens = Self.tokenize(cleaned)
                var sum: [Double]?
                var count = 0
                for token in tokens.prefix(120) {
                    if let vec = wordEmbedding.vector(for: token) {
                        if sum == nil {
                            sum = vec
                        } else {
                            for i in 0..<vec.count {
                                sum![i] += vec[i]
                            }
                        }
                        count += 1
                    }
                }
                if let sum, count > 0 {
                    return sum.map { $0 / Double(count) }
                }
            }
            return nil
        }()
        lock.unlock()

        if let nlVec, !nlVec.isEmpty {
            return Self.l2Normalize(nlVec.map(Float.init))
        }

        // Deterministic offline lexical-semantic n-gram embedding fallback
        return Self.hashedNgramEmbedding(cleaned, dimensions: fallbackDimensions)
    }

    public static func cosineSimilarity(_ lhs: [Float], _ rhs: [Float]) -> Double {
        guard !lhs.isEmpty, lhs.count == rhs.count else { return 0 }
        var dot: Double = 0
        var normA: Double = 0
        var normB: Double = 0
        for i in 0..<lhs.count {
            let a = Double(lhs[i])
            let b = Double(rhs[i])
            dot += a * b
            normA += a * a
            normB += b * b
        }
        let denom = sqrt(normA) * sqrt(normB)
        guard denom > 1e-9 else { return 0 }
        return max(-1, min(1, dot / denom))
    }

    public static func encodeVector(_ vector: [Float]) -> Data {
        vector.withUnsafeBufferPointer { buffer in
            Data(buffer: buffer)
        }
    }

    public static func decodeVector(_ data: Data) -> [Float] {
        guard !data.isEmpty, data.count % MemoryLayout<Float>.stride == 0 else { return [] }
        let count = data.count / MemoryLayout<Float>.stride
        return data.withUnsafeBytes { raw in
            let ptr = raw.bindMemory(to: Float.self)
            return Array(ptr.prefix(count))
        }
    }

    // MARK: - Helpers

    private static func tokenize(_ text: String) -> [String] {
        text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count >= 2 }
    }

    private static func hashedNgramEmbedding(_ text: String, dimensions: Int) -> [Float] {
        var vec = Array(repeating: Float(0), count: dimensions)
        let tokens = tokenize(text)
        guard !tokens.isEmpty else { return vec }

        for token in tokens {
            // Whole token feature (stronger weight)
            let h1 = stableHash("w:" + token)
            vec[Int(h1 % UInt64(dimensions))] += 2.0

            // Character trigrams (captures morphological similarity like "permission" / "permissions")
            let chars = Array(token)
            if chars.count >= 3 {
                for i in 0...(chars.count - 3) {
                    let tri = String(chars[i..<(i + 3)])
                    let h = stableHash("g:" + tri)
                    let sign: Float = (h & 1) == 0 ? 1.0 : -1.0
                    vec[Int((h >> 1) % UInt64(dimensions))] += sign * 0.75
                }
            }
        }
        return l2Normalize(vec)
    }

    private static func stableHash(_ string: String) -> UInt64 {
        // FNV-1a 64-bit
        var hash: UInt64 = 14695981039346656037
        for byte in string.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1099511628211
        }
        return hash
    }

    private static func l2Normalize(_ vec: [Float]) -> [Float] {
        var sumSq: Float = 0
        for v in vec { sumSq += v * v }
        let norm = sqrt(sumSq)
        guard norm > 1e-7 else { return vec }
        return vec.map { $0 / norm }
    }
}
