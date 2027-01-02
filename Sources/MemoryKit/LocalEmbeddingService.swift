import Accelerate
import Foundation
import NaturalLanguage

public protocol TextEmbeddingProviding: Sendable {
    func embed(_ text: String) -> [Float]
}

/// 100% local, zero-dependency semantic embedder powered by Apple's NaturalLanguage embeddings,
/// Accelerated SIMD (`vDSP`) vector math, and a bounded query cache.
public final class LocalEmbeddingService: TextEmbeddingProviding, @unchecked Sendable {
    private static let maxCacheEntries = 64

    private let lock = NSLock()
    private let sentenceEmbedding: NLEmbedding?
    private let wordEmbedding: NLEmbedding?
    private let fallbackDimensions: Int
    private var queryCache: [String: [Float]] = [:]
    private var queryCacheOrder: [String] = []

    public init(fallbackDimensions: Int = 128) {
        self.fallbackDimensions = fallbackDimensions
        self.sentenceEmbedding = NLEmbedding.sentenceEmbedding(for: .english)
        self.wordEmbedding = NLEmbedding.wordEmbedding(for: .english)
    }

    public func embed(_ text: String) -> [Float] {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return [] }

        let cacheKey = cleaned.count <= 256 ? cleaned.lowercased() : nil
        if let cacheKey {
            lock.lock()
            if let cached = queryCache[cacheKey] {
                lock.unlock()
                return cached
            }
            lock.unlock()
        }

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

        let normalized: [Float]
        if let nlVec, !nlVec.isEmpty {
            normalized = Self.l2Normalize(nlVec.map(Float.init))
        } else {
            normalized = Self.hashedNgramEmbedding(cleaned, dimensions: fallbackDimensions)
        }

        if let cacheKey {
            lock.lock()
            if queryCache[cacheKey] == nil {
                queryCacheOrder.append(cacheKey)
                if queryCacheOrder.count > Self.maxCacheEntries {
                    let evicted = queryCacheOrder.removeFirst()
                    queryCache.removeValue(forKey: evicted)
                }
            }
            queryCache[cacheKey] = normalized
            lock.unlock()
        }

        return normalized
    }

    /// SIMD-accelerated cosine similarity via Apple Accelerate (`vDSP`).
    public static func cosineSimilarity(_ lhs: [Float], _ rhs: [Float]) -> Double {
        guard !lhs.isEmpty, lhs.count == rhs.count else { return 0 }
        let n = vDSP_Length(lhs.count)
        var dot: Float = 0
        var normA: Float = 0
        var normB: Float = 0
        vDSP_dotpr(lhs, 1, rhs, 1, &dot, n)
        vDSP_svesq(lhs, 1, &normA, n)
        vDSP_svesq(rhs, 1, &normB, n)
        let denom = sqrt(Double(normA)) * sqrt(Double(normB))
        guard denom > 1e-9 else { return 0 }
        return max(-1, min(1, Double(dot) / denom))
    }

    /// Zero-copy SIMD cosine similarity directly against a raw SQLite Float32 BLOB pointer.
    /// Assumes both vectors are L2-normalized (computes exact norms as a safety guard).
    public static func cosineSimilarity(
        query: [Float],
        rawBytes: UnsafeRawPointer,
        byteCount: Int
    ) -> Double {
        let count = query.count
        guard count > 0, byteCount == count * MemoryLayout<Float>.stride else { return 0 }
        let docPtr = rawBytes.assumingMemoryBound(to: Float.self)
        let n = vDSP_Length(count)
        var dot: Float = 0
        var normA: Float = 0
        var normB: Float = 0
        query.withUnsafeBufferPointer { qBuf in
            guard let qBase = qBuf.baseAddress else { return }
            vDSP_dotpr(qBase, 1, docPtr, 1, &dot, n)
            vDSP_svesq(qBase, 1, &normA, n)
            vDSP_svesq(docPtr, 1, &normB, n)
        }
        let denom = sqrt(Double(normA)) * sqrt(Double(normB))
        guard denom > 1e-9 else { return 0 }
        return max(-1, min(1, Double(dot) / denom))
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
            let h1 = stableHash("w:" + token)
            vec[Int(h1 % UInt64(dimensions))] += 2.0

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
        var hash: UInt64 = 14695981039346656037
        for byte in string.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1099511628211
        }
        return hash
    }

    private static func l2Normalize(_ vec: [Float]) -> [Float] {
        guard !vec.isEmpty else { return vec }
        var sumSq: Float = 0
        vDSP_svesq(vec, 1, &sumSq, vDSP_Length(vec.count))
        let norm = sqrt(sumSq)
        guard norm > 1e-7 else { return vec }
        var inv = 1.0 / norm
        var out = Array(repeating: Float(0), count: vec.count)
        vDSP_vsmul(vec, 1, &inv, &out, 1, vDSP_Length(vec.count))
        return out
    }
}
