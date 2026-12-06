import AppKit
import Foundation

/// Updates vom eigenen Server, wie unter Windows. Suchen, Laden und Prüfen der Unterschrift macht der Kern
/// (auf dem Mac mit den Freigaben `stabil-mac.json` bzw. `test-mac.json` und einer .dmg-Datei).
/// Hier wird nur die geprüfte Datei eingespielt: Mail42 beendet sich, ein kleines Skript wartet darauf,
/// tauscht Mail42.app gegen die neue Version aus und startet sie wieder.
enum Updater {
    static var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0"
    }

    /// Wahr, wenn eine Adresse eingetragen ist und diese Ausgabe den Schlüssel der Firma enthält.
    static func ready(_ setup: UpdateSetup) -> Bool { setup.available && !setup.url.isEmpty }

    static func check() async throws -> UpdateInfo {
        let version = currentVersion
        return try await AppCore.run { try $0.checkUpdate(currentVersion: version) }
    }

    /// Wohin die neue Version kommt, oder ein verständlicher Fehler, wenn das nicht geht.
    private static func appLocation() throws -> URL {
        let app = Bundle.main.bundleURL
        let folder = app.deletingLastPathComponent()
        guard app.pathExtension == "app", !app.path.hasPrefix("/Volumes/"),
              FileManager.default.isWritableFile(atPath: folder.path) else {
            throw UpdateFailure("Mail42 läuft nicht aus dem Programme-Ordner. Zieh Mail42 zuerst aus dem Fenster der .dmg-Datei in „Programme“ und starte es von dort.")
        }
        return app
    }

    /// Lädt die freigegebene Version, startet das Einspielen und beendet Mail42.
    @MainActor
    static func install() async throws {
        let app = try appLocation()
        let version = currentVersion
        let dmg = try await AppCore.run { try $0.downloadUpdate(currentVersion: version) }
        Log.write("Update wird installiert: \(dmg)")
        let folder = (dmg as NSString).deletingLastPathComponent
        let script = (folder as NSString).appendingPathComponent("einspielen.sh")
        try installScript.write(toFile: script, atomically: true, encoding: .utf8)
        let log = (AppCore.dataDir as NSString).appendingPathComponent("mail42.log")

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [script, String(ProcessInfo.processInfo.processIdentifier), dmg, app.path, log]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        NSApp.terminate(nil)
    }

    /// Wartet, bis Mail42 beendet ist, kopiert die neue App aus der geprüften .dmg-Datei neben die alte
    /// und tauscht erst dann. Geht etwas schief, bleibt die alte Version unverändert und startet wieder.
    private static let installScript = #"""
    #!/bin/sh
    pid="$1"; dmg="$2"; app="$3"; log="$4"
    exec >>"$log" 2>&1
    echo "$(date '+%Y-%m-%d %H:%M:%S') Update: warte auf das Ende von Mail42"
    n=0
    while kill -0 "$pid" 2>/dev/null && [ $n -lt 120 ]; do sleep 0.5; n=$((n+1)); done
    mnt="$(mktemp -d /tmp/mail42-update.XXXXXX)"
    if hdiutil attach -nobrowse -readonly -noautoopen -quiet -mountpoint "$mnt" "$dmg"; then
      new="$app.neu"; old="$app.alt"
      rm -rf "$new" "$old"
      if [ -d "$mnt/Mail42.app" ] && ditto "$mnt/Mail42.app" "$new"; then
        hdiutil detach "$mnt" -quiet || hdiutil detach "$mnt" -force -quiet
        xattr -dr com.apple.quarantine "$new" 2>/dev/null
        if mv "$app" "$old"; then
          if mv "$new" "$app"; then
            rm -rf "$old"
            echo "$(date '+%Y-%m-%d %H:%M:%S') Update: neue Version eingespielt"
          else
            mv "$old" "$app"
            echo "$(date '+%Y-%m-%d %H:%M:%S') Update: Austausch fehlgeschlagen, alte Version bleibt"
          fi
        fi
        rm -rf "$new"
      else
        hdiutil detach "$mnt" -quiet
        echo "$(date '+%Y-%m-%d %H:%M:%S') Update: Kopieren fehlgeschlagen, alte Version bleibt"
      fi
    else
      echo "$(date '+%Y-%m-%d %H:%M:%S') Update: Abbild ließ sich nicht öffnen"
    fi
    rmdir "$mnt" 2>/dev/null
    rm -f "$dmg"
    open "$app"
    """#
}

struct UpdateFailure: LocalizedError {
    let text: String
    init(_ text: String) { self.text = text }
    var errorDescription: String? { text }
}
