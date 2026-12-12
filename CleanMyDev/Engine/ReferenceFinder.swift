import Foundation

/// Un endroit qui cite encore une app ou un paquet : fichier et numéro de ligne seulement.
/// Le contenu de la ligne n'est jamais gardé : ces fichiers contiennent souvent des clés d'API.
struct ConfigReference: Identifiable, Sendable, Hashable {
    var path: String
    var line: Int
    /// Le terme trouvé (chemin, identifiant ou nom de commande), jamais la ligne.
    var term: String
    var id: String { path + ":\(line):" + term }
}

/// Lecture seule des fichiers de configuration du shell et des outils d'IA (serveurs MCP), pour signaler
/// avant une désinstallation ce qui cite encore l'app ou le paquet. Rien n'est modifié ni enregistré.
enum ReferenceFinder {
    struct Term: Sendable, Hashable {
        var text: String
        /// Nom de commande : seulement en mot entier, casse comprise. Sinon (chemin, identifiant) : n'importe où, sans casse.
        var wholeWord: Bool
    }

    /// Plafond d'affichage : au-delà, « et N autres ».
    static let displayLimit = 8

    static func configFiles(home: String = Paths.home) -> [String] {
        [".zshrc", ".zprofile", ".zshenv", ".bashrc", ".bash_profile", ".profile",
         ".claude.json", ".claude/settings.json", ".cursor/mcp.json", ".codex/config.toml",
         "Library/Application Support/Claude/claude_desktop_config.json",
         "Library/Application Support/Code/User/mcp.json"].map { home + "/" + $0 }
    }

    /// Mots trop courants dans ces fichiers pour désigner une app ou une commande à eux seuls.
    static let genericWords: Set<String> = AppUninstaller.genericNames.union([
        "code", "open", "export", "path", "alias", "source", "echo", "bin", "usr", "local", "home", "opt", "true",
        "false", "null", "command", "args", "env", "type", "name", "server", "servers", "config", "test", "node",
    ])

    static func isUsableWord(_ word: String) -> Bool {
        word.count >= 4 && !genericWords.contains(word.lowercased())
    }

    /// Termes d'une app : son chemin, son identifiant de bundle, le nom de son exécutable en mot entier.
    static func terms(for app: InstalledApp) -> [Term] {
        var terms = [Term(text: app.path, wholeWord: false), Term(text: app.bundleID, wholeWord: false)]
        // L'exécutable (« Cursor ») et sa forme de commande en minuscules (« cursor »), chacun à la casse près.
        if let exec = app.executable, isUsableWord(exec) {
            for word in Set([exec, exec.lowercased()]).sorted() { terms.append(Term(text: word, wholeWord: true)) }
        }
        return terms
    }

    /// Termes d'un paquet Homebrew : ses chemins dans Homebrew et son nom en mot entier.
    static func terms(forPackage name: String, isCask: Bool) -> [Term] {
        var terms: [Term] = []
        for prefix in ["/opt/homebrew", "/usr/local"] {
            for dir in isCask ? ["Caskroom"] : ["Cellar", "opt"] {
                terms.append(Term(text: prefix + "/" + dir + "/" + name + "/", wholeWord: false))
            }
        }
        if isUsableWord(name) { terms.append(Term(text: name, wholeWord: true)) }
        return terms
    }

    /// Lignes qui citent un des termes. Lignes commentées (# ou //) ignorées. Une ligne n'est signalée qu'une fois.
    static func find(_ terms: [Term], in files: [String]) -> [ConfigReference] {
        var found: [ConfigReference] = []
        for file in files where !Paths.isDirectory(file) {
            // Fichiers de réglages : au-delà de 50 Mo, ce n'est plus un fichier de configuration.
            guard let size = (try? FileManager.default.attributesOfItem(atPath: file))?[.size] as? Int, size < 50_000_000,
                  let data = FileManager.default.contents(atPath: file) else { continue }
            let text = String(decoding: data, as: UTF8.self)
            var number = 0
            text.enumerateLines { line, _ in
                number += 1
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("#") || trimmed.hasPrefix("//") { return }
                if let term = terms.first(where: { matches($0, in: line) }) {
                    found.append(ConfigReference(path: file, line: number, term: term.text))
                }
            }
        }
        return found
    }

    static func matches(_ term: Term, in line: String) -> Bool {
        guard term.wholeWord else { return line.range(of: term.text, options: .caseInsensitive) != nil }
        var start = line.startIndex
        // Nom de commande : sensible à la casse, comme le shell (« Cursor » l'app, « cursor » la commande).
        while let range = line.range(of: term.text, range: start..<line.endIndex) {
            let before = range.lowerBound > line.startIndex ? line[line.index(before: range.lowerBound)] : nil
            let after = range.upperBound < line.endIndex ? line[range.upperBound] : nil
            if !isWordCharacter(before) && !isWordCharacter(after) { return true }
            start = range.upperBound
        }
        return false
    }

    /// Lettres, chiffres, « _ », « - » et « . » prolongent un nom de commande (ex. « gh » dans « ghost », « node-gyp »).
    private static func isWordCharacter(_ c: Character?) -> Bool {
        guard let c else { return false }
        return c.isLetter || c.isNumber || c == "_" || c == "-" || c == "."
    }
}
