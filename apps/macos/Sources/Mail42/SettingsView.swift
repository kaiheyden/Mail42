import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Einstellungen wie unter Windows: Darstellung, Startseite und Firma, Schreiben, KI, Konten,
/// Anmeldung über Microsoft und Google, Updates, Über Mail42. Jede Änderung gilt sofort.
struct SettingsView: View {
    @EnvironmentObject var app: AppModel
    @State private var accounts: [Account] = []
    @State private var oauth: [OAuthSetup] = []
    /// Was im Kern gespeichert ist; Eingaben gelten erst mit „Speichern“ (Kai, 07.12.2026).
    @State private var oauthSaved: [OAuthSetup] = []
    @State private var undoSeconds: UInt32 = 10
    @State private var updateSetup: UpdateSetup?
    @State private var updateUrl = ""
    @State private var updateStatus = ""
    @State private var updateOffered = false
    @State private var updateBusy = false
    @FocusState private var updateUrlFocused: Bool
    /// Pro-Einstellungen: aus zeigt nur das Wichtigste, ein zeigt alles (wie unter Windows).
    @State private var teamName = ""
    @ObservedObject private var weather = WeatherModel.shared
    @FocusState private var teamNameFocused: Bool
    @State private var aiSetup: AiSetup?
    @State private var aiCloudKey = ""
    @State private var aiCloudModel = ""
    @State private var aiModels: [String] = []
    @State private var aiLocalUrl = ""
    @State private var aiLocalModel = ""
    @State private var aiLocalKey = ""
    @State private var aiClaudeKey = ""
    @State private var aiHint = ""
    /// Postfach für Deep Thought: Adresse des Firmen-MCP-Servers und Schlüssel (nur auf diesem Gerät).
    @State private var mcpSetup: McpSetup?
    @State private var mcpUrl = ""
    @State private var mcpToken = ""
    @State private var mcpHint = ""
    @State private var mcpBusy = false
    @State private var mcpSigningIn = false
    @State private var mcpWithKey = false
    @State private var btSuggestions = AppCore.engine.uiState(key: "bt_suggestions") != "0"
    @State private var pro = AppCore.engine.uiState(key: "settings_pro") == "1"
    /// Welcher Bereich gerade offen ist (immer nur einer, wie bei einem Akkordeon; Kai: übersichtlich).
    @State private var openSection: String?
    @State private var briefing = AppCore.engine.uiState(key: "briefing") != "0"
    /// Stimme von Deep Thought (nur Pro): Gerät, OpenAI oder ElevenLabs.
    @State private var voiceSetup: VoiceSetup?
    @State private var voiceProvider = ""
    @State private var voiceName = ""
    @State private var elevenVoices: [VoiceChoice] = []
    @State private var voicesLoading = false
    @State private var voiceKey = ""
    @ObservedObject private var voice = Voice.shared

    static let fonts = ["Inter (Standard)", "SF Pro (System)", "Helvetica Neue", "Avenir Next", "Arial", "Verdana", "Georgia", "Palatino"]

