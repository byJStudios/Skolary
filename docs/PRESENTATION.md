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

Das Skript liest veröffentlichte GitHub-Release-Metadaten, prüft den aktiven Pilot-Katalog nur lesend und aktualisiert markierte Bereiche von README, RELEASES, CHANGELOG, die Versionsgrafiken und docs/public-release.json. Archiv-Prereleases sind nicht als Stable zulässig; die historischen Identitäten bleiben erhalten. Fehler führen zu einem Abbruch ohne Veränderungen an Release-Artefakten. Der Katalogabgleich ersetzt keine Signaturprüfung der Release-Pipeline.

Die Aktualisierung erfolgt als separater Dokumentationscommit erst nach den bestehenden Release-Gates. Nicht während der Veröffentlichung ausführen. Der öffentliche Source-Export muss sämtliche Präsentationsdateien beibehalten; eine spätere Pipeline-Integration ist vor Produktivaktivierung zu prüfen. Der Release-Index darf nicht aus GitHubs Veröffentlichungsreihenfolge rekonstruiert werden.

## Medien

Die hochauflösenden PNGs sind die Klickziele. WebP-Vorschauen reduzieren die Ladezeit. Alle UI-Daten stammen aus der separaten Showcase-Umgebung; die Bilder dokumentieren die tatsächliche Oberfläche.

Die Produktpräsentation wird ohne externe Grafikdienste gepflegt.
