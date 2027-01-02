import Foundation
import SQLite3

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// Zero-dependency SQLite3 + FTS5 + local vector store for visual memory, notes, and todos.
public final class MemoryStore: @unchecked Sendable {
    private let lock = NSLock()
    private var db: OpaquePointer?
    private let embedder: any TextEmbeddingProviding

    public init(
        databasePath: String = MemoryStore.defaultDatabasePath(),
        embedder: any TextEmbeddingProviding = LocalEmbeddingService()
    ) throws {
        self.embedder = embedder

        if databasePath != ":memory:" {
            let url = URL(fileURLWithPath: databasePath)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
        }

        var handle: OpaquePointer?
        let status = sqlite3_open_v2(
            databasePath,
            &handle,
            SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX,
            nil
        )
        guard status == SQLITE_OK, let handle else {
            let msg = handle.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "sqlite3_open failed"
            if let handle { sqlite3_close(handle) }
            throw NSError(domain: "MemoryStore", code: Int(status), userInfo: [NSLocalizedDescriptionKey: msg])
        }

        self.db = handle
        try migrate()
    }

    deinit {
        if let db {
            sqlite3_close(db)
        }
    }

    public static func defaultDatabasePath() -> String {
        let appSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.homeDirectoryForCurrentUser
        return appSupport
            .appendingPathComponent("clAIppy", isDirectory: true)
            .appendingPathComponent("memory.sqlite")
            .path
    }

    // MARK: - Schema

    private func migrate() throws {
        let schemaSQL = """
        PRAGMA journal_mode = WAL;
        PRAGMA synchronous = NORMAL;
        PRAGMA cache_size = -4000;
        PRAGMA temp_store = MEMORY;

        CREATE TABLE IF NOT EXISTS memory_documents (
            id TEXT PRIMARY KEY,
            kind TEXT NOT NULL,
            title TEXT NOT NULL,
            body TEXT NOT NULL,
            tags_json TEXT NOT NULL,
            file_path TEXT,
            source_app TEXT,
            embedding BLOB,
            created_at REAL NOT NULL
        );

        CREATE INDEX IF NOT EXISTS idx_memory_kind_created
            ON memory_documents (kind, created_at DESC);
        CREATE INDEX IF NOT EXISTS idx_memory_created
            ON memory_documents (created_at DESC);

        CREATE VIRTUAL TABLE IF NOT EXISTS memory_fts USING fts5(
            doc_id UNINDEXED,
            title,
            body,
            tags,
            source_app
        );

        CREATE TABLE IF NOT EXISTS todos (
            id TEXT PRIMARY KEY,
            title TEXT NOT NULL,
            notes TEXT,
            status TEXT NOT NULL,
            due_hint TEXT,
            source_kind TEXT NOT NULL,
            source_excerpt TEXT,
            tags_json TEXT NOT NULL,
            reminder_identifier TEXT,
            created_at REAL NOT NULL,
            updated_at REAL NOT NULL,
            due_date REAL,
            owner TEXT,
            confidence REAL,
            source_app TEXT,
            suggested_complete INTEGER DEFAULT 0,
            embedding BLOB
        );
        """
        try execute(schemaSQL)
        try ensureTodoColumns()
    }

    private func ensureTodoColumns() throws {
        var existing: Set<String> = []
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "PRAGMA table_info(todos);", -1, &stmt, nil) == SQLITE_OK {
            defer { sqlite3_finalize(stmt) }
            while sqlite3_step(stmt) == SQLITE_ROW {
                let colName = readText(stmt, index: 1)
                if !colName.isEmpty {
                    existing.insert(colName)
                }
            }
        }

        let migrations: [(name: String, ddl: String)] = [
            ("due_date", "ALTER TABLE todos ADD COLUMN due_date REAL;"),
            ("owner", "ALTER TABLE todos ADD COLUMN owner TEXT;"),
            ("confidence", "ALTER TABLE todos ADD COLUMN confidence REAL;"),
            ("source_app", "ALTER TABLE todos ADD COLUMN source_app TEXT;"),
            ("suggested_complete", "ALTER TABLE todos ADD COLUMN suggested_complete INTEGER DEFAULT 0;"),
            ("embedding", "ALTER TABLE todos ADD COLUMN embedding BLOB;"),
        ]

