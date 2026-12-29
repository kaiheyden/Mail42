# Links aus Mail42 im passenden Bereich

Vorbereitete Änderung für Mail42. Sie ist **nicht** in Mail42 eingebaut; ob und wann, entscheidet Kai.

Tippt man in einer Mail auf einen Link und ist Browse42 der Standardbrowser, sagt Mail42 dazu, in welchem Konto
die Mail liegt. Browse42 öffnet den Link dann im Bereich Klug oder Privat. Ist ein anderer Browser Standard,
bleibt alles wie bisher, und der andere Browser erfährt die Adresse des Kontos nicht.

| Datei | Stand von Mail42 | Inhalt |
| --- | --- | --- |
| `android.patch` | `004758cac3ce1ae24b3ee3b526f4d769f64c8b3f` | Kern: `message_account`, Android: Intent-Zusatz `de.klug.browse42.MAIL_ACCOUNT` |
| `mac.patch` | `ce1f4ced43cda842e3b16a0063a79a86113cea42` | Kern: `message_account`, Mac: `browse42-mail://open?account=…&url=…` |

Die Änderung am Kern ist in beiden Dateien gleich. Einspielen im passenden Zweig von Mail42: `git apply android.patch`.
Windows, iPhone und Linux sind nicht dabei. Browse42 für Windows versteht `browse42-mail://` schon.

Der Lauf „Mail42-Änderung prüfen“ baut die Mac-Fassung nur zur Probe und veröffentlicht nichts.
