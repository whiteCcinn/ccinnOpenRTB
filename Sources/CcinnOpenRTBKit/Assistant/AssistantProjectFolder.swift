import Foundation

/// The one folder the user may let the assistant read, per conversation: source code to explain an ad with. Read only:
/// Claude's Read, Grep and Glob, confined to that folder — no shell, no web, no MCP server.
///
/// Codex is never given one: it reads files with its shell, and its read-only sandbox reads the whole disk.
public enum AssistantProjectFolder {
    /// The tools a question with a folder may use; without one, none.
    public static let tools = ["Read", "Grep", "Glob"]

    public static func isOffered(by provider: AssistantProvider) -> Bool { provider == .claude }

    /// Why `path` is not given to the assistant; `nil`: it may be.
    public static func problem(_ path: String, home: String = NSHomeDirectory()) -> String? {
        let url = URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL
        let folder = normalized(url.path), home = normalized(URL(fileURLWithPath: home).resolvingSymlinksInPath().standardizedFileURL.path)
        var isDirectory: ObjCBool = false
        guard path.hasPrefix("/"), FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else { return "There is no such folder." }
        if home == folder || home.hasPrefix(folder == "/" ? "/" : folder + "/") { return "This folder holds your whole home folder. Choose the project's own folder." }
        let systemFolders = ["/System", "/Library", "/private", "/etc", "/var", "/usr", "/bin", "/sbin", "/Volumes", "/Users", "/Applications", "/opt", "/dev"]
        if systemFolders.contains(folder) { return "This is a system folder. Choose the project's own folder." }
        if folder.hasPrefix(home + "/") {
            let first = folder.dropFirst(home.count + 1).prefix { $0 != "/" }
            // Keys, tokens, mail, other programs' data.
            if first.hasPrefix(".") || first == "Library" { return "This folder holds settings and secrets of other programs. Choose a project's folder." }
            if ["Desktop", "Documents", "Downloads"].contains(folder.dropFirst(home.count + 1)) { return "This folder holds everything you keep there. Choose the project's own folder in it." }
        }
        return nil
    }

    private static func normalized(_ path: String) -> String {
        // `/var` and `/tmp` are links into `/private`; either spelling is the same folder.
        path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }
}