    var body: some View {
        let p = app.palette
        ScrollViewReader { scroller in
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("Einstellungen")
                        .font(Fonts.ui(CGFloat(app.lightTheme.typography.display), .semibold))
                        .foregroundColor(p.textPrimary)
                    // Immer sichtbar, damit sich schnell prüfen lässt, welcher Stand installiert ist.
                    Text("Version \(appVersion)").font(Fonts.ui(12)).foregroundColor(p.textTertiary)
                    Spacer(minLength: 0)
                    // Käfer (Kai, 06.12.2026): „Fehler melden“ gehört in die Einstellungen, nicht auf die Startseite.
                    Button { Task { await app.reportBug() } } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "ladybug").font(.system(size: 12))
                            Text("Fehler melden").font(Fonts.ui(12.5))
                        }
                        .foregroundColor(p.textSecondary)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Mail an den Entwickler mit Version und System")
                }

                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Pro-Einstellungen").font(Fonts.ui(13, .semibold)).foregroundColor(p.textPrimary)
                        note(pro ? "Du siehst alle Einstellungen, auch die für Technik und Feinheiten."
                                 : "Du siehst nur das Wichtigste. Einschalten zeigt alles: Schrift, Startseite, KI, Anmeldung und Update-Server.", p)
                    }
                    Spacer()
                    Toggle("", isOn: Binding(get: { pro }, set: { on in
                        withAnimation(Motion.soft) { pro = on }
                        Task { await AppCore.quiet("Pro-Einstellungen") { try $0.setUiState(key: "settings_pro", value: on ? "1" : "0") } }
                    }))
                    .toggleStyle(SlimSwitchStyle()).labelsHidden()
                }
                .padding(EdgeInsets(top: 16, leading: 20, bottom: 16, trailing: 20))
                .background(RoundedRectangle(cornerRadius: 12).fill(p.surface))
                .padding(.top, 16)

                section("Darstellung", p) {
                    field("Modus", p) {
                        Picker("", selection: bind(\.themeMode)) {
                            Text("Wie System").tag(ThemeMode.system)
                            Text("Hell").tag(ThemeMode.light)
                            Text("Dunkel").tag(ThemeMode.dark)
                        }
                        .pickerStyle(.segmented).labelsHidden().frame(width: 300)
                    }
                    if pro {
                    field("Schrift", p) {
                        Picker("", selection: fontBinding) {
                            ForEach(Self.fonts, id: \.self) { Text($0).tag($0) }
                        }
                        .labelsHidden().frame(width: 260)
                    }
                    }
                    field("Schriftgröße", p) {
                        Picker("", selection: bind(\.fontScale)) {
                            Text("Klein").tag(FontScale.small)
                            Text("Mittel").tag(FontScale.medium)
                            Text("Groß").tag(FontScale.large)
                        }
                        .labelsHidden().frame(width: 260)
                    }
                    field("Abstand in der Mailliste", p) {
                        Picker("", selection: bind(\.density)) {
                            Text("Luftig").tag(Density.comfortable)
                            Text("Mittel").tag(Density.medium)
                            Text("Kompakt").tag(Density.compact)
                        }
                        .labelsHidden().frame(width: 260)
                    }
                    toggle("Wetter auf der Startseite", Binding(get: { weather.enabled },
                                                                set: { WeatherModel.shared.setEnabled($0) }), p)
                    field("Trennstriche zwischen den Mails", p) {
                        Picker("", selection: Binding(get: { app.rowLines }, set: { app.setRowLines($0) })) {
                            Text("Fein").tag(0)
                            Text("Mittel").tag(1)
                            Text("Kräftig").tag(2)
                        }
                        .labelsHidden().frame(width: 260)
                    }
                    field("Vorschau in der Mailliste", p) {
                        Picker("", selection: Binding(get: { app.mail.previewLines }, set: { app.mail.setPreviewLines($0) })) {
                            Text("Nur Betreff").tag(0)
                            Text("1 Zeile").tag(1)
                            Text("2 Zeilen").tag(2)
                        }
                        .labelsHidden().frame(width: 260)
                    }
                    toggle("Mailliste nach Wochen gruppieren (ältere Wochen einklappbar)",
                           Binding(get: { app.mail.weekGroups }, set: { app.mail.setWeekGroups($0) }), p)
                    // Der Schalter saß früher oben rechts auf der Startseite; dort ist jetzt Deep Thought (Kai, 03.12.2026).
                    toggle("Panik-Modus (Pixelstaub, Spiel und 42-Witze)",
                           Binding(get: { app.playful }, set: { on in if on != app.playful { app.togglePlayful() } }), p)
                    toggle("Lesebereich unter der Liste (wie Outlook), sonst rechts daneben",
                           Binding(get: { app.readerBelow }, set: { app.setReaderBelow($0) }), p)
                    toggle("Mailketten als Chat (Antworten als Sprechblasen)",
                           Binding(get: { app.chatView }, set: { app.setChatView($0) }), p)
                    if pro {
                    toggle("Firmenlogos der Absender (nur bei echten Absendern, lädt Logos aus dem Netz)",
                           Binding(get: { app.senderLogos }, set: { app.setSenderLogos($0) }), p)
                    toggle("Animationen aus (für ältere Geräte): alles erscheint sofort, ohne Bewegung",
                           Binding(get: { app.animationsOff }, set: { app.setAnimationsOff($0) }), p)
                    toggle("Nach dem Start die Startseite zeigen", bind(\.startOnHome), p)
                    toggle("Beim Start das kurze 42-Intro zeigen", bind(\.showIntro), p)
                    field("Bedenkzeit nach „Senden“ (so lange lässt sich das Senden zurücknehmen)", p) {
                        Picker("", selection: Binding(
                            get: { undoSeconds },
                            set: { value in
                                undoSeconds = value
                                Task { await AppCore.quiet("Bedenkzeit") { try $0.setUndoSendSeconds(seconds: value) } }
                            }
                        )) {
                            Text("Keine, sofort senden").tag(UInt32(0))
                            Text("5 Sekunden").tag(UInt32(5))
                            Text("10 Sekunden").tag(UInt32(10))
                            Text("20 Sekunden").tag(UInt32(20))
                            Text("30 Sekunden").tag(UInt32(30))
                        }
                        .labelsHidden().frame(width: 260)
                    }
                    }
                    toggle("Neue Mails melden (nur Wichtiges, keine Newsletter)", bind(\.notifications), p)
                    toggle("Morgenbriefing (Deep Thought sagt um 7:30, was heute ansteht)", Binding(get: { briefing }, set: { on in
                        briefing = on
                        Task { await AppCore.quiet("Briefing") { try $0.setUiState(key: "briefing", value: on ? "1" : "0") } }
                    }), p)
                }

                if pro {
                section("Startseite und Firma", p) {
                    toggle("Startseite immer dunkel zeigen", bind(\.homeDark), p)
                    field("Firmenname (steht oben neben MAIL42)", p) {
                        TextField("Zum Beispiel Sicherheitstechnik Klug", text: bind(\.companyName))
                            .textFieldStyle(.roundedBorder).frame(width: 360)
                    }
                    field("Firmenlogo auf der Startseite", p) {
                        HStack(spacing: 8) {
                            Button("Logo wählen …") { chooseCompanyLogo() }
                            Button("Logo entfernen") { update { $0.companyLogo = "" } }
                                .disabled(app.settings.companyLogo.isEmpty)
                            Text(app.settings.companyLogo.isEmpty ? "Kein Logo gewählt." : (app.settings.companyLogo as NSString).lastPathComponent)
                                .font(Fonts.ui(12)).foregroundColor(p.textSecondary).lineLimit(1)
                        }
                    }
                    note("Die Kacheln der Startseite stellst du direkt dort über „Anpassen“ zusammen: hinzufügen, entfernen, verschieben und in der Größe ändern.", p)
                }
                }

                section("Schreiben", p) {
                    field("Allgemeine Signatur", p) {
                        TextEditor(text: bind(\.signature))
                            .font(Fonts.ui(13))
                            .scrollContentBackground(.hidden)
                            .padding(6)
                            .frame(height: 110)
                            .background(RoundedRectangle(cornerRadius: 6).fill(p.background))
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(p.separator))
                    }
                    note("Gilt für Konten ohne eigene Signatur. Eine eigene Signatur pro Konto erstellst du unten bei den Konten über „Signatur“: ein paar Fragen, und Mail42 baut sie für dich.", p)
                    HStack(spacing: 16) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Textbausteine").font(Fonts.ui(13)).foregroundColor(p.textPrimary)
                            note("Häufige Antworten einmal schreiben und beim Verfassen über „Textbaustein“ einfügen.", p)
                        }
                        Spacer()
                        Button("Bearbeiten …") { SnippetsWindow.show() }
                    }
                }

                if pro {
                section("KI", p) {
                    toggle("KI-Funktionen", bind(\.aiEnabled), p)
                    field("Anbieter", p) {
                        Picker("", selection: bind(\.aiProvider)) {
                            Text("Claude").tag(AiProvider.claude)
                            Text("OpenAI (ChatGPT)").tag(AiProvider.openAi)
                            Text("Gemini (Google)").tag(AiProvider.gemini)
                            Text("Eigene KI im Firmennetz").tag(AiProvider.local)
                        }
                        .labelsHidden().frame(width: 260)
                        .onChange(of: app.settings.aiProvider) { _ in
                            showAiSetup(AppCore.engine.aiSetup())
                            Task { await loadAiModels() }
                        }
                    }
                    if app.settings.aiProvider == .local {
                        field("Adresse der eigenen KI", p) {
                            TextField("http://server:11434/v1", text: $aiLocalUrl).textFieldStyle(.roundedBorder).frame(width: 460)
                        }
                        HStack(spacing: 12) {
                            field("Modell", p) { TextField("z. B. llama3.1", text: $aiLocalModel).textFieldStyle(.roundedBorder).frame(width: 224) }
                            field("Schlüssel (nur falls nötig)", p) {
                                SecureField(aiSetup?.hasLocalKey == true ? "Hinterlegt (leer lassen = unverändert)" : "", text: $aiLocalKey)
                                    .textFieldStyle(.roundedBorder).frame(width: 224)
                            }
                        }
                    } else if app.settings.aiProvider == .openAi || app.settings.aiProvider == .gemini {
                        let open = app.settings.aiProvider == .openAi
                        let has = open ? aiSetup?.hasOpenaiKey == true : aiSetup?.hasGeminiKey == true
                        field(open ? "Schlüssel für OpenAI (von platform.openai.com)" : "Schlüssel für Gemini (von aistudio.google.com)", p) {
                            SecureField(has ? "Hinterlegt (leer lassen = unverändert)" : "", text: $aiCloudKey)
                                .textFieldStyle(.roundedBorder).frame(width: 460)
                        }
                        field("Modell", p) {
                            HStack(spacing: 8) {
                                TextField("nach dem Speichern aus der Liste wählen", text: $aiCloudModel).textFieldStyle(.roundedBorder).frame(width: 280)
                                Menu("Liste") {
                                    if aiModels.isEmpty { Text("Erst den Schlüssel speichern") }
                                    ForEach(aiModels, id: \.self) { name in
                                        Button(name) { aiCloudModel = name; Task { await saveAiSetup() } }
                                    }
                                }
                                .frame(width: 90)
                            }
                        }
                    } else {
                        field("Schlüssel für Claude (von console.anthropic.com)", p) {
                            SecureField(aiSetup?.hasClaudeKey == true ? "Hinterlegt (leer lassen = unverändert)" : "sk-ant-…", text: $aiClaudeKey)
                                .textFieldStyle(.roundedBorder).frame(width: 460)
                        }
                    }
                    HStack(spacing: 12) {
                        Button("KI-Verbindung speichern") { Task { await saveAiSetup() } }.buttonStyle(SoftButtonStyle(palette: p))
                        Text(aiHint).font(Fonts.ui(12)).foregroundColor(p.textSecondary).fixedSize(horizontal: false, vertical: true)
                    }
                    toggle("Liste mit KI vereinfachen (kurze Einordnung statt Vorschau)",
                           Binding(get: { app.aiList }, set: { app.setAiList($0) }), p)
                    toggle("Mails aufbereitet anzeigen („Original“ zeigt sie unverändert)",
                           Binding(get: { app.aiTidy }, set: { app.setAiTidy($0) }), p)
                    toggle("KI liest von selbst mit („Worum geht's“ und Antwort-Bausteine; mit Claude kostet es je Mail)",
                           Binding(get: { app.aiAuto }, set: { app.setAiAuto($0) }), p)
                    toggle("Vorschläge von Deep Thought (Termine und offene Antworten)", Binding(
                        get: { btSuggestions },
                        set: { on in
                            btSuggestions = on
                            let value = on ? "1" : "0"
                            Task {
                                await AppCore.quiet("Vorschläge") { try $0.setUiState(key: "bt_suggestions", value: value) }
                                await app.home.load()
                            }
                        }), p)
                    if app.settings.aiProvider == .claude {
                        Text("Postfach für Deep Thought").font(Fonts.ui(13, .semibold)).foregroundColor(p.textPrimary).padding(.top, 8)
                        note("Deep Thought sucht und liest Mails über euren Server (MCP). Senden und Löschen nur nach Rückfrage.", p)
                        field("Adresse des Servers", p) {
                            TextField("https://…/mcp", text: $mcpUrl).textFieldStyle(.roundedBorder).frame(width: 460)
                        }
                        let signedIn = mcpSetup?.signedIn == true && mcpSetup?.url == mcpUrl.trimmingCharacters(in: .whitespaces)
                        if signedIn {
                            note("Angemeldet. Deep Thought kann ins Postfach schauen.", p)
                        }
                        HStack(spacing: 12) {
                            if signedIn {
                                Button("Abmelden") {
                                    Task {
                                        mcpSetup = await AppCore.quiet("Abmelden") { $0.mcpSignOut() }
                                        mcpHint = "Abgemeldet."
                                    }
                                }.buttonStyle(SoftButtonStyle(palette: p))
                            } else if !mcpSigningIn {
                                // Anmelden im Browser: Adresse eintragen, klicken, im Browser anmelden, fertig.
                                Button("Im Browser anmelden") { Task { await signInMcp() } }.buttonStyle(SoftButtonStyle(palette: p))
                                    .disabled(mcpUrl.trimmingCharacters(in: .whitespaces).isEmpty)
                            } else {
                                Button("Abbrechen") { Task.detached { AppCore.engine.mcpSignInCancel() } }.buttonStyle(SoftButtonStyle(palette: p))
                            }
                            Button("Verbindung prüfen") { Task { await checkMcp() } }.buttonStyle(SoftButtonStyle(palette: p))
                                .disabled(mcpBusy || mcpUrl.trimmingCharacters(in: .whitespaces).isEmpty)
                            if mcpBusy || mcpSigningIn { ProgressView().controlSize(.small) }
                            Text(mcpHint).font(Fonts.ui(12)).foregroundColor(p.textSecondary).fixedSize(horizontal: false, vertical: true)
                        }
                        // Für Server ohne Anmeldung im Browser: fester Zugangsschlüssel.
                        Button(mcpWithKey ? "Fester Zugangsschlüssel" : "Stattdessen festen Zugangsschlüssel verwenden") {
                            withAnimation(Motion.soft) { mcpWithKey.toggle() }
                        }
                        .buttonStyle(.plain).font(Fonts.ui(12.5)).foregroundColor(mcpWithKey ? p.textPrimary : p.link)
                        if mcpSetup?.hasToken == true {
                            Button("Gespeicherten Schlüssel löschen") {
                                Task {
                                    let url = mcpUrl.trimmingCharacters(in: .whitespaces)
                                    if let s = try? await AppCore.run({ try $0.setMcpSetup(url: url, token: "-") }) {
                                        mcpSetup = s
                                        mcpToken = ""
                                        mcpHint = "Fester Schlüssel gelöscht. Jetzt „Im Browser anmelden“."
                                    }
                                }
                            }
                            .buttonStyle(.plain).font(Fonts.ui(12.5)).foregroundColor(p.danger)
                        }
                        if mcpWithKey {
                            field("Zugangsschlüssel", p) {
                                SecureField(mcpSetup?.hasToken == true ? "Hinterlegt (leer lassen = unverändert)" : "", text: $mcpToken)
                                    .textFieldStyle(.roundedBorder).frame(width: 460)
                            }
                            Button("Speichern") { Task { await saveMcp() } }.buttonStyle(SoftButtonStyle(palette: p))
                        }
                    }
                    note("Oben rechts unter „KI“ fasst Mail42 die offene Mail zusammen oder schlägt eine Antwort vor. Nur diese eine Mail geht dafür an die gewählte KI, und nur, wenn du es anstößt. Mit der eigenen KI bleibt alles im Haus. Den Eingang sortiert Mail42 nach festen Regeln auf diesem Gerät. Ist die KI aus, verlässt keine Mail das Gerät.", p)
                }
                }

                if pro && app.settings.aiEnabled {
                section("Stimme von Deep Thought", p) {
                    toggle("Deep Thought spricht (Antworten laut vorlesen)", Binding(get: { voice.on }, set: { voice.setOn($0) }), p)
                    field("Stimme", p) {
                        Picker("", selection: $voiceProvider) {
                            Text("Stimme des Mac").tag("")
                            Text("OpenAI").tag("openai")
                            Text("ElevenLabs").tag("elevenlabs")
                        }
                        .labelsHidden().frame(width: 260)
                        .onChange(of: voiceProvider) { _ in voiceKey = ""; if voiceProvider != (voiceSetup?.provider ?? "") { voiceName = "" } }
                    }
                    if !voiceProvider.isEmpty {
                        let openai = voiceProvider == "openai"
                        let has = openai ? voiceSetup?.hasOpenaiKey == true : voiceSetup?.hasElevenKey == true
                        field(openai ? "Schlüssel für OpenAI (platform.openai.com, „API keys“)" : "Schlüssel für ElevenLabs (elevenlabs.io, Developers, API Keys; Rechte: Text to Speech und Voices lesen)", p) {
                            SecureField(has ? "Hinterlegt (leer lassen = unverändert)" : "", text: $voiceKey)
                                .textFieldStyle(.roundedBorder).frame(width: 460)
                        }
                        if openai {
                            field("Stimme (leer = onyx; z. B. alloy, nova, shimmer)", p) {
                                TextField("", text: $voiceName).textFieldStyle(.roundedBorder).frame(width: 224)
                            }
                        } else if elevenVoices.isEmpty {
                            // ElevenLabs: Stimmen aus dem eigenen Konto laden (wie Android).
                            Button(voicesLoading ? "Stimmen werden geladen …" : "Stimmen aus meinem Konto laden") { Task { await loadElevenVoices() } }
                                .buttonStyle(.plain).font(Fonts.ui(13, .semibold)).foregroundColor(p.link)
                                .disabled(voicesLoading)
                                .task(id: has) { if has && elevenVoices.isEmpty { await loadElevenVoices() } }
                        } else {
                            note("Stimme wählen (ein Klick wählt sie und spielt eine Probe). Gesprochen wird mit dem mehrsprachigen Modell, also gutes Deutsch.", p)
                            VStack(alignment: .leading, spacing: 0) {
                                ForEach(elevenVoices, id: \.id) { v in
                                    let chosen = v.id == voiceName || (voiceName.isEmpty && v.id == "JBFqnCBsd6RMkjVDRZzb")
                                    Button { Task { await chooseVoice(v) } } label: {
                                        HStack {
                                            VStack(alignment: .leading, spacing: 1) {
                                                Text(v.name).font(Fonts.ui(13)).foregroundColor(p.textPrimary).lineLimit(1)
                                                if !v.description.isEmpty {
                                                    Text(v.description).font(Fonts.ui(11.5)).foregroundColor(p.textTertiary).lineLimit(1)
                                                }
                                            }
                                            Spacer()
                                            if chosen { Image(systemName: "checkmark").font(.system(size: 12, weight: .semibold)).foregroundColor(p.link) }
                                        }
                                        .frame(minHeight: 36).contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .frame(maxWidth: 460)
                        }
                    }
                    HStack(spacing: 12) {
                        Button("Speichern") { Task { await saveVoice() } }.buttonStyle(SoftButtonStyle(palette: p))
                        Button("Probehören") { voice.speak("Hallo, ich bin Deep Thought. Was kann ich für dich tun?") }
                            .buttonStyle(SoftButtonStyle(palette: p))
                        Text(voiceSetup?.hint ?? "").font(Fonts.ui(12)).foregroundColor(p.textSecondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .task {
                    let v = AppCore.engine.voiceSetup()
                    voiceSetup = v
                    voiceProvider = v.provider
                    voiceName = v.voice
                }
                }

                section("Konten", p) {
                    if accounts.isEmpty {
                        Text("Noch kein Konto eingerichtet.").font(Fonts.ui(13)).foregroundColor(p.textSecondary)
                    }
                    ForEach(accounts, id: \.id) { a in accountRow(a, p) }
                    HStack(spacing: 8) {
                        Button("Konto hinzufügen") { app.sheet = .addAccount }.buttonStyle(AccentButtonStyle(palette: p))
                        if pro && !accounts.contains(where: { $0.kind == .demo }) {
                            Button("Demo-Postfach hinzufügen") {
                                Task {
                                    await AppCore.quiet("Demo") { try $0.addDemoAccount() }
                                    await app.refreshSidebar()
                                }
                            }
                            .buttonStyle(SoftButtonStyle(palette: p))
                        }
                    }
                    .padding(.top, 4)
                }

                section("Kalender", p) {
                    CalendarSourcesSection()
                }

                // Kai, 13.12.2026 (alle Plattformen): Regeln für neue Mails.
                section("Regeln", p) {
                    RulesSection()
                }

                // Kai, 13.12./28.12.2026 (alle Plattformen): Anhänge automatisch ablegen.
                section("Anhänge ablegen", p) {
                    FilingSection()
                }
                .id("filing")

                if pro {
                section("Gemeinsame Postfächer", p) {
                    field("Dein Name im Team", p) {
                        TextField("z. B. Simone", text: $teamName)
                            .textFieldStyle(.roundedBorder).frame(width: 360)
                            .focused($teamNameFocused)
                            .onSubmit { saveTeamName() }
                            .onChange(of: teamNameFocused) { focused in if !focused { saveTeamName() } }
                            .onAppear { if teamName.isEmpty { teamName = AppCore.engine.teamName() } }
                    }
                    note("In einem Postfach wie info@, das mehrere nutzen, zeigt Mail42 an jeder Mail, wer sie bearbeitet oder erledigt hat (Rechtsklick, „Bearbeitung“). Der Stand liegt auf dem Mailserver, alle sehen dasselbe. Ohne Namen steht dort der Name des Kontos.", p)
                }
                }

                // Keine Kennung für Google/Microsoft mehr von Hand (Kai, 13.12.2026): es gilt die eingebaute.

                section("Updates", p) {
                    if pro {
                    note("Mail42 holt neue Versionen vom eigenen Server der Firma. Jede Version ist unterschrieben und wird vor dem Einspielen geprüft. Ist der Server nicht erreichbar, läuft Mail42 normal weiter.", p)
                    field("Adresse des Update-Ordners", p) {
                        TextField("https://…", text: $updateUrl)
                            .textFieldStyle(.roundedBorder).frame(width: 460)
                            .focused($updateUrlFocused)
                            .onSubmit { saveUpdateSetup() }
                            .onChange(of: updateUrlFocused) { focused in if !focused { saveUpdateSetup() } }
                    }
                    field("Dieser Mac bekommt", p) {
                        Picker("", selection: Binding(
                            get: { updateSetup?.channel == "test" ? "test" : "stabil" },
                            set: { saveUpdateSetup(channel: $0) }
                        )) {
                            Text("Freigegebene Versionen").tag("stabil")
                            Text("Testversionen zuerst (Testrechner)").tag("test")
                        }
                        .labelsHidden().frame(width: 300)
                    }
                    }
                    HStack(spacing: 8) {
                        Button("Jetzt nach Updates suchen") { Task { await checkForUpdate() } }
                            .buttonStyle(SoftButtonStyle(palette: p))
                            .disabled(updateBusy || !(updateSetup.map(Updater.ready) ?? false))
                        if updateOffered {
                            Button("Installieren und neu starten") { Task { await installUpdate() } }
                                .buttonStyle(AccentButtonStyle(palette: p))
                                .disabled(updateBusy)
                        }
                    }
                    if !updateStatus.isEmpty {
                        Text(updateStatus).font(Fonts.ui(13)).foregroundColor(p.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .id("updates")

                section("Über Mail42", p) {
                    Text("Mail42 \(appVersion) · Kern \(coreVersion())").font(Fonts.ui(13)).foregroundColor(p.textPrimary)
                    if pro {
                    HStack(spacing: 8) {
                        Text("Daten liegen lokal in " + AppCore.dataDir)
                            .font(Fonts.ui(12)).foregroundColor(p.textSecondary).lineLimit(2).textSelection(.enabled)
                        Button("Im Finder zeigen") { Shell.open(AppCore.dataDir) }.buttonStyle(.link)
                    }
                    }
                }
            }
            .frame(maxWidth: 760, alignment: .leading)
            .padding(EdgeInsets(top: 24, leading: 48, bottom: 48, trailing: 48))
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(p.background)
        .task(id: app.accountsVersion) {
            accounts = (try? await AppCore.run { try $0.accounts() }) ?? []
        }
        .onAppear {
            showAiSetup(AppCore.engine.aiSetup())
            Task { await loadAiModels() }
            let mcp = AppCore.engine.mcpSetup()
            mcpSetup = mcp
            mcpWithKey = mcp.hasToken
            mcpUrl = mcp.url
            oauth = AppCore.engine.oauthSetups()
            oauthSaved = oauth
            let s = AppCore.engine.undoSendSeconds()
            undoSeconds = s == 0 ? 0 : s <= 5 ? 5 : s <= 10 ? 10 : s <= 20 ? 20 : 30
            showUpdateSetup(AppCore.engine.updateSetup())
            if LaunchOptions.current.view == "updates" || LaunchOptions.current.view == "settings-pro" { pro = true }
            if LaunchOptions.current.view == "settings-pro" { openSection = "Darstellung" }
            if let wanted = app.settingsSectionWanted {
                app.settingsSectionWanted = nil
                openSection = wanted
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { scroller.scrollTo("filing", anchor: .top) }
            }
            if LaunchOptions.current.view == "updates" {
                openSection = "Updates"
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { scroller.scrollTo("updates", anchor: .top) }
            }
        }
        }
    }

    private func saveTeamName() {
        let name = String(teamName.prefix(30))
        do { try AppCore.engine.setTeamName(name: name) } catch { app.showMessage(error.text) }
    }

    // ---------- KI-Verbindung ----------

    private func showAiSetup(_ setup: AiSetup) {
        aiSetup = setup
        aiLocalUrl = setup.localUrl
        aiLocalModel = setup.localModel
        aiLocalKey = ""
        aiClaudeKey = ""
        aiCloudKey = ""
        aiCloudModel = app.settings.aiProvider == .gemini ? setup.geminiModel : setup.openaiModel
        aiHint = setup.hint
    }

    private func saveAiSetup() async {
        let url = aiLocalUrl, model = aiLocalModel, localKey = aiLocalKey, claudeKey = aiClaudeKey
        let provider = app.settings.aiProvider, cloudModel = aiCloudModel, cloudKey = aiCloudKey
        do {
            if provider == .openAi || provider == .gemini {
                showAiSetup(try await AppCore.run { try $0.setAiCloud(provider: provider, model: cloudModel, key: cloudKey) })
                await loadAiModels()
            } else {
                showAiSetup(try await AppCore.run { try $0.setAiSetup(localUrl: url, localModel: model, localKey: localKey, claudeKey: claudeKey) })
            }
            app.refreshAiAuto()
        } catch {
            aiHint = error.text
        }
    }

    /// Die Modelle, die OpenAI oder Gemini mit dem hinterlegten Schlüssel anbieten.
    private func loadAiModels() async {
        let provider = app.settings.aiProvider
        guard provider == .openAi || provider == .gemini else { aiModels = []; return }
        do {
            aiModels = try await AppCore.run { try $0.aiModels(provider: provider) }
            if aiCloudModel.isEmpty, !aiModels.isEmpty { aiHint = "Schlüssel gespeichert. Bitte jetzt unter „Liste“ ein Modell wählen." }
        } catch {
            aiModels = []
            if aiSetup?.ready != true { aiHint = error.text }
        }
    }

    private func saveMcp() async {
        let url = mcpUrl.trimmingCharacters(in: .whitespaces), token = mcpToken
        do {
            let setup = try await AppCore.run { try $0.setMcpSetup(url: url, token: token) }
            mcpSetup = setup
            mcpUrl = setup.url
            mcpToken = ""
            mcpHint = setup.url.isEmpty ? "Postfach-Zugriff ist aus." : "Gespeichert."
        } catch {
            mcpHint = error.text
        }
    }

    private func signInMcp() async {
        let url = mcpUrl.trimmingCharacters(in: .whitespaces)
        mcpHint = "Frage den Server …"
        do {
            let page = try await AppCore.run { try $0.mcpSignInBegin(url: url) }
            mcpSigningIn = true
            mcpHint = "Bitte im Browser anmelden. Danach geht es hier von selbst weiter."
            if let link = URL(string: page) { NSWorkspace.shared.open(link) }
            do {
                let setup = try await AppCore.run { try $0.mcpSignInFinish() }
                mcpSetup = setup
                mcpToken = ""
                mcpWithKey = false
                mcpHint = "Angemeldet. Deep Thought ist verbunden."
            } catch {
                mcpHint = error.text
            }
            mcpSigningIn = false
        } catch {
            mcpHint = error.text
        }
    }

    private func checkMcp() async {
        mcpBusy = true
        defer { mcpBusy = false }
        let url = mcpUrl.trimmingCharacters(in: .whitespaces)
        if url != mcpSetup?.url, let setup = try? await AppCore.run({ try $0.setMcpSetup(url: url, token: "") }) { mcpSetup = setup }
        do {
            mcpHint = try await AppCore.run { try $0.mcpCheck() }
        } catch {
            mcpHint = error.text
        }
    }

    // ---------- Updates ----------

    private func showUpdateSetup(_ setup: UpdateSetup) {
        updateSetup = setup
        updateUrl = setup.url
        if !setup.available {
            updateStatus = "Diese Ausgabe von Mail42 enthält noch nicht den Schlüssel der Firma. Updates sind deshalb abgeschaltet."
        } else if setup.url.isEmpty {
            updateStatus = "Es ist noch keine Adresse eingetragen."
        } else if updateStatus.hasPrefix("Diese Ausgabe") || updateStatus.hasPrefix("Es ist noch") {
            updateStatus = ""
        }
    }

    private func saveUpdateSetup(channel: String? = nil) {
        guard let before = updateSetup else { return }
        let url = updateUrl.trimmingCharacters(in: .whitespaces)
        let trimmed = url.hasSuffix("/") ? String(url.dropLast()) : url
        let newChannel = channel ?? before.channel
        if before.url == trimmed && before.channel == newChannel { return }
        do {
            try AppCore.engine.setUpdateSetup(url: url, channel: newChannel)
            updateOffered = false
            updateStatus = ""
            showUpdateSetup(AppCore.engine.updateSetup())
        } catch {
            updateStatus = error.text
        }
    }

    private func checkForUpdate() async {
        saveUpdateSetup()
        updateBusy = true
        updateOffered = false
        updateStatus = "Suche nach Updates …"
        do {
            let info = try await Updater.check()
            updateStatus = info.install && !info.notes.isEmpty ? info.message + " " + info.notes : info.message
            updateOffered = info.install
        } catch {
            updateStatus = error.text
        }
        updateBusy = false
    }

    private func installUpdate() async {
        updateBusy = true
        updateStatus = "Die neue Version wird geladen und geprüft …"
        do {
            try await Updater.install()
        } catch {
            Log.write("Update: \(error.text)")
            updateStatus = error.text
            updateBusy = false
        }
    }

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.0"
    }

    private func loadElevenVoices() async {
        voicesLoading = true
        let key = voiceKey.trimmingCharacters(in: .whitespaces)
        do {
            let list = try await AppCore.run { try $0.elevenVoices(key: key) }
            elevenVoices = list
            if list.isEmpty { app.showToast("Im Konto sind noch keine Stimmen", seconds: 3) }
        } catch {
            app.showToast(error.text, seconds: 5)
        }
        voicesLoading = false
    }

    private func chooseVoice(_ v: VoiceChoice) async {
        voiceName = v.id
        let key = voiceKey.trimmingCharacters(in: .whitespaces)
        do {
            let s = try await AppCore.run { try $0.setVoiceSetup(provider: "elevenlabs", voice: v.id, openaiKey: "", elevenKey: key) }
            voiceSetup = s
            voiceKey = ""
            voice.speak("Hallo, ich bin Deep Thought. So klinge ich.")
        } catch {
            app.showToast(error.text, seconds: 4)
        }
    }

    private func saveVoice() async {
        let provider = voiceProvider, name = voiceName.trimmingCharacters(in: .whitespaces), key = voiceKey.trimmingCharacters(in: .whitespaces)
        do {
            let v = try await AppCore.run { e in
                try e.setVoiceSetup(provider: provider, voice: name,
                                    openaiKey: provider == "openai" ? key : "", elevenKey: provider == "elevenlabs" ? key : "")
            }
            voiceSetup = v
            voiceKey = ""
            app.showToast("Stimme gespeichert", seconds: 2.5)
        } catch {
            app.showToast(error.text, seconds: 4)
        }
    }

    // ---------- Bausteine ----------

    /// Symbol und kurze Zusammenfassung je Bereich (zugeklappt sichtbar).
    private static let sectionInfo: [String: (String, String)] = [
        "Darstellung": ("paintpalette", "Hell oder dunkel, Schrift, Liste, Mitteilungen"),
        "Startseite und Firma": ("house", "Dunkle Startseite, Firmenname und Logo"),
        "Schreiben": ("square.and.pencil", "Signatur und Textbausteine"),
        "KI": ("sparkles", "Anbieter, Deep Thought, Postfach-Server"),
        "Stimme von Deep Thought": ("waveform", "Vorlesen und Gespräch"),
        "Konten": ("person.crop.circle", "Konten, Logos, Server"),
        "Kalender": ("calendar", "Google, iCloud, eigener Server, Abos per Link"),
        "Anhänge ablegen": ("tray.and.arrow.down", "Automatisch in Google Drive, einen Ordner oder die eigene Cloud"),
        "Gemeinsame Postfächer": ("person.2", "Dein Name im Team"),
        "Anmeldung über Microsoft und Google": ("key", "Für Konten mit moderner Anmeldung"),
        "Updates": ("arrow.down.circle", "Neue Versionen vom Firmenserver"),
        "Über Mail42": ("info.circle", "Version und Datenschutz"),
    ]

    /// Ein Bereich als ruhige Zeile mit Symbol, Titel und Zusammenfassung; ein Klick klappt ihn auf (wie Android).
    private func section<Content: View>(_ title: String, _ p: Palette, @ViewBuilder _ content: () -> Content) -> some View {
        let open = openSection == title
        let info = Self.sectionInfo[title] ?? ("gearshape", "")
        let summary = title == "Konten" && !accounts.isEmpty ? accounts.map(\.label).joined(separator: " · ") : info.1
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(Motion.soft) { openSection = open ? nil : title }
            } label: {
                HStack(spacing: 14) {
                    Image(systemName: info.0).font(.system(size: 15)).foregroundColor(open ? p.link : p.textSecondary).frame(width: 22)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title).font(Fonts.ui(14, open ? .semibold : .medium)).foregroundColor(p.textPrimary)
                        if !open && !summary.isEmpty {
                            Text(summary).font(Fonts.ui(12)).foregroundColor(p.textTertiary).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundColor(p.textTertiary)
                        .rotationEffect(.degrees(open ? 90 : 0))
                }
                .padding(.horizontal, 18).padding(.vertical, 12)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if open {
                Rectangle().fill(p.separator).frame(height: 1).padding(.leading, 18)
                VStack(alignment: .leading, spacing: 14) { content() }
                    .padding(EdgeInsets(top: 14, leading: 20, bottom: 16, trailing: 20))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .background(RoundedRectangle(cornerRadius: 12).fill(p.surface))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .padding(.top, 8)
    }

    private func field<Content: View>(_ header: String, _ p: Palette, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(header).font(Fonts.ui(13)).foregroundColor(p.textPrimary)
            content()
        }
    }

    /// Eine Zeile mit Schalter: Titel links, Schalter rechts, kompakt wie in den Systemeinstellungen.
    private func toggle(_ header: String, _ value: Binding<Bool>, _ p: Palette) -> some View {
        HStack(spacing: 16) {
            Text(header).font(Fonts.ui(13)).foregroundColor(p.textPrimary).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 12)
            Toggle("", isOn: value).toggleStyle(SlimSwitchStyle()).labelsHidden()
        }
    }

    private func note(_ text: String, _ p: Palette) -> some View {
        Text(text).font(Fonts.ui(12)).foregroundColor(p.textSecondary).fixedSize(horizontal: false, vertical: true)
    }

    private func accountRow(_ a: Account, _ p: Palette) -> some View {
        HStack(spacing: 12) {
            if !a.logo.isEmpty, let image = NSImage(contentsOfFile: a.logo) {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fit).frame(width: 28, height: 28)
            } else {
                Circle().fill(Color(hex: a.color.isEmpty ? "#8E8E93" : a.color)).frame(width: 10, height: 10).padding(.horizontal, 9)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(a.label).font(Fonts.ui(13, .semibold)).foregroundColor(p.textPrimary)
                Text(detail(a)).font(Fonts.ui(12)).foregroundColor(p.textSecondary).lineLimit(1).truncationMode(.tail)
            }
            .contentShape(Rectangle())
            .onTapGesture { app.sheet = .accountLook(id: a.id, title: a.label, logo: a.logo) }
            .help("Klicken zum Umbenennen")
            Spacer(minLength: 8)
            // Kai, 14.12.2026 („sehr wichtig“): zwei Konten „Sicherheitstechnik Klug“ müssen unterscheidbar sein.
            // Ein Klick auf die Zeile öffnet „Konto bearbeiten“ (Name in Mail42, Icon).
            Button("Umbenennen …") { app.sheet = .accountLook(id: a.id, title: a.label, logo: a.logo) }
                .help("Name in Mail42 und Icon ändern")
            if a.kind == .imap {
                Button("Server") { app.sheet = .accountServers(a) }
                    .help("Posteingang, Postausgang, Benutzer und Passwort ändern")
            }
            Button("Signatur") { app.sheet = .signature(a) }
            Button("Abwesenheit") { app.sheet = .outOfOffice(a) }
                .help("Abwesenheitsnotiz: automatisch antworten, solange du nicht da bist")
            Button("Entfernen") { remove(a) }
        }
    }

    private func detail(_ a: Account) -> String {
        var text = a.kind == .demo ? "Beispielmails zum Ausprobieren" : "\(a.name) · \(a.email)"
        if !a.lastSyncLabel.isEmpty { text += " · aktualisiert " + a.lastSyncLabel }
        return text
    }

    // ---------- Speichern ----------

    private func update(_ change: (inout AppSettings) -> Void) {
        var s = app.settings
        change(&s)
        app.save(s)
    }

    private func bind<T>(_ path: WritableKeyPath<AppSettings, T>) -> Binding<T> {
        Binding(get: { app.settings[keyPath: path] }, set: { value in update { $0[keyPath: path] = value } })
    }

    private var fontBinding: Binding<String> {
        Binding(
            get: {
                let f = app.settings.fontFamily
                return f.isEmpty || !Self.fonts.contains(f) ? Self.fonts[0] : f
            },
            set: { value in update { $0.fontFamily = value == Self.fonts[0] ? "" : value } }
        )
    }

    private func oauthBinding(_ i: Int, secret: Bool) -> Binding<String> {
        Binding(
            get: { i < oauth.count ? (secret ? oauth[i].clientSecret : oauth[i].clientId) : "" },
            set: { value in
                guard i < oauth.count else { return }
                if secret { oauth[i].clientSecret = value } else { oauth[i].clientId = value }
            }
        )
    }

    private func oauthChanged(_ i: Int) -> Bool {
        guard i < oauth.count, i < oauthSaved.count else { return false }
        let t = { (v: String) in v.trimmingCharacters(in: .whitespaces) }
        return t(oauth[i].clientId) != oauthSaved[i].clientId || t(oauth[i].clientSecret) != oauthSaved[i].clientSecret
    }

    /// Immer sichtbarer „Speichern“-Knopf mit Stand daneben, damit klar ist, wie die Eingabe übernommen wird.
    private func oauthSaveRow(_ i: Int, _ p: Palette) -> some View {
        let changed = oauthChanged(i)
        let saved = i < oauthSaved.count ? oauthSaved[i] : oauth[i]
        return HStack(spacing: 12) {
            Button("Speichern") { saveOauth(i) }
                .buttonStyle(.borderedProminent)
                .disabled(!changed)
            if changed {
                Text("Noch nicht gespeichert").font(Fonts.ui(12)).foregroundColor(p.textTertiary)
            } else if !saved.clientId.isEmpty {
                Text("✓ Eigene Kennung eingerichtet").font(Fonts.ui(12, .medium)).foregroundColor(Color(hex: "#34C759"))
            } else if saved.builtIn {
                Text("Eingebaute Kennung aktiv").font(Fonts.ui(12)).foregroundColor(p.textSecondary)
            } else {
                Text("Nicht eingerichtet").font(Fonts.ui(12)).foregroundColor(p.textTertiary)
            }
        }
        .padding(.bottom, 10)
    }

    private func saveOauth(_ i: Int) {
        guard i < oauth.count else { return }
        let s = oauth[i]
        let id = s.clientId.trimmingCharacters(in: .whitespaces)
        let key = s.clientSecret.trimmingCharacters(in: .whitespaces)
        Task {
            do {
                try await AppCore.run { try $0.setOauthSetup(provider: s.provider, clientId: id, clientSecret: key) }
                oauth = AppCore.engine.oauthSetups()
                oauthSaved = oauth
                app.showToast(id.isEmpty ? "\(s.name): Anmeldung abgeschaltet"
                              : "Gespeichert. „Mit \(s.name) anmelden“ steht jetzt beim Konto hinzufügen")
            } catch {
                app.showMessage(error.text)
            }
        }
    }

    private func chooseCompanyLogo() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .gif, .bmp, .ico, .tiff, .heic]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        update { $0.companyLogo = url.path }
    }

    private func remove(_ a: Account) {
        let alert = NSAlert()
        alert.messageText = "„\(a.label)“ entfernen?"
        alert.informativeText = "Die Mails werden nur auf diesem Mac gelöscht. Auf dem Server bleibt alles erhalten."
        alert.addButton(withTitle: "Abbrechen")
        alert.addButton(withTitle: "Entfernen")
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        let id = a.id
        Task {
            await AppCore.quiet("Konto entfernen") { try $0.removeAccount(accountId: id) }
            let left = (try? await AppCore.run { try $0.accounts() }) ?? []
            app.accountsCount = left.count
            await app.refreshSidebar()
            if left.isEmpty { await app.reloadAll() }
        }
    }
}
