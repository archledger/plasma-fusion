<!--
SPDX-FileCopyrightText: 2026 jmber <8820215+jmber@users.noreply.github.com>
SPDX-License-Identifier: CC-BY-SA-4.0
-->

# Glossar Deutsch für Plasma Fusion (an KDE-Plasma-Terminologie orientiert)

Anrede: wie KDE "Sie"-Form vermeiden, wo möglich neutral/infinitiv ("Einstellungen öffnen", nicht "Öffnen Sie die Einstellungen").
Knappe UI-Texte, keine Satzzeichen ergänzen, die im Original fehlen. Großschreibung deutsch korrekt.

| Englisch | Deutsch |
|---|---|
| Settings | Einstellungen |
| Quick Settings | Schnelleinstellungen |
| System Settings | Systemeinstellungen |
| Desktop (Plasma) | Arbeitsfläche |
| Workspace / Virtual desktop | Arbeitsfläche / virtuelle Arbeitsfläche |
| Panel | Kontrollleiste |
| Dock | Dock |
| Launcher / App launcher | Anwendungsstarter |
| App / Application | App (kurz) / Anwendung |
| Widget | Widget |
| Wallpaper | Hintergrundbild |
| Accent color | Akzentfarbe |
| Theme | Design |
| Dark / Light | Dunkel / Hell |
| Notification(s) | Benachrichtigung(en) |
| Do Not Disturb | Nicht stören |
| Lock screen | Sperrbildschirm |
| Lock (verb) | Sperren |
| Log out | Abmelden |
| Switch user | Benutzer wechseln |
| Sleep | Standby |
| Hibernate | Ruhezustand |
| Restart | Neu starten |
| Shut down | Herunterfahren |
| Window | Fenster |
| Tiling / Tile | Kacheln / Kachel |
| Snap | Einrasten |
| Overview | Übersicht |
| Task switcher / Window switcher | Fensterwechsler |
| Clipboard | Zwischenablage |
| Screenshot | Bildschirmfoto |
| Screen recording | Bildschirmaufnahme |
| Brightness | Helligkeit |
| Volume | Lautstärke |
| Mute / Unmute | Stummschalten / Stummschaltung aufheben |
| Battery | Akku |
| Power profile | Energieprofil |
| Performance / Balanced / Power Save | Leistung / Ausgewogen / Energiesparmodus |
| Wi-Fi | WLAN |
| Bluetooth | Bluetooth |
| Airplane mode | Flugmodus |
| Night Light | Nachtfarben |
| Weather | Wetter |
| Calendar | Kalender |
| Search | Suchen / Suche |
| Pin / Unpin | Anheften / Lösen |
| Cancel / Apply / OK / Close | Abbrechen / Anwenden / OK / Schließen |

Feste Regeln:
- Platzhalter (%1, %2, %n), HTML-Tags, Entities (`&amp;`) und Tastenkürzel-Markierungen (`&`) unverändert übernehmen; Reihenfolge der Platzhalter darf sich ändern.
- Plural: msgstr[0] = Singular, msgstr[1] = Plural.
- msgctxt nie ändern. Produktnamen (Plasma Fusion, KDE, KWin, Quick Look als Produktname) nicht übersetzen.
- Bei Unsicherheit: vorhandene KDE-Übersetzungen als Referenz nutzen: `msgunfmt /usr/share/locale/de/LC_MESSAGES/<katalog>.mo | grep -A1 'msgid "Text"'` (z. B. plasma_applet_org.kde.plasma.*.mo, kcm_*.mo, plasmashell.mo, kwin.mo).
