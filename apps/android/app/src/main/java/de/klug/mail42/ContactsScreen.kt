package de.klug.mail42

import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import de.klug.mail42.core.Contact
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

private fun newContact() = Contact(
    id = 0, bookId = 0, name = "", firstName = "", lastName = "", company = "", emails = emptyList(), phones = emptyList(),
    address = "", notes = "", initials = "", avatarColor = "#58B4FF", subtitle = "", section = "", bookName = "",
)

/**
 * Kontakte (Kai, 13.12.2026): eigene Seite mit Suche, A–Z, ansehen, anlegen, ändern und löschen.
 * Das Adressbuch liegt im Kern (auch die von Google und CardDAV-Servern).
 */
@Composable
fun ContactsScreen(model: AppModel) {
    val p = P
    var query by remember { mutableStateOf("") }
    var list by remember { mutableStateOf<List<Contact>?>(null) }
    var open by remember { mutableStateOf<Contact?>(null) }
    var edit by remember { mutableStateOf<Contact?>(null) }
    var version by remember { mutableIntStateOf(0) }
    LaunchedEffect(query, version) {
        if (query.isNotEmpty()) delay(150)
        list = Core.call { it.contacts(query.trim().ifEmpty { null }) }.getOrDefault(emptyList())
        if (model.options.view == "kontakt" && open == null && edit == null) open = list?.firstOrNull()
    }
    androidx.activity.compose.BackHandler(open != null || edit != null) { if (edit != null) edit = null else open = null }

    Column(Modifier.fillMaxSize().background(p.background).imePadding()) {
        Row(Modifier.fillMaxWidth().statusBarsPadding().height(56.dp).padding(horizontal = 4.dp), verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = { when { edit != null -> edit = null; open != null -> open = null; else -> model.back() } }) {
                Icon(Icons.AutoMirrored.Outlined.ArrowBack, "Zurück", tint = p.text)
            }
            T(
                when { edit != null -> if (edit!!.id == 0L) "Neuer Kontakt" else "Kontakt bearbeiten"; open != null -> ""; else -> "Kontakte" },
                size = 18f, weight = FontWeight.SemiBold, maxLines = 1, modifier = Modifier.padding(start = 4.dp).weight(1f),
            )
            if (edit == null && open == null) IconButton(onClick = { edit = newContact() }) { Icon(Icons.Outlined.Add, "Neuer Kontakt", tint = p.link) }
            if (edit == null && open != null) T(
                "Bearbeiten", size = 15f, weight = FontWeight.SemiBold, color = p.link,
                modifier = Modifier.clip(RoundedCornerShape(8.dp)).clickable { edit = open }.padding(horizontal = 12.dp, vertical = 10.dp),
            )
        }
        val e = edit
        val o = open
        when {
            e != null -> ContactEditor(model, e, onSaved = { saved -> edit = null; open = saved; version++ }, onDeleted = { edit = null; open = null; version++ })
            o != null -> ContactCard(model, o)
            else -> {
                OutlinedTextField(
                    value = query,
                    onValueChange = { query = it },
                    placeholder = { T("Name, Firma, Adresse oder Telefon", size = 14.5f, color = p.text3) },
                    leadingIcon = { Icon(Icons.Outlined.Search, null, tint = p.text3) },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 4.dp),
                    textStyle = androidx.compose.ui.text.TextStyle(fontFamily = Fonts.ui, fontSize = 15.sp, color = p.text),
                    colors = fieldColors(),
                    shape = RoundedCornerShape(12.dp),
                )
                val items = list
                when {
                    items == null -> {}
                    items.isEmpty() -> T(
                        if (query.isBlank()) "Noch keine Kontakte. Tipp: Mails mit Kontaktdaten in der Signatur fragen, ob sie hier gespeichert werden sollen." else "Niemand gefunden.",
                        size = 14f, color = p.text3, modifier = Modifier.padding(16.dp),
                    )
                    else -> LazyColumn(Modifier.weight(1f).navigationBarsPadding()) {
                        var last = ""
                        for (c in items) {
                            if (c.section != last) {
                                last = c.section
                                val s = c.section
                                item(key = "s-$s") { T(s, size = 12f, weight = FontWeight.SemiBold, color = p.text3, modifier = Modifier.padding(start = 20.dp, top = 14.dp, bottom = 4.dp)) }
                            }
                            item(key = c.id) {
                                Row(
                                    Modifier.fillMaxWidth().clickable { open = c }.padding(horizontal = 16.dp, vertical = 8.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                ) {
                                    Avatar(c.initials, c.avatarColor, 40.dp)
                                    Column(Modifier.padding(start = 12.dp).weight(1f)) {
                                        T(c.name, size = 15.5f, weight = FontWeight.Medium, maxLines = 1)
                                        if (c.subtitle.isNotEmpty()) T(c.subtitle, size = 13f, color = p.text2, maxLines = 1)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

/** Ein Kontakt zum Ansehen: groß der Name, darunter tippbare Adressen und Nummern. */
@Composable
private fun ContactCard(model: AppModel, c: Contact) {
    val p = P
    val context = LocalContext.current
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(horizontal = 16.dp).navigationBarsPadding(), horizontalAlignment = Alignment.CenterHorizontally) {
        Avatar(c.initials, c.avatarColor, 72.dp)
        T(c.name, size = 22f, weight = FontWeight.SemiBold, modifier = Modifier.padding(top = 12.dp))
        if (c.company.isNotEmpty() && c.company != c.name) T(c.company, size = 14.5f, color = p.text2)
        Column(Modifier.padding(top = 18.dp).fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            for (mail in c.emails) InfoRow("E-Mail", mail, listOf(
                "Schreiben" to { model.newMail(mail) },
                "Mails" to { model.openMailbox("all-inboxes"); model.updateSearch(mail) },
            ))
            for (phone in c.phones) InfoRow("Telefon", phone, listOf(
                "Anrufen" to { context.startActivity(Intent(Intent.ACTION_DIAL, Uri.parse("tel:" + phone.filter { it.isDigit() || it == '+' }))) },
            ))
            if (c.address.isNotBlank()) InfoRow("Anschrift", c.address, listOf(
                "Karte" to { runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("geo:0,0?q=" + Uri.encode(c.address.replace('\n', ' '))))) } },
            ))
            if (c.notes.isNotBlank()) InfoRow("Notizen", c.notes, emptyList())
            if (c.bookName.isNotEmpty()) T("Adressbuch: " + c.bookName, size = 12.5f, color = p.text3, modifier = Modifier.padding(top = 4.dp, bottom = 20.dp))
        }
    }
}

@Composable
private fun InfoRow(label: String, value: String, actions: List<Pair<String, () -> Unit>>) {
    val p = P
    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(p.surface).padding(horizontal = 14.dp, vertical = 10.dp)) {
        T(label, size = 12f, color = p.text3)
        T(value, size = 15.5f, modifier = Modifier.padding(top = 2.dp))
        if (actions.isNotEmpty()) Row(Modifier.padding(top = 4.dp), horizontalArrangement = Arrangement.spacedBy(4.dp)) {
            for ((name, run) in actions) T(
                name, size = 14f, weight = FontWeight.SemiBold, color = p.link,
                modifier = Modifier.clip(RoundedCornerShape(8.dp)).clickable(onClick = run).padding(horizontal = 6.dp, vertical = 8.dp),
            )
        }
    }
}

@Composable
private fun ContactEditor(model: AppModel, start: Contact, onSaved: (Contact) -> Unit, onDeleted: () -> Unit) {
    val p = P
    val scope = rememberCoroutineScope()
    var c by remember(start) { mutableStateOf(start) }
    var emails by remember(start) { mutableStateOf(start.emails.joinToString("\n")) }
    var phones by remember(start) { mutableStateOf(start.phones.joinToString("\n")) }
    var error by remember { mutableStateOf<String?>(null) }
    fun lines(t: String) = t.split('\n', ',', ';').map { it.trim() }.filter { it.isNotEmpty() }
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(horizontal = 16.dp).navigationBarsPadding()) {
        Input("Vorname", c.firstName, cap = KeyboardCapitalization.Words) { c = c.copy(firstName = it) }
        Input("Nachname", c.lastName, cap = KeyboardCapitalization.Words) { c = c.copy(lastName = it) }
        Input("Firma", c.company, cap = KeyboardCapitalization.Words) { c = c.copy(company = it) }
        Input("E-Mail (eine pro Zeile)", emails, type = KeyboardType.Email, single = false) { emails = it }
        Input("Telefon (eine pro Zeile)", phones, type = KeyboardType.Phone, single = false) { phones = it }
        Input("Anschrift", c.address, single = false, cap = KeyboardCapitalization.Words) { c = c.copy(address = it) }
        Input("Notizen", c.notes, single = false, cap = KeyboardCapitalization.Sentences) { c = c.copy(notes = it) }
        error?.let { T(it, size = 14f, color = p.danger, modifier = Modifier.padding(top = 6.dp)) }
        Row(Modifier.padding(top = 12.dp, bottom = 24.dp), horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
            Box(
                Modifier.clip(RoundedCornerShape(12.dp)).background(p.brand).clickable {
                    val toSave = c.copy(emails = lines(emails), phones = lines(phones))
                    if (toSave.firstName.isBlank() && toSave.lastName.isBlank() && toSave.company.isBlank() && toSave.emails.isEmpty()) {
                        error = "Trag mindestens einen Namen, eine Firma oder eine E-Mail ein."
                        return@clickable
                    }
                    scope.launch {
                        Core.call { it.saveContact(toSave) }
                            .onSuccess { model.toast("Kontakt gespeichert"); onSaved(it) }
                            .onFailure { error = it.message }
                    }
                }.padding(horizontal = 20.dp, vertical = 12.dp),
            ) { T("Speichern", size = 15f, weight = FontWeight.SemiBold, color = Color.White) }
            if (c.id != 0L) T(
                "Löschen", size = 14.5f, weight = FontWeight.SemiBold, color = p.danger,
                modifier = Modifier.clip(RoundedCornerShape(8.dp)).clickable {
                    scope.launch { Core.call { it.deleteContact(c.id) }; model.toast("Kontakt gelöscht"); onDeleted() }
                }.padding(horizontal = 8.dp, vertical = 10.dp),
            )
        }
    }
}

@Composable
private fun Input(
    label: String,
    value: String,
    type: KeyboardType = KeyboardType.Text,
    single: Boolean = true,
    cap: KeyboardCapitalization = KeyboardCapitalization.None,
    onChange: (String) -> Unit,
) {
    OutlinedTextField(
        value = value,
        onValueChange = onChange,
        label = { T(label, size = 13f, color = P.text3) },
        singleLine = single,
        minLines = if (single) 1 else 2,
        keyboardOptions = KeyboardOptions(keyboardType = type, capitalization = cap),
        modifier = Modifier.fillMaxWidth().padding(bottom = 6.dp),
        textStyle = androidx.compose.ui.text.TextStyle(fontFamily = Fonts.ui, fontSize = 15.sp, color = P.text),
        colors = fieldColors(),
        shape = RoundedCornerShape(12.dp),
    )
}
