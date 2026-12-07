import Foundation
import Combine

struct AgentSkill: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var summary: String
    var targetAgents: [String]
    var body: String
    var isBuiltIn: Bool
    var filePath: String
}

@MainActor
final class SkillPackService: ObservableObject {
    @Published private(set) var skills: [AgentSkill] = []
    private let workspace: WorkspaceStore
    private let metaFile = ".agentdeck/skills_index.json"

    init(workspace: WorkspaceStore) {
        self.workspace = workspace
        materializeDefaultsIfMissing()
        reload()
    }

    func reload() {
        var loaded = workspace.loadJSON([AgentSkill].self, fileName: metaFile) ?? Self.builtInSkills
        for def in Self.builtInSkills where !loaded.contains(where: { $0.id == def.id }) {
            loaded.insert(def, at: 0)
        }
        // Sync Markdown body from disk SKILL.md if edited by user or agent
        for idx in loaded.indices {
            if let text = try? workspace.readFile(loaded[idx].filePath), !text.isEmpty {
                loaded[idx].body = text
            }
        }
        // Discover custom SKILL.md folders created directly by shell/agent
        if let items = try? workspace.listFiles(in: ".agentdeck/skills") {
            let folderIDs = Set(items.filter(\.isDirectory).map { URL(fileURLWithPath: $0.relativePath).lastPathComponent })
            for id in folderIDs.sorted() where !loaded.contains(where: { $0.id == id }) {
                let relPath = ".agentdeck/skills/\(id)/SKILL.md"
                if let text = try? workspace.readFile(relPath), !text.isEmpty {
                    let firstHeading = text.split(separator: "\n").first.map(String.init) ?? id
                    let cleanName = firstHeading.trimmingCharacters(in: CharacterSet(charactersIn: "# ")).trimmingCharacters(in: .whitespaces)
                    loaded.append(AgentSkill(
                        id: id,
                        name: cleanName.isEmpty ? id : cleanName,
                        summary: "Workspace SKILL.md pack",
                        targetAgents: ["codex", "agy", "agent-operator"],
                        body: text,
                        isBuiltIn: false,
                        filePath: relPath
                    ))
                }
            }
        }
        skills = loaded
        workspace.saveJSON(skills, fileName: metaFile)
    }

    func skill(id: String) -> AgentSkill? {
        skills.first(where: { $0.id == id })
    }

    func upsertSkill(id: String, name: String, summary: String, targetAgents: [String], body: String) throws {
        let slug = id.lowercased()
            .replacingOccurrences(of: " ", with: "-")
            .filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        guard !slug.isEmpty else { throw WorkspaceError.invalidPath }
        let relPath = ".agentdeck/skills/\(slug)/SKILL.md"
        try workspace.writeFile(relPath, content: body)
        let existingBuiltIn = skills.first(where: { $0.id == slug })?.isBuiltIn ?? false
        let entry = AgentSkill(
            id: slug,
            name: name.isEmpty ? slug : name,
            summary: summary.isEmpty ? "Custom Skill" : summary,
            targetAgents: targetAgents.isEmpty ? ["codex", "agy", "agent-operator"] : targetAgents,
            body: body,
            isBuiltIn: existingBuiltIn,
            filePath: relPath
        )
        if let idx = skills.firstIndex(where: { $0.id == slug }) {
            skills[idx] = entry
        } else {
            skills.append(entry)
        }
        workspace.saveJSON(skills, fileName: metaFile)
    }

    func deleteSkill(id: String) throws {
        guard let target = skills.first(where: { $0.id == id }), !target.isBuiltIn else { return }
        try? workspace.deleteFile(".agentdeck/skills/\(id)")
        skills.removeAll { $0.id == id }
        workspace.saveJSON(skills, fileName: metaFile)
    }

    func composedPrompt(for agent: AgentProfile) -> String {
        let enabledIDs = Set(agent.resolvedSkillIDs)
        let active = skills.filter { enabledIDs.contains($0.id) }
        guard !active.isEmpty else { return "" }
        let blocks = active.map { skill in
            let clipped = String(skill.body.prefix(1_800))
            return "## Skill: \(skill.name) (`\(skill.id)`)\n\(clipped)"
        }
        return "\n[Loaded SKILL.md Capabilities]\n" + blocks.joined(separator: "\n\n")
    }

