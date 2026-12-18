# Öffentliche Produktpräsentation

Designreferenz: freigegebene JStudios-GitHub-Designvorschau v3.2 vom 11.12.2026.

- Banner mit originalen Glyphen und Light-/Dark-Variante; reduzierte Animationen respektieren.
- Sapphire-Farbpalette, farbige Plattformsymbole, native Überschriften.
- Gerätebilder verlinken direkt auf die vollständige hochauflösende Bilddatei einschließlich Rahmen (Raw-URL), nicht auf die GitHub-Dateiansicht.
- Detailbilder erscheinen in nativen GitHub-Tabellenkarten und verlinken direkt auf die vollständige Aufnahme. Keine Release-Anzahlen in der Produktpräsentation.
- Kurze Produkttexte; Installationsdetails und bekannte Einschränkungen stehen in der Hilfe.
- Keine Veränderungen an Lizenztexten, Release-Tags, Assets oder OTA-Manifeste durch die Präsentationspflege.

## Release-Dokumentation aktualisieren

Nach abgeschlossener und verifizierter Veröffentlichung auf Basis des aktuellen öffentlichen main:

    python scripts/refresh-public-presentation.py
    python scripts/refresh-public-presentation.py --check

Das Skript liest veröffentlichte GitHub-Release-Metadaten, prüft den aktiven Stable-Katalog (bei historischen Pilot-Releases den Pilot-Katalog) nur lesend und aktualisiert markierte Bereiche von README, RELEASES, CHANGELOG, die Versionsgrafiken und docs/public-release.json. Archiv-Prereleases sind nicht als Stable zulässig; die historischen Identitäten bleiben erhalten. Fehler führen zu einem Abbruch ohne Veränderungen an Release-Artefakten. Der Katalogabgleich ersetzt keine Signaturprüfung der Release-Pipeline.

Die Aktualisierung erfolgt als separater Dokumentationscommit erst nach den bestehenden Release-Gates. Nicht während der Veröffentlichung ausführen. Der öffentliche Source-Export muss sämtliche Präsentationsdateien beibehalten; eine spätere Pipeline-Integration ist vor Produktivaktivierung zu prüfen. Der Release-Index darf nicht aus GitHubs Veröffentlichungsreihenfolge rekonstruiert werden.

## Medien

Die hochauflösenden PNGs sind die Klickziele. WebP-Vorschauen reduzieren die Ladezeit. Alle UI-Daten stammen aus der separaten Showcase-Umgebung; die Bilder dokumentieren die tatsächliche Oberfläche.

Die Produktpräsentation wird ohne externe Grafikdienste gepflegt.

## Release-Engineering-Learning b96

Die immutable b96-Releases enthalten nur digestgebundene OTA-Dateinamen und SHA256SUMS.txt. Die öffentliche Präsentation verlinkt diese stabilen Dateien mit lesbaren Linktexten; bestehende Assets oder Tags werden nicht umbenannt oder ersetzt. Bei künftigen Veröffentlichungen vor dem Aktivieren der Immutability sowohl digestgebundene OTA-Dateien als auch lesbare manuelle APK-/Setup-Dateien (byteidentisch, Hash und Größe geprüft) bereitstellen, Prüfsummen für alle angebotenen Dateien abgleichen und Stable explizit als Latest setzen. Pilot-Migrationsreleases bleiben separat erhalten. Präsentations- und Website-Audit-Verträge vor Veröffentlichung mit den tatsächlichen Asset-Namen prüfen; der Stable-Titel `Skolary v<Version> b<Build> – Stable OTA` bleibt für die Versionszuordnung erhalten.
