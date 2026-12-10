# G700 Mac

Eigenständiger macOS-Editor für die gespeicherten Profile der Logitech G700 mit USB-Empfänger 046d:c531. Keine Bridge und keine Windows-Software erforderlich.

## Benutzung

1. `G700 Mac.app` öffnen und den G700-Empfänger direkt am Mac anschließen.
2. Unter **System Settings → Privacy & Security → Input Monitoring** die App **G700 Mac** erlauben, danach die App neu öffnen.
3. Falls Karabiner-Elements den Empfänger belegt: **Devices → USB Receiver (Keyboard) → Modify events** vorübergehend ausschalten. Nach dem Bearbeiten wieder einschalten. Andere Geräte bleiben unverändert.
4. Maus bewegen und **Von Maus lesen** anklicken. Die vorhandenen aktivierten Profile werden gelesen und automatisch gesichert.
5. Unter **Tasten** die 13 Zuordnungen bearbeiten: Maustasten 1–16, Tastenkombinationen, F1–F24, Mediensteuerung, DPI- und Profilwechsel. **Unverändert** erhält auch vorhandene Makros und unbekannte Zuordnungen. Neue Ablaufmakros werden nicht erstellt.
6. Unter **DPI** die fünf Stufen bearbeiten. X/Y erlauben getrennte Empfindlichkeit; gleiche Werte wirken gleichmäßig. Zweimal 0 deaktiviert eine Stufe. Die bestehende Startstufe muss aktiv bleiben. Hardwarewerte werden auf die nächste unterstützte Auflösung gerundet.
7. **Auf Maus speichern** schreibt ausschließlich das ausgewählte Profil und prüft danach die gesamten 512 Bytes inklusive CRC. Währenddessen Empfänger nicht abziehen und Maus wach halten.

Zum Wechseln der DPI an der Maus einer Taste **DPI wechseln**, **DPI erhöhen** oder **DPI verringern** zuweisen. Die Belegung bleibt gespeichert; diese App muss danach nicht laufen. Tastennamen entsprechen USB-Tastenpositionen; die aktive macOS-Tastaturbelegung bestimmt das Zeichen.

## Sicherung und Wiederherstellung

Die Schaltfläche **Sicherungen** öffnet `~/Library/Application Support/G700 Mac/Backups`. Vor jedem Schreiben entsteht eine weitere geprüfte Sicherung. **Backup laden…** lädt eine Sicherung zunächst zur Prüfung in den Editor; erst **Auf Maus speichern** übernimmt sie.

Bei unterbrochenem Speichern wird das vorherige Profil automatisch wiederhergestellt. Falls das fehlschlägt, erlaubt **File → Backup direkt wiederherstellen…** die Wiederherstellung auch ohne erfolgreiches Einlesen. Dafür die passende zuvor erstellte JSON-Sicherung auswählen.

Bestehende aktivierte Profile werden unterstützt; Profile werden nicht neu angelegt oder gelöscht. Nichtnull-Profiloffsets werden abgelehnt. Das Profilverzeichnis, Firmware, Metadaten und bestehende DPI-LED-Muster werden nicht umgeschrieben.

## Bauen und prüfen

```sh
zsh build.sh
zsh test.sh
```

Benötigt macOS 13 oder neuer und Xcode Command Line Tools. Keine Drittanbieter-Abhängigkeiten. Die gebaute App ist lokal ad hoc signiert; nach einem Neubau muss der bestehende Eintrag in Input Monitoring gegebenenfalls entfernt und die aktuelle App erneut hinzugefügt werden.

Offline geprüft: DPI-Codierung, unveränderte Profilbytes, Tastenzuordnungen, Sicherungen, Schreibprüfung, Rücknahme nach simulierter Übertragungsunterbrechung, Schutz vor zwischenzeitlich geänderten Profilen und Wiederherstellung eines beschädigten Profils. Der neue Editor hat noch keine Hardwareänderungen vorgenommen; ein Hardwaretest mit seinem eigenen macOS-Freigabeeintrag steht aus.

Protokollreferenzen: [libratbag G700-Empfänger und DPI-Kalibrierung](https://github.com/libratbag/libratbag/blob/master/data/devices/logitech-g700-wireless.device), [HID++-Profilformat](https://github.com/libratbag/libratbag/blob/master/src/hidpp10.c). Die Swift-Implementierung verwendet die bereits lokal geprüfte HID++-Kommunikation.
