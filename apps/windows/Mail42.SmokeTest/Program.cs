using Mail42.Core;

// Ruft den Rust-Kern über die erzeugte C#-Brücke auf und prüft die wichtigsten Wege.
var dir = Path.Combine(Path.GetTempPath(), "mail42-smoke-" + Guid.NewGuid().ToString("N"));
var engine = MailEngine.Open(dir);
int failures = 0;
void Check(bool ok, string what)
{
    Console.WriteLine((ok ? "OK    " : "FEHLER ") + what);
    if (!ok) failures++;
}

Check(Mail42CoreMethods.CoreVersion().Length > 0, $"Kern-Version {Mail42CoreMethods.CoreVersion()}");
engine.AddDemoAccount();
var accounts = engine.Accounts();
Check(accounts.Count == 1 && accounts[0].kind == AccountKind.Demo, "Demo-Konto angelegt");
var sidebar = engine.Sidebar();
Check(sidebar.Count == 3, $"Seitenleiste mit {sidebar.Count} Abschnitten");
var folders = sidebar[1].items;
var inboxItem = folders.First(i => i.title == "Posteingang");
Check(folders.First(i => i.title == "Projekte").parentKey == inboxItem.key && inboxItem.parentKey == "", "Eigene Ordner hängen unter dem Posteingang");
engine.SetUiState("list_width", "412");
Check(engine.UiState("list_width") == "412" && engine.UiState("gibt-es-nicht") == "", "Oberfläche merkt sich Spaltenbreite");
var inbox = engine.Messages("all-inboxes", null);
Check(inbox.Count == 10, $"{inbox.Count} Mails in „Alle Eingänge“");
var first = inbox[0];
Check(first.subject == "Angebot Videoüberwachung Lagerhalle", $"Neueste Mail: {first.subject} ({first.dateLabel})");
var detail = engine.Message(first.id, false);
Check(detail.htmlDocument.Contains("Lagerhalle"), "Mail öffnen liefert HTML");
engine.SetRead(first.id, true);
Check(!engine.Messages("all-inboxes", null)[0].unread, "Als gelesen markieren");
var home = engine.Home(true);
Check(home.widgets.Count == 10 && home.widgets[0].title == "Wichtig" && home.brief.Length > 0, $"Startseite: {home.greeting} {home.brief}");
engine.SetHomeLayout(new List<HomeLayoutItem> { new("invoices", HomeSize.Medium), new("reply", HomeSize.Small) });
Check(engine.Home(true).widgets.Count == 2 && engine.Home(true).available.Count == 10, "Startseite lässt sich umbauen");
engine.ResetHomeLayout();
var savedDraft = engine.SaveDraft(engine.NewDraft(0) with { subject = "Notiz", body = "Später fertig" });
Check(engine.IsDraft(savedDraft.draftId) && engine.EditDraft(savedDraft.draftId).subject == "Notiz", "Entwurf speichern und wieder öffnen");
Check(engine.PrintDocument(inbox[0].id).Contains(">Von</td>"), "Druckansicht hat einen Kopf");
var sig = engine.AccountSignature(engine.Accounts()[0].id);
var sigText = engine.BuildSignature(sig.answers with { name = "Kai Muster", role = "Technik" });
Check(sigText.Contains("Kai Muster\nTechnik") && !sig.own, "Signatur aus Antworten");
var gone = engine.DeleteMessages(new List<long> { inbox[1].id, inbox[2].id });
Check(gone.ids.Count == 2 && engine.Messages("all-inboxes", null).Count == 8, $"Löschen: {gone.message}");
Check(engine.UndoMove(gone.ids) == 2 && engine.Messages("all-inboxes", null).Count == 10, "Rückgängig holt beide zurück");
var targets = engine.MoveTargets(inbox[1].id);
var archived = engine.ArchiveMessages(new List<long> { inbox[1].id });
Check(targets.Count > 3 && archived.ids.Count == 1 && engine.FlushChanges().errors.Count == 0, $"Archivieren: {archived.message}");
engine.SetReadMany(new List<long> { inbox[3].id, inbox[4].id }, false);
Check(engine.Messages("all-inboxes", null).Count(m => m.unread) >= 2, "Mehrere als ungelesen markieren");
var reply = engine.ReplyDraft(first.id, true) with { body = "Danke, passt." };
Check(reply.subject.StartsWith("AW: ") && reply.to.Length > 0 && reply.historyLabel.Length > 0, $"Antwort vorbereiten: {reply.subject} an {reply.to}");
var sentOutcome = engine.Send(reply);
Check(sentOutcome.message.Length > 0 && engine.SuggestContacts("schmidt").Count > 0, $"Senden im Demo-Postfach: {sentOutcome.message}");
Check(engine.Messages("all-inboxes", null).All(m => m.section.Length > 0), "Liste hat Gruppen");
Check(engine.Intro().answer == "42", "Intro kennt die Antwort");
var theme = engine.Theme(true);
Check(theme.colors.background.StartsWith("#"), $"Dark-Theme Hintergrund {theme.colors.background}");
var s = engine.Settings() with { fontScale = FontScale.Large };
engine.SaveSettings(s);
Check(engine.Settings().fontScale == FontScale.Large, "Einstellungen speichern");
// Die Kennung kann beim Bauen eingebaut sein (dann ist sie schon da) oder leer (dann trägt man sie selbst ein).
Check(engine.OauthSetups().Count == 2, "Anmeldung im Browser kennt Microsoft und Google");
engine.SetOauthSetup(OAuthProvider.Microsoft, "kennung-zum-test", "");
var signInUrl = engine.OauthBegin(OAuthProvider.Microsoft, "kai@firma.example");
Check(signInUrl.StartsWith("https://login.microsoftonline.com/") && signInUrl.Contains("client_id=kennung-zum-test") && signInUrl.Contains("code_challenge="), "Anmeldung im Browser vorbereiten");
engine.OauthCancel();
engine.SetOauthSetup(OAuthProvider.Microsoft, "", "");
try
{
    engine.Messages("gibt-es-nicht", null);
    Check(false, "Fehler kommt als Exception an");
}
catch (Mail42Exception.InvalidInput e)
{
    Check(true, $"Fehler kommt als Exception an: {e.Message}");
}
engine.Dispose();
try { Directory.Delete(dir, true); } catch { }
Console.WriteLine(failures == 0 ? "Alles in Ordnung." : $"{failures} Fehler.");
return failures == 0 ? 0 : 1;
