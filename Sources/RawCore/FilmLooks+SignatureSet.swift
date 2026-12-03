import Foundation

/// MORO Signature Set is loaded from the bundled JSON catalog; render definitions are not duplicated in Swift.
public enum FilmLooksSignatureSet {
    public typealias Entry = (name: String, summary: String, spec: LookSpec, intensity: Float, finish: FilmFinish, minSkin: Float?)
    private static let loaded: FilmLookCatalog = {
        do { return try FilmLookCatalog.loadBundled() }
        catch { preconditionFailure("Cannot load MORO Signature catalog: \\(error)") }
    }()
    public static var catalog: FilmLookCatalog { loaded }
    public static var names: [String] { loaded.lookOrder }
    public static var reusedSources: [String: String] {
        Dictionary(uniqueKeysWithValues: loaded.looks.compactMap { key, value in value.sourceLookId.map { (key, $0) } })
    }
    public static var looks: [Entry] {
        loaded.lookOrder.compactMap { id in
            guard let look = loaded.looks[id] else { return nil }
            return (id, look.summary, look.spec, look.intensity, look.finish, look.minSkinProtection)
        }
    }
    public static var stocks: [FilmStock] { loaded.lookOrder.compactMap { loaded.stock(forLook: $0) } }
}
