import Darwin
import Foundation

/// Only the internal disk (the one with the home folder) is ever matched.
/// Turns rule patterns into paths, and checks a path against its rule again before it is deleted.
struct Matcher: Sendable {
    let variables: [String: String]
    var home: String { variables["~"]! }

    init(home: String = NSHomeDirectory(), variables: [String: String] = Matcher.systemFolders()) {
        self.variables = variables.merging(["~": home]) { $1 }
    }

    static func systemFolders() -> [String: String] {
        let xcode = "/Library/Developer/Xcode/"
        func custom(_ key: String, _ standard: String) -> String {
            let value = CFPreferencesCopyAppValue(key as CFString, "com.apple.dt.Xcode" as CFString) as? String
            guard let value, value.hasPrefix("/"), value.split(separator: "/").count >= 3 else {
                return NSHomeDirectory() + xcode + standard
            }
            return value
        }
        return customFolders().merging(["$CACHE": userFolder(_CS_DARWIN_USER_CACHE_DIR),
                "$DERIVED": custom("IDECustomDerivedDataLocation", "DerivedData"),
                "$ARCHIVES": custom("IDECustomDistributionArchivesLocation", "Archives")]) { $1 }
    }

    /// Package tools that were moved elsewhere. An app does not get the variables of the Terminal, so the plain
    /// `NAME=folder` lines are read from the shell's files; nothing in them is run.
    static func customFolders(home: String = NSHomeDirectory(),
                              environment: [String: String] = ProcessInfo.processInfo.environment) -> [String: String] {
        let keys = ["HOMEBREW_CACHE": "$HOMEBREW", "npm_config_cache": "$NPM", "NPM_CONFIG_CACHE": "$NPM", "PIP_CACHE_DIR": "$PIP",
                    "UV_CACHE_DIR": "$UV", "CARGO_HOME": "$CARGO", "GRADLE_USER_HOME": "$GRADLE", "HF_HOME": "$HF",
                    "ANDROID_HOME": "$ANDROID"]
        var values = environment.filter { keys[$0.key] != nil }
        func read(_ file: String, _ names: [String: String]) {
            guard let text = try? String(contentsOfFile: home + "/" + file, encoding: .utf8) else { return }
            for line in text.split(whereSeparator: \.isNewline) {
                guard let match = line.wholeMatch(of: /\s*(?:export\s+)?(\w+)\s*=\s*(?:"([^"]+)"|'([^']+)'|([^\s"'#;]+))\s*(?:#.*)?/),
                      let key = names[String(match.1)], let value = match.2 ?? match.3 ?? match.4 else { continue }
                values[key] = String(value)
            }
        }
        for file in [".zshenv", ".zprofile", ".zshrc", ".profile", ".bash_profile", ".bashrc"] {
            read(file, Dictionary(uniqueKeysWithValues: keys.keys.map { ($0, $0) }))
        }
        read(".npmrc", ["cache": "npm_config_cache"])
        return values.reduce(into: [:]) { result, entry in
            var path = entry.value
            for start in ["~/", "$HOME/", "${HOME}/"] where path.hasPrefix(start) { path = home + "/" + path.dropFirst(start.count) }
            while path.hasSuffix("/") { path.removeLast() }
            guard path.hasPrefix("/"), !path.contains(/[$`*?\[]/), path.split(separator: "/").count >= 3,
                  path != home, !home.hasPrefix(path + "/") else { return }
            result[keys[entry.key]!] = path
        }
    }

    static func userFolder(_ key: Int32) -> String {
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        guard confstr(key, &buffer, buffer.count) > 0,
              let real = realpath(buffer, nil) else { return "/nonexistent" }
        defer { free(real) }
        return String(cString: real)
    }

    func components(_ pattern: String) -> [String] {
        var full = pattern
        for (key, value) in variables where full == key || full.hasPrefix(key + "/") {
            full = value + full.dropFirst(key.count)
        }
        return full.split(separator: "/").map(String.init)
    }

    /// What the first wildcard of the rule stands for in `path`.
    func owner(of path: String, by rule: Rule) -> String? {
        let parts = path.split(separator: "/").map(String.init)
        for pattern in rule.patterns where Self.fits(parts, components(pattern)) {
            guard let index = components(pattern).firstIndex(where: Self.isGlob) else { continue }
            return parts[index]
        }
        return nil
    }

    private static func isGlob(_ part: String) -> Bool { part.contains("*") || part.contains("?") }

    private static func fits(_ parts: [String], _ wanted: [String]) -> Bool {
        wanted.count == parts.count && zip(wanted, parts).allSatisfy {
            $0 == $1 || (isGlob($0) && fnmatch($0, $1, 0) == 0)
        }
    }

    func paths(for rule: Rule) -> [String] {
        rule.patterns.flatMap { pattern in
            components(pattern).reduce([""]) { bases, part in
                bases.flatMap { base -> [String] in
                    guard Self.isGlob(part) else {
                        return Self.isPlain(base + "/" + part) ? [base + "/" + part] : []
                    }
                    return Self.names(in: base).filter { fnmatch(part, $0, 0) == 0 }
                        .map { base + "/" + $0 }.filter(Self.isPlain)
                }
            }
        }
        .filter { allowed($0, by: rule) }
    }

    /// True when `path` is exactly what `rule` lists, with no symlink anywhere in it.
    func verify(_ path: String, against rule: Rule) -> Bool {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).dropFirst().map(String.init)
        guard path.hasPrefix("/"), !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) else { return false }
        guard rule.patterns.contains(where: { Self.fits(parts, components($0)) }), path != home, allowed(path, by: rule) else { return false }
        var current = ""
        for part in parts {
            current += "/" + part
            guard Self.isPlain(current) else { return false }
        }
        return true
    }

    private func allowed(_ path: String, by rule: Rule) -> Bool {
        let name = (path as NSString).lastPathComponent
        if name == ".DS_Store" || name == ".localized" { return false }
        guard let disk = Disk.id(of: path), disk == Disk.id(of: home) else { return false }
        let names = [name, owner(of: path, by: rule)].compactMap(\.self)
        if rule.exclude.contains(where: { glob in names.contains { fnmatch(glob, $0, 0) == 0 } }) { return false }
        let folder = (path as NSString).deletingLastPathComponent
        guard rule.neighbours.allSatisfy({ Self.isPlain(folder + "/" + $0) }) else { return false }
        if rule.minAgeDays > 0 {
            var info = stat()
            guard lstat(path, &info) == 0 else { return false }
            let age = Date().timeIntervalSince1970 - Double(info.st_mtimespec.tv_sec)
            if age < Double(rule.minAgeDays) * 86_400 { return false }
        }
        return true
    }

    /// An existing file or folder that is not a symlink.
    static func isPlain(_ path: String) -> Bool {
        var info = stat()
        guard lstat(path, &info) == 0 else { return false }
        let type = info.st_mode & S_IFMT
        return type == S_IFDIR || type == S_IFREG
    }

    static func names(in folder: String) -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
    }
}