    private func materializeDefaultsIfMissing() {
        for skill in Self.builtInSkills {
            let existing = try? workspace.readFile(skill.filePath)
            if existing == nil || existing?.isEmpty == true {
                try? workspace.writeFile(skill.filePath, content: skill.body)
            }
        }
    }

    static let builtInSkills: [AgentSkill] = [
        AgentSkill(
            id: "agy-architect",
            name: "AGY Deep Reasoner & Planner",
            summary: "Multi-step verification, dependency tracing, and strict evidence reporting for Gemini/AGY.",
            targetAgents: ["agy"],
            body: """
            # AGY Architect Skill
            1. Locate exact files via `glob_files` / `grep_search` before reading or editing.
            2. Summarize evidence directly observed from files, Python execution, or shell checks. Never invent outputs.
            3. After any edit, run concrete checks (`run_python`, `sh`, or `run_self_test`) and log regressions via `export_fix_report`.
            """,
            isBuiltIn: true,
            filePath: ".agentdeck/skills/agy-architect/SKILL.md"
        ),
        AgentSkill(
            id: "codex-patch-engineer",
            name: "Codex Patch & Verification Engineer",
            summary: "Surgical edits via edit_file, local git diff checks, and zero-stub code quality for Codex.",
            targetAgents: ["codex"],
            body: """
            # Codex Patch Engineer Skill
            1. Prefer `edit_file` for targeted diffs rather than rewriting whole files blindly.
            2. Keep helpers modular, avoid duplicate code paths, and verify syntax + behavior with `run_python` or `sh`.
            3. Track workspace changes with `git status` / `git diff` inside `sh`.
            """,
            isBuiltIn: true,
            filePath: ".agentdeck/skills/codex-patch-engineer/SKILL.md"
        ),
        AgentSkill(
            id: "ios-self-tester",
            name: "iOS Self-Test & Bug Report Loop",
            summary: "Executes SelfTestRunner, inspects DiagnosticsStore errors, and exports structured Markdown bug reports.",
            targetAgents: ["codex", "agy", "agent-operator"],
            body: """
            # iOS Self-Test & Telemetry Skill
            1. Run `run_self_test` to probe CPython 3.13, JavaScriptCore, HTTP parser, SQLite, Keychain, Diagnostics, and Icons.
            2. Call `read_diagnostics` to inspect recent runtime errors, crashes, or WebKit console errors.
            3. Call `export_fix_report` to generate a ready-to-share Markdown fix specification under `reports/`.
            """,
            isBuiltIn: true,
            filePath: ".agentdeck/skills/ios-self-tester/SKILL.md"
        ),
        AgentSkill(
            id: "web-researcher",
            name: "Live Web Search & Browser Automation",
            summary: "Searches live web pages with DuckDuckGo, extracts readable text, and drives the in-app WKWebView browser.",
            targetAgents: ["codex", "agy", "agent-operator"],
            body: """
            # Live Web Search & Browser Skill
            1. Use `web_search` to discover documentation, package specs, or current online answers.
            2. Use `web_fetch` to extract clean readable page text and links.
            3. Use `browser_control` (`navigate`, `eval_js`, `console_logs`, `status`) to preview sites interactively in the Web Browser tab and catch JS runtime errors.
            """,
            isBuiltIn: true,
            filePath: ".agentdeck/skills/web-researcher/SKILL.md"
        ),
        AgentSkill(
            id: "app-builder",
            name: "App & Tool Self-Authoring",
            summary: "Author JS tool plugins, custom SKILL.md packs, alternate app icons, themes, and local web servers.",
            targetAgents: ["codex", "agy", "agent-operator"],
            body: """
            # App Builder & Customization Skill
            1. Build reusable JS tool plugins via `manage_plugins` or Python tools via `write_file` + `run_python`.
            2. Customize AgentDeck UI live via `app_control` (switch icons `IconCyber`/`IconTerminal`/`IconStealth`, themes, fonts, tabs, approval policy).
            3. Host web apps with `web_server` and install CDN libraries via `web_pkg_install`.
            """,
            isBuiltIn: true,
            filePath: ".agentdeck/skills/app-builder/SKILL.md"
        )
    ]
}
