import SwiftUI

struct AgentsPluginsView: View {
    @EnvironmentObject private var container: AppContainer
    @EnvironmentObject private var skills: SkillPackService
    private let appearance = DeckAppearance()
    @State private var segment = 0
    @State private var showNewAgentSheet = false
    @State private var showNewPluginSheet = false
    @State private var showNewSkillSheet = false
    @State private var showImportSheet = false
    @State private var importJSON = ""
    @State private var importError: String?

    @State private var pipPackageInput = ""
    @State private var pipStatusMessage = ""
    @State private var isInstallingPip = false
    @State private var installedPipList: [(name: String, version: String)] = []

    var body: some View {
        VStack(spacing: 0) {
            Picker("Mục", selection: $segment) {
                Text("Kho gói").tag(0)
                Text("PyPI").tag(1)
                Text("Trợ lý AI").tag(2)
                Text("Kỹ năng").tag(3)
                Text("JS").tag(4)
            }
            .pickerStyle(.segmented)
            .padding(10)

            switch segment {
            case 0: catalogList
            case 1: pipManagerView
            case 2: agentsList
            case 3: skillsList
            default: pluginsList
            }
        }
        .scrollContentBackground(.hidden)
        .background(appearance.background)
        .navigationTitle("Gói công cụ & Kỹ năng AI")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            refreshPip()
            skills.reload()
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Create Custom SKILL.md", systemImage: "doc.badge.gearshape") {
                        showNewSkillSheet = true
                    }
                    Button("Create Custom AI Agent", systemImage: "cpu") {
                        showNewAgentSheet = true
                    }
                    Button("Create JS Tool Plugin", systemImage: "chevron.left.forwardslash.chevron.right") {
                        showNewPluginSheet = true
                    }
                    Button("Import JSON Manifest", systemImage: "square.and.arrow.down") {
                        showImportSheet = true
                    }
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .foregroundStyle(appearance.accent)
                }
            }
        }
        .sheet(isPresented: $showNewSkillSheet) {
            NewSkillSheet { id, name, summary, body in
                try? skills.upsertSkill(id: id, name: name, summary: summary, targetAgents: ["codex", "agy", "agent-operator"], body: body)
            }
        }
        .sheet(isPresented: $showNewAgentSheet) {
            NewAgentSheet { profile in
                container.upsertAgent(profile)
                container.activateAgent(profile.id)
            }
        }
        .sheet(isPresented: $showNewPluginSheet) {
            NewJSPluginSheet { plugin in
                container.upsertPlugin(plugin)
            }
        }
        .sheet(isPresented: $showImportSheet) {
            NavigationStack {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Paste an AgentProfile or JSToolPlugin JSON manifest:")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextEditor(text: $importJSON)
                        .font(.system(size: 12, design: .monospaced))
                        .padding(8)
                        .background(Color(white: 0.1))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    if let err = importError {
                        Text(err).font(.caption).foregroundStyle(.red)
                    }
                }
                .padding()
                .navigationTitle("Import Manifest")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { showImportSheet = false }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Install") { installFromJSON() }
                    }
                }
            }
        }
    }

    private var catalogList: some View {
        List {
            Section("Built-in Package Catalog (`pkg install`)") {
                ForEach(TermuxShellEngine.builtInCatalog) { pkg in
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: iconForCategory(pkg.category))
                            .foregroundStyle(colorForCategory(pkg.category))
                            .font(.title3)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(pkg.name)
                                    .font(.system(size: 14, weight: .bold, design: .monospaced))
                                Text(pkg.category)
                                    .font(.caption2)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(appearance.background)
                                    .clipShape(Capsule())
                            }
                            Text(pkg.summary)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(isInstalled(pkg) ? "Installed" : "Install") {
                            installCatalogPackage(pkg)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(isInstalled(pkg) ? .gray : appearance.accent)
                        .disabled(isInstalled(pkg) || isInstallingPip)
                    }
                    .padding(.vertical, 4)
                    .listRowBackground(appearance.panel)
                }
            }
            if !pipStatusMessage.isEmpty {
                Section("Package Output") {
                    Text(pipStatusMessage)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(appearance.accent)
                }
            }
        }
    }

    private var pipManagerView: some View {
        List {
            Section("Install Pure-Python Package from PyPI") {
                HStack {
                    TextField("e.g. requests, pyyaml, rich, beautifulsoup4", text: $pipPackageInput)
                        .font(.system(size: 13, design: .monospaced))
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    Button(isInstallingPip ? "..." : "Install") {
                        let spec = pipPackageInput.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !spec.isEmpty else { return }
                        isInstallingPip = true
                        pipStatusMessage = "Downloading \(spec) from PyPI..."
                        Task {
                            let res = await container.pythonRuntime.pipInstall(specs: spec.split(separator: " ").map(String.init))
                            pipStatusMessage = res.output
                            isInstallingPip = false
                            pipPackageInput = ""
                            refreshPip()
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(appearance.accent)
                    .disabled(isInstallingPip || pipPackageInput.trimmingCharacters(in: .whitespaces).isEmpty)
                }

                if !pipStatusMessage.isEmpty {
                    Text(pipStatusMessage)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }

            Section("Installed in site-packages (\(installedPipList.count))") {
                if installedPipList.isEmpty {
                    Text("No third-party PyPI packages installed yet. CPython 3.13 stdlib (json, sqlite3, urllib, asyncio, zipfile, re, etc.) is built in.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(installedPipList, id: \.name) { pkg in
                        HStack {
                            Text(pkg.name)
                                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                            Spacer()
                            Text(pkg.version)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        .swipeActions {
                            Button("Uninstall", role: .destructive) {
                                Task {
                                    let result = await container.pythonRuntime.pipUninstall(pkg.name)
                                    pipStatusMessage = result.output
                                    refreshPip()
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private var agentsList: some View {
        List {
            ForEach(container.agents) { agent in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Image(systemName: agent.icon)
                            .foregroundStyle(agent.id == "agy" ? appearance.info : appearance.accent)
                        Text(agent.name)
                            .font(.headline)
                            .foregroundStyle(appearance.text)
                        Spacer()
                        if container.selectedAgentID == agent.id {
                            Text("ACTIVE")
                                .font(.caption2.bold())
                                .foregroundStyle(.black)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(appearance.accent)
                                .clipShape(Capsule())
                        } else {
                            Button("Activate") {
                                container.activateAgent(agent.id)
                            }
                            .buttonStyle(.bordered)
                            .tint(appearance.accent)
                        }
                    }
                    Text(agent.role)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("cli: \(agent.id) · provider: \(agent.providerID) · tools: \(agent.enabledTools.count)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
                .listRowBackground(appearance.panel)
                .swipeActions {
                    if !agent.isBuiltIn {
                        Button("Delete", role: .destructive) {
                            container.deleteAgent(id: agent.id)
                        }
                    }
                }
            }
        }
    }

    private var skillsList: some View {
        let active = container.activeAgent
        let activeSkills = Set(active.resolvedSkillIDs)
        return List {
            Section("SKILL.md Packs (Active on \(active.name))") {
                ForEach(skills.skills) { skill in
                    let isEnabled = activeSkills.contains(skill.id)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(skill.name)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(appearance.text)
                            Spacer()
                            Toggle("", isOn: Binding(
                                get: { isEnabled },
                                set: { enable in
                                    var updated = active
                                    var list = updated.resolvedSkillIDs
                                    if enable && !list.contains(skill.id) { list.append(skill.id) }
                                    else if !enable { list.removeAll { $0 == skill.id } }
                                    updated.enabledSkillIDs = list
                                    container.upsertAgent(updated)
                                }
                            ))
                            .labelsHidden()
                        }
                        Text(skill.summary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(skill.filePath + (skill.isBuiltIn ? " · Built-in" : " · Custom"))
                            .font(.caption2.monospaced())
                            .foregroundStyle(appearance.info)
                    }
                    .padding(.vertical, 4)
                    .listRowBackground(appearance.panel)
                    .swipeActions {
                        if !skill.isBuiltIn {
                            Button("Delete", role: .destructive) {
                                try? skills.deleteSkill(id: skill.id)
                            }
                        }
                    }
                }
            }
        }
    }

    private var pluginsList: some View {
        List {
            ForEach(container.plugins) { plugin in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(plugin.name)
                            .font(.system(size: 14, weight: .bold, design: .monospaced))
                            .foregroundStyle(.cyan)
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { plugin.isEnabled },
                            set: { _ in container.togglePlugin(id: plugin.id) }
                        ))
                        .labelsHidden()
                    }
                    Text(plugin.description)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("v\(plugin.version) · callable in Terminal, Codex, and AGY")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
                .swipeActions {
                    Button("Remove", role: .destructive) {
                        container.deletePlugin(id: plugin.id)
                    }
                }
            }
        }
    }

    private func iconForCategory(_ cat: String) -> String {
        switch cat {
        case "ai-agent": return "cpu.fill"
        case "pip-bundle": return "shippingbox.fill"
        default: return "terminal.fill"
        }
    }

    private func colorForCategory(_ cat: String) -> Color {
        switch cat {
        case "ai-agent": return .green
        case "pip-bundle": return .yellow
        default: return .cyan
        }
    }

    private func refreshPip() {
        installedPipList = container.pythonRuntime.pipList()
    }

    private func isInstalled(_ pkg: CatalogPackage) -> Bool {
        switch pkg.kind {
        case .jsPlugin(let p):
            return container.plugins.contains(where: { $0.name == p.name || $0.id == p.id })
        case .agentProfile(let a):
            return container.agents.contains(where: { $0.id == a.id })
        case .pipBundle(let pkgs):
            let installedNames = Set(installedPipList.map { $0.name.lowercased() })
            return pkgs.allSatisfy { installedNames.contains($0.lowercased()) }
        }
    }

    private func installCatalogPackage(_ pkg: CatalogPackage) {
        switch pkg.kind {
        case .jsPlugin(let p):
            container.upsertPlugin(p)
        case .agentProfile(let a):
            container.upsertAgent(a)
        case .pipBundle(let pkgs):
            isInstallingPip = true
            pipStatusMessage = "Installing \(pkgs.joined(separator: ", ")) from PyPI..."
            Task {
                let res = await container.pythonRuntime.pipInstall(specs: pkgs)
                pipStatusMessage = res.output
                isInstallingPip = false
                refreshPip()
            }
        }
    }

    private func installFromJSON() {
        let data = Data(importJSON.utf8)
        let decoder = JSONDecoder()
        if let plugin = try? decoder.decode(JSToolPlugin.self, from: data) {
            container.upsertPlugin(plugin)
            showImportSheet = false
            importJSON = ""
            importError = nil
            return
        }
        if let agent = try? decoder.decode(AgentProfile.self, from: data) {
            container.upsertAgent(agent)
            showImportSheet = false
            importJSON = ""
            importError = nil
            return
        }
        importError = "JSON does not match AgentProfile or JSToolPlugin schema."
    }
}

struct NewAgentSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var container: AppContainer

    @State private var name = ""
    @State private var role = "Custom Autonomous Agent"
    @State private var providerID = "openai"
    @State private var modelOverride = ""
    @State private var systemPrompt = "You are a helpful local AI coding agent with Python 3.13, pip, shell, git, file editing, HTTP, and JS tools."
    @State private var maxSteps = 12

    let onSave: (AgentProfile) -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section("Identity") {
                    TextField("Agent Name (e.g. Research Bot)", text: $name)
                    TextField("Role", text: $role)
                }
                Section("Model Backend") {
                    Picker("Provider", selection: $providerID) {
                        ForEach(container.providers) { p in
                            Text(p.name).tag(p.id)
                        }
                    }
                    TextField("Model Override (optional)", text: $modelOverride)
                    Stepper("Max Tool Steps: \(maxSteps)", value: $maxSteps, in: 1...24)
                }
                Section("System Prompt") {
                    TextEditor(text: $systemPrompt)
                        .frame(minHeight: 120)
                }
            }
            .navigationTitle("Install AI Agent")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Install") {
                        let slug = name.lowercased().replacingOccurrences(of: " ", with: "-")
                        let idSuffix = slug.isEmpty ? String(UUID().uuidString.prefix(6)) : slug
                        let profile = AgentProfile(
                            id: "agent-\(idSuffix)",
                            name: name.isEmpty ? "Custom Agent" : name,
                            role: role,
                            icon: "sparkles",
                            systemPrompt: systemPrompt,
                            providerID: providerID,
                            modelOverride: modelOverride,
                            enabledTools: AgentProfile.fullDeveloperTools,
                            temperature: 0.25,
                            maxSteps: maxSteps,
                            isBuiltIn: false
                        )
                        onSave(profile)
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}

struct NewJSPluginSheet: View {
    @Environment(\.dismiss) private var dismiss

    @State private var name = "my_tool"
    @State private var description = "Custom JavaScriptCore tool"
    @State private var script = """
    function run(args, ctx) {
      ctx.log("Running custom plugin at " + ctx.nowISO());
      return JSON.stringify({ ok: true, received: args });
    }
    """

    let onSave: (JSToolPlugin) -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section("Plugin Metadata") {
                    TextField("Command / Tool Name (snake_case)", text: $name)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    TextField("Description (shown to AI Agents)", text: $description)
                }
                Section("JavaScriptCore Entry: function run(args, ctx)") {
                    TextEditor(text: $script)
                        .font(.system(size: 12, design: .monospaced))
                        .frame(minHeight: 180)
                }
            }
            .navigationTitle("New JS Plugin")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
                            .replacingOccurrences(of: " ", with: "_")
                        let plugin = JSToolPlugin(
                            id: "plugin-\(UUID().uuidString.prefix(8))",
                            name: cleanName.isEmpty ? "custom_js_tool" : cleanName,
                            description: description,
                            parameters: [
                                ToolParameterSpec(name: "input", type: "string", description: "Optional input string", required: false)
                            ],
                            script: script,
                            isEnabled: true,
                            version: "1.0.0"
                        )
                        onSave(plugin)
                        dismiss()
                    }
                }
            }
        }
    }
}

struct NewSkillSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var slug = "my-custom-skill"
    @State private var name = "Custom Capability"
    @State private var summary = "Workspace workflow and verification skill"
    @State private var markdownBody = "# Custom Skill\n1. Inspect workspace first.\n2. Verify outputs cleanly.\n"

    let onSave: (String, String, String, String) -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section("Skill Metadata") {
                    TextField("Skill Slug ID", text: $slug)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    TextField("Display Name", text: $name)
                    TextField("Summary", text: $summary)
                }
                Section("SKILL.md Instructions") {
                    TextEditor(text: $markdownBody)
                        .font(.system(size: 12, design: .monospaced))
                        .frame(minHeight: 180)
                }
            }
            .navigationTitle("New SKILL.md Pack")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        onSave(slug, name, summary, markdownBody)
                        dismiss()
                    }
                }
            }
        }
    }
}
