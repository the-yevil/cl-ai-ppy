import Foundation

/// A modular source of searchable commands and instant results in the unified launcher palette.
public protocol CommandProvider: Sendable {
    var id: String { get }
    var displayName: String { get }
    var icon: CommandIcon { get }
    /// Higher priority sections appear earlier when scores tie.
    var priority: Int { get }

    func warmUp() async
    func results(for query: String) async -> [CommandItem]
}

public extension CommandProvider {
    func warmUp() async {}
}
