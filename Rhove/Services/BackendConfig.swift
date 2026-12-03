import Foundation

/// Academic copy defaults to local demo; configure only an authorized separate backend.
enum BackendConfig {
    static let hosted: SupabaseConfig? = {
        let env = ProcessInfo.processInfo.environment
        guard let rawURL = env["RHOVE_SUPABASE_URL"], let url = URL(string: rawURL),
              let key = env["RHOVE_SUPABASE_PUBLISHABLE_KEY"], !key.isEmpty else { return nil }
        return SupabaseConfig(url: url, publishableKey: key)
    }()
    static let localDemoArgument = "-RhoveLocalDemo"
}