        for migration in migrations where !existing.contains(migration.name) {
            try execute(migration.ddl)
        }
    }

    // MARK: - Documents & Hybrid Semantic Search

    public func upsert(document: MemoryDocument) throws {
        let vector = embedder.embed(document.combinedText)
        let vectorData = LocalEmbeddingService.encodeVector(vector)
        let tagsJSON = encodeStringArray(document.tags)
        let tagsPlain = document.tags.joined(separator: " ")

        lock.lock()
        defer { lock.unlock() }

        let sql = """
        INSERT OR REPLACE INTO memory_documents
            (id, kind, title, body, tags_json, file_path, source_app, embedding, created_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw lastError("prepare upsert document")
        }
        defer { sqlite3_finalize(stmt) }

        bindText(stmt, index: 1, value: document.id)
        bindText(stmt, index: 2, value: document.kind.rawValue)
        bindText(stmt, index: 3, value: document.title)
        bindText(stmt, index: 4, value: document.body)
        bindText(stmt, index: 5, value: tagsJSON)
        bindOptionalText(stmt, index: 6, value: document.filePath)
        bindOptionalText(stmt, index: 7, value: document.sourceApp)
        if !vectorData.isEmpty {
            _ = vectorData.withUnsafeBytes { bytes in
                sqlite3_bind_blob(stmt, 8, bytes.baseAddress, Int32(vectorData.count), sqliteTransient)
            }
        } else {
            sqlite3_bind_null(stmt, 8)
        }
        sqlite3_bind_double(stmt, 9, document.createdAt.timeIntervalSince1970)

        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw lastError("step upsert document")
        }

        // Sync FTS5 mirror
        try deleteFTSRowUnlocked(docID: document.id)
        let ftsSQL = "INSERT INTO memory_fts (doc_id, title, body, tags, source_app) VALUES (?, ?, ?, ?, ?);"
        var ftsStmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, ftsSQL, -1, &ftsStmt, nil) == SQLITE_OK else {
            throw lastError("prepare fts insert")
        }
        defer { sqlite3_finalize(ftsStmt) }
        bindText(ftsStmt, index: 1, value: document.id)
        bindText(ftsStmt, index: 2, value: document.title)
        bindText(ftsStmt, index: 3, value: document.body)
        bindText(ftsStmt, index: 4, value: tagsPlain)
        bindText(ftsStmt, index: 5, value: document.sourceApp ?? "")
        guard sqlite3_step(ftsStmt) == SQLITE_DONE else {
            throw lastError("step fts insert")
        }
    }

    public func deleteDocument(id: String) throws {
        lock.lock()
        defer { lock.unlock() }

        let sql = "DELETE FROM memory_documents WHERE id = ?;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw lastError("prepare delete document")
        }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: id)
        _ = sqlite3_step(stmt)

        try deleteFTSRowUnlocked(docID: id)
    }

    public func listDocuments(kind: MemoryDocumentKind? = nil, limit: Int = 100) -> [MemoryDocument] {
        lock.lock()
        defer { lock.unlock() }

        let sql: String
        if kind != nil {
            sql = """
            SELECT id, kind, title, body, tags_json, file_path, source_app, created_at
            FROM memory_documents
            WHERE kind = ?
            ORDER BY created_at DESC
            LIMIT ?;
            """
        } else {
            sql = """
            SELECT id, kind, title, body, tags_json, file_path, source_app, created_at
            FROM memory_documents
            ORDER BY created_at DESC
            LIMIT ?;
            """
        }

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }

        if let kind {
            bindText(stmt, index: 1, value: kind.rawValue)
            sqlite3_bind_int(stmt, 2, Int32(limit))
        } else {
            sqlite3_bind_int(stmt, 1, Int32(limit))
        }

        var docs: [MemoryDocument] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let doc = readDocumentRow(stmt) {
                docs.append(doc)
            }
        }
        return docs
    }

    /// Hybrid FTS5 lexical + local embedding cosine similarity search.
    public func searchDocuments(
        query: String,
        kind: MemoryDocumentKind? = nil,
        limit: Int = 20
    ) -> [MemorySearchHit] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return listDocuments(kind: kind, limit: limit).map {
                MemorySearchHit(document: $0, score: 0, lexicalScore: 0, semanticScore: 0)
            }
        }

        let queryVector = embedder.embed(trimmed)
        let queryTokens = trimmed.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count >= 2 }

        lock.lock()
        defer { lock.unlock() }

        // 1. FTS5 BM25 lexical scores
        let lexicalScores = queryFTSScoresUnlocked(tokens: queryTokens)

        // 2. Load candidate documents & vectors to combine lexical + semantic similarity
        let sql: String
        if kind != nil {
            sql = """
            SELECT id, kind, title, body, tags_json, file_path, source_app, created_at, embedding
            FROM memory_documents
            WHERE kind = ?
            ORDER BY created_at DESC
            LIMIT 500;
            """
        } else {
            sql = """
            SELECT id, kind, title, body, tags_json, file_path, source_app, created_at, embedding
            FROM memory_documents
            ORDER BY created_at DESC
            LIMIT 500;
            """
        }

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }

        if let kind {
            bindText(stmt, index: 1, value: kind.rawValue)
        }

        var hits: [MemorySearchHit] = []
        let lowerQuery = trimmed.lowercased()

        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let doc = readDocumentRow(stmt) else { continue }

            var lexical = lexicalScores[doc.id] ?? 0
            // Substring fallback boost for exact partial matches (e.g. error codes or tags)
            if doc.title.lowercased().contains(lowerQuery) {
                lexical = max(lexical, 0.9)
            } else if doc.tags.contains(where: { $0.lowercased().contains(lowerQuery) }) {
                lexical = max(lexical, 0.8)
            } else if doc.body.lowercased().contains(lowerQuery) {
                lexical = max(lexical, 0.65)
            }

            var semantic: Double = 0
            if !queryVector.isEmpty,
               let blobPtr = sqlite3_column_blob(stmt, 8) {
                let blobLen = Int(sqlite3_column_bytes(stmt, 8))
                semantic = max(
                    0,
                    LocalEmbeddingService.cosineSimilarity(
                        query: queryVector,
                        rawBytes: blobPtr,
                        byteCount: blobLen
                    )
                )
            }

            let combined = lexical * 0.65 + semantic * 0.55
            if lexical > 0 || semantic >= 0.22 {
                hits.append(
                    MemorySearchHit(
                        document: doc,
                        score: combined,
                        lexicalScore: lexical,
                        semanticScore: semantic
                    )
                )
            }
        }

        return hits
            .sorted { lhs, rhs in
                if abs(lhs.score - rhs.score) > 0.001 {
                    return lhs.score > rhs.score
                }
                return lhs.document.createdAt > rhs.document.createdAt
            }
            .prefix(limit)
            .map { $0 }
    }

    // MARK: - Todos Persistence

    public func upsert(todo: TodoItem) throws {
        let embedText = [todo.title, todo.notes ?? "", todo.tags.joined(separator: " ")]
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        let vectorData = LocalEmbeddingService.encodeVector(embedder.embed(embedText))

        lock.lock()
        defer { lock.unlock() }

        let sql = """
        INSERT OR REPLACE INTO todos
            (id, title, notes, status, due_hint, source_kind, source_excerpt, tags_json, reminder_identifier, created_at, updated_at, due_date, owner, confidence, source_app, suggested_complete, embedding)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw lastError("prepare upsert todo")
        }
        defer { sqlite3_finalize(stmt) }

        bindText(stmt, index: 1, value: todo.id.uuidString)
        bindText(stmt, index: 2, value: todo.title)
        bindOptionalText(stmt, index: 3, value: todo.notes)
        bindText(stmt, index: 4, value: todo.status.rawValue)
        bindOptionalText(stmt, index: 5, value: todo.dueHint)
        bindText(stmt, index: 6, value: todo.sourceKind.rawValue)
        bindOptionalText(stmt, index: 7, value: todo.sourceExcerpt)
        bindText(stmt, index: 8, value: encodeStringArray(todo.tags))
        bindOptionalText(stmt, index: 9, value: todo.reminderIdentifier)
        sqlite3_bind_double(stmt, 10, todo.createdAt.timeIntervalSince1970)
        sqlite3_bind_double(stmt, 11, todo.updatedAt.timeIntervalSince1970)
        if let dueDate = todo.dueDate {
            sqlite3_bind_double(stmt, 12, dueDate.timeIntervalSince1970)
        } else {
            sqlite3_bind_null(stmt, 12)
        }
        bindText(stmt, index: 13, value: todo.owner.rawValue)
        if let confidence = todo.confidence {
            sqlite3_bind_double(stmt, 14, confidence)
        } else {
            sqlite3_bind_null(stmt, 14)
        }
        bindOptionalText(stmt, index: 15, value: todo.sourceApp)
        sqlite3_bind_int(stmt, 16, todo.suggestedComplete ? 1 : 0)
        if !vectorData.isEmpty {
            _ = vectorData.withUnsafeBytes { bytes in
                sqlite3_bind_blob(stmt, 17, bytes.baseAddress, Int32(vectorData.count), sqliteTransient)
            }
        } else {
            sqlite3_bind_null(stmt, 17)
        }

        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw lastError("step upsert todo")
        }
    }

    public func listTodos(status: TodoStatus? = nil, limit: Int = 200) -> [TodoItem] {
        lock.lock()
        defer { lock.unlock() }

        let columns = "id, title, notes, status, due_hint, source_kind, source_excerpt, tags_json, reminder_identifier, created_at, updated_at, due_date, owner, confidence, source_app, suggested_complete"
        let sql: String
        if status != nil {
            sql = """
            SELECT \(columns)
            FROM todos
            WHERE status = ?
            ORDER BY updated_at DESC
            LIMIT ?;
            """
        } else {
            sql = """
            SELECT \(columns)
            FROM todos
            ORDER BY updated_at DESC
            LIMIT ?;
            """
        }

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }

        if let status {
            bindText(stmt, index: 1, value: status.rawValue)
            sqlite3_bind_int(stmt, 2, Int32(limit))
        } else {
            sqlite3_bind_int(stmt, 1, Int32(limit))
        }

        var todos: [TodoItem] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let item = readTodoRow(stmt) {
                todos.append(item)
            }
        }
        return todos
    }

    /// Zero-copy SIMD cosine similarity lookup across open (`suggested` / `active`) todos (<0.5ms).
    public func findSimilarOpenTodo(title: String, threshold: Double = 0.82) -> TodoItem? {
        let queryVec = embedder.embed(title)
        guard !queryVec.isEmpty else { return nil }

        lock.lock()
        defer { lock.unlock() }

        let sql = """
        SELECT id, title, notes, status, due_hint, source_kind, source_excerpt, tags_json, reminder_identifier, created_at, updated_at, due_date, owner, confidence, source_app, suggested_complete, embedding
        FROM todos
        WHERE status IN ('suggested', 'active')
        ORDER BY updated_at DESC
        LIMIT 250;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }

        var bestMatch: TodoItem?
        var bestScore = threshold

        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let item = readTodoRow(stmt),
                  let blobPtr = sqlite3_column_blob(stmt, 16) else { continue }
            let blobLen = Int(sqlite3_column_bytes(stmt, 16))
            let sim = LocalEmbeddingService.cosineSimilarity(
                query: queryVec,
                rawBytes: blobPtr,
                byteCount: blobLen
            )
            if sim >= bestScore {
                bestScore = sim
                bestMatch = item
            }
        }
        return bestMatch
    }

    public func deleteTodo(id: UUID) throws {
        lock.lock()
        defer { lock.unlock() }

        let sql = "DELETE FROM todos WHERE id = ?;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw lastError("prepare delete todo")
        }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: id.uuidString)
        _ = sqlite3_step(stmt)
    }

    // MARK: - SQLite Helpers

    private func deleteFTSRowUnlocked(docID: String) throws {
        let sql = "DELETE FROM memory_fts WHERE doc_id = ?;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw lastError("prepare delete fts")
        }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: docID)
        _ = sqlite3_step(stmt)
    }

    private func queryFTSScoresUnlocked(tokens: [String]) -> [String: Double] {
        guard !tokens.isEmpty else { return [:] }
        // Prefix-match safe FTS5 OR expression: `"tok1"* OR "tok2"*`
        let ftsExpr = tokens
            .prefix(8)
            .map { token -> String in
                let safe = token.replacingOccurrences(of: "\"", with: "")
                return "\"\(safe)\"*"
            }
            .joined(separator: " OR ")

        let sql = "SELECT doc_id, bm25(memory_fts) FROM memory_fts WHERE memory_fts MATCH ? LIMIT 100;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [:] }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: ftsExpr)

        var scores: [String: Double] = [:]
        while sqlite3_step(stmt) == SQLITE_ROW {
            let docID = readText(stmt, index: 0)
            let bm25 = sqlite3_column_double(stmt, 1) // more negative = better in SQLite FTS5
            let normalized = 1.0 / (1.0 + exp(bm25 * 0.25))
            scores[docID] = max(0.35, min(1.0, normalized))
        }
        return scores
    }

    private func execute(_ sql: String) throws {
        var errMsg: UnsafeMutablePointer<CChar>?
        let status = sqlite3_exec(db, sql, nil, nil, &errMsg)
        if status != SQLITE_OK {
            let message = errMsg.map { String(cString: $0) } ?? "SQLite error \(status)"
            if let errMsg { sqlite3_free(errMsg) }
            throw NSError(domain: "MemoryStore", code: Int(status), userInfo: [NSLocalizedDescriptionKey: message])
        }
    }

    private func lastError(_ context: String) -> NSError {
        let message = db.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "Unknown SQLite error"
        return NSError(
            domain: "MemoryStore",
            code: Int(sqlite3_errcode(db)),
            userInfo: [NSLocalizedDescriptionKey: "\(context): \(message)"]
        )
    }

    private func bindText(_ stmt: OpaquePointer?, index: Int32, value: String) {
        sqlite3_bind_text(stmt, index, value, -1, sqliteTransient)
    }

    private func bindOptionalText(_ stmt: OpaquePointer?, index: Int32, value: String?) {
        if let value {
            sqlite3_bind_text(stmt, index, value, -1, sqliteTransient)
        } else {
            sqlite3_bind_null(stmt, index)
        }
    }

    private func readText(_ stmt: OpaquePointer?, index: Int32) -> String {
        guard let cStr = sqlite3_column_text(stmt, index) else { return "" }
        return String(cString: cStr)
    }

    private func readOptionalText(_ stmt: OpaquePointer?, index: Int32) -> String? {
        guard sqlite3_column_type(stmt, index) != SQLITE_NULL,
              let cStr = sqlite3_column_text(stmt, index) else {
            return nil
        }
        return String(cString: cStr)
    }

    private func readDocumentRow(_ stmt: OpaquePointer?) -> MemoryDocument? {
        let id = readText(stmt, index: 0)
        guard let kind = MemoryDocumentKind(rawValue: readText(stmt, index: 1)) else { return nil }
        let title = readText(stmt, index: 2)
        let body = readText(stmt, index: 3)
        let tags = decodeStringArray(readText(stmt, index: 4))
        let filePath = readOptionalText(stmt, index: 5)
        let sourceApp = readOptionalText(stmt, index: 6)
        let createdAt = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 7))
        return MemoryDocument(
            id: id,
            kind: kind,
            title: title,
            body: body,
            tags: tags,
            filePath: filePath,
            sourceApp: sourceApp,
            createdAt: createdAt
        )
    }

    private func readTodoRow(_ stmt: OpaquePointer?) -> TodoItem? {
        guard let id = UUID(uuidString: readText(stmt, index: 0)) else { return nil }
        let title = readText(stmt, index: 1)
        let notes = readOptionalText(stmt, index: 2)
        let status = TodoStatus(rawValue: readText(stmt, index: 3)) ?? .suggested
        let dueHint = readOptionalText(stmt, index: 4)
        let sourceKind = MemoryDocumentKind(rawValue: readText(stmt, index: 5)) ?? .thought
        let sourceExcerpt = readOptionalText(stmt, index: 6)
        let tags = decodeStringArray(readText(stmt, index: 7))
        let reminderID = readOptionalText(stmt, index: 8)
        let createdAt = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 9))
        let updatedAt = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 10))
        let dueDate: Date? = sqlite3_column_type(stmt, 11) != SQLITE_NULL
            ? Date(timeIntervalSince1970: sqlite3_column_double(stmt, 11))
            : nil
        let owner = readOptionalText(stmt, index: 12).flatMap(TodoOwner.init(rawValue:)) ?? .me
        let confidence: Double? = sqlite3_column_type(stmt, 13) != SQLITE_NULL
            ? sqlite3_column_double(stmt, 13)
            : nil
        let sourceApp = readOptionalText(stmt, index: 14)
        let suggestedComplete = sqlite3_column_int(stmt, 15) != 0

        return TodoItem(
            id: id,
            title: title,
            notes: notes,
            status: status,
            dueHint: dueHint,
            dueDate: dueDate,
            owner: owner,
            confidence: confidence,
            sourceKind: sourceKind,
            sourceExcerpt: sourceExcerpt,
            sourceApp: sourceApp,
            suggestedComplete: suggestedComplete,
            tags: tags,
            reminderIdentifier: reminderID,
            createdAt: createdAt,
            updatedAt: updatedAt
        )
    }

    private func encodeStringArray(_ items: [String]) -> String {
        guard let data = try? JSONEncoder().encode(items),
              let json = String(data: data, encoding: .utf8) else {
            return "[]"
        }
        return json
    }

    private func decodeStringArray(_ json: String) -> [String] {
        guard let data = json.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([String].self, from: data) else {
            return []
        }
        return decoded
    }
}
