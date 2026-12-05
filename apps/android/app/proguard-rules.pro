# Die Brücke zum Kern (UniFFI) und JNA arbeiten mit Reflexion: nichts davon umbenennen oder entfernen.
-keep class com.sun.jna.** { *; }
-keep class * implements com.sun.jna.** { *; }
-keep class de.klug.mail42.core.** { *; }
-dontwarn java.awt.**
-dontwarn com.sun.jna.**
