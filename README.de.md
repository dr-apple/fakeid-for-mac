<img src="docs/icon.png" width="96" align="left" alt="">

# FakeID for Mac

[English](README.md) · **Deutsch**

Entsperrt den Sperrbildschirm deines Macs, wenn die Webcam dich erkennt. Kostenlos, Open Source, komplett auf deinem Mac.

<br clear="left">

[![Video: „Face ID für jeden Mac“ – FakeID for Mac auf YouTube](docs/video.jpg)](https://youtu.be/1__aYn6X0UU)

▶ **[Video auf YouTube ansehen](https://youtu.be/1__aYn6X0UU)** (gut 3½ Minuten): So funktioniert es, Einrichtung, Entsperren, die Lichtprüfung gegen Fotos und Videos, Passwortfenster und die Sicherungen. Dazu gibt es einen [40-Sekunden-Short](https://youtube.com/shorts/5XxtqTSALYA).

> **Komfort, kein Tresor.** Eine Webcam hat keinen Tiefensensor. Die Lichtprüfung (unten) soll Fotos und Videos auf dem Handy aufhalten, mit einer Maske oder Spezialausrüstung kann ein entschlossener Angreifer aber trotzdem durchkommen, und in einem vertrauten Netzwerk reicht ein ausgedrucktes Foto. Ist das für dich nicht akzeptabel, nutze FakeID nicht.

> **Stand: 0.x, früh.** Gesichtsvergleich, Sicherheitslogik und Updater werden automatisch getestet. Einrichtung und Entsperren am Sperrbildschirm sind auf einem Intel-Mac mit macOS 15 bestätigt; das Ausfüllen von Passwortfenstern ist neu und noch nicht auf echten Macs bestätigt. Rückmeldungen sind willkommen.

## So funktioniert es

1. Du weckst den gesperrten Mac. Erst jetzt geht die Kamera an, für höchstens zwei Minuten. Sperrst du von Hand, während du davor sitzt, wird das nicht gleich rückgängig gemacht: Eingaben in den ersten fünf Sekunden zählen nicht.
2. Apples Vision-Framework findet dein Gesicht, [AuraFace](https://huggingface.co/fal/AuraFace-v1) macht daraus auf der Neural Engine 512 Zahlen, und die werden mit deiner Einrichtung verglichen.
3. Du blinzelst.
4. Der Bildschirm leuchtet etwa zwei Sekunden rot und blau in zufälliger Reihenfolge. Ein echtes Gesicht wirft dieses Licht zurück, ein Handydisplay leuchtet selbst und kaum anders, und ein aufgezeichnetes Video kann die Reihenfolge nicht kennen. Danach wird dein Gesicht noch einmal erkannt. In Netzwerken, denen du vertraust, entfallen Schritt 3 und 4. Die Lichtprüfung lässt sich unter *Sicherheit* abschalten; bei sehr hellem Tageslicht ist sie schwächer.
4. FakeID tippt dein Passwort und prüft vor jeder Taste, ob der Bildschirm noch gesperrt ist.

Eine Statuszeile auf dem Sperrbildschirm zeigt, was gerade passiert (in die Kamera schauen, blinzeln, entsperren, nicht erkannt oder warum FakeID aus ist). macOS blendet dort App-Fenster aus, daher nutzt sie eine nicht dokumentierte Ebene des WindowServers; sie lässt sich unter *Allgemein* abschalten und bleibt einfach weg, falls ein macOS-Update diese Ebene entfernt.

## Passwortfenster (standardmäßig aus)

FakeID kann auch die eigenen Passwortfenster von macOS ausfüllen: Administrator-Abfragen, Systemeinstellungen, Schlüsselbund, die Passwörter-App. Unter *Sicherheit* einschalten, dann bei offenem Fenster **⌃⌥⌘F** drücken (oder den eingeblendeten Knopf) und blinzeln.

- **Ohne Kürzel oder Knopf passiert nichts.** Jedes Programm kann ein echtes Administrator-Fenster öffnen. Würde dein Gesicht allein genügen, könnte Schadsoftware es bestätigen lassen, während du Mails liest. Lies, wofür das Fenster ist: Das kann FakeID nicht beurteilen.
- Blinzeln und Lichtprüfung sind immer nötig, auch in vertrauten Netzwerken.
- Das Passwort geht nur an Prozesse, die Apple als `SecurityAgent`, LocalAuthentication-Fenster oder Passwörter-App signiert hat und die das aktive Passwortfeld besitzen. Das wird vor jeder Taste erneut geprüft. Ein Versuch je Fenster.
- FakeID beantwortet nie seine eigenen Abfragen.

Nicht abgedeckt: Webseiten und eigene Passwortfelder anderer Apps (mit Absicht), `sudo` im Terminal, FileVault und die Anmeldung nach einem Neustart sowie Fenster, die nur Touch ID zeigen, bis du das Passwort wählst.

Die Seite *Test* probiert alles aus, auch ein echtes Fenster, ohne etwas zu ändern.

## Schutzmaßnahmen

- Nichts wird hochgeladen. Einzige Netzwerkverbindung ist die Update-Suche bei GitHub.
- Das Gesicht liegt als Zahlen vor, nie als Bild, AES-GCM-verschlüsselt mit einem Schlüssel im Schlüsselbund; die Datei ist nur für dich lesbar.
- Das Passwort liegt im Anmelde-Schlüsselbund und wird vor dem Speichern von macOS geprüft.
- Nötig sind mehrere passende Bilder desselben, lückenlos verfolgten Gesichts, und nach dem Blinzeln noch eines.
- Gesicht einrichten, Netzwerk vertrauen, Erkennung lockern und Passwortfenster einschalten gehen nur mit Touch ID oder Passwort.
- Nach zwei abgelehnten Passwörtern ist FakeID aus, bis du das Passwort neu speicherst. Nach fünf Scans mit unbekannten Gesichtern, bis du von Hand entsperrst.
- Hardened Runtime, keine Fremdbibliotheken.

### Wovor es nicht schützt

- Masken und aufwendige Aufbauten, siehe oben. Die Schwellen der Lichtprüfung beruhen auf Messungen; die Test-Seite zeigt ihre Werte (Reaktion, Übereinstimmung, Hintergrund), damit du den Abstand auf deinem Mac siehst.
- Programme, die schon unter deinem Account laufen. Sie können zum Beispiel Einstellungen von FakeID ändern.
- Die erste Anmeldung nach einem Neustart. FileVault braucht immer das Passwort selbst.
- Vertraute Netzwerke werden an der Hardware-Adresse des Routers erkannt, die ein Angreifer nachahmen kann.

## Genauigkeit

Gemessen mit `fakeid-bench`, also der Pipeline der App, an den 6000 Paaren von [LFW](http://vis-www.cs.umass.edu/lfw/) (1 ohne erkanntes Gesicht), je ein Bild gegen ein Bild:

| Schwelle | Fremde akzeptiert | Richtige Person verpasst |
|---|---|---|
| 0,30 | 0,067 % | 2,2 % |
| 0,35 | 0,033 % | 3,9 % |
| **0,45 (Standard)** | 0 von 3000 | 12,6 % |
| **0,55 (streng)** | 0 von 3000 | 33,6 % |

Der höchste Wert zweier verschiedener Personen war 0,360. 3000 Paare belegen eine Rate unter etwa 0,1 %, nicht mehr, und nahe Verwandte sind nicht abgedeckt. In der App wirst du mehrmals pro Sekunde mit 20 Vektoren deiner eigenen Kamera verglichen, Fehlversuche sollten also seltener sein.

## Installation

Benötigt macOS 14 oder neuer und eine Kamera.

1. ZIP von [Releases](https://github.com/dr-apple/fakeid-for-mac/releases/latest) laden und `FakeID.app` nach `/Applications` bewegen.
2. Die App ist mit einem eigenen Zertifikat signiert und **nicht von Apple notarisiert**, macOS blockiert daher den ersten Start. Erlaube sie unter Systemeinstellungen → Datenschutz & Sicherheit → *Dennoch öffnen*, oder:
   ```bash
   xattr -dr com.apple.quarantine /Applications/FakeID.app
   ```
   Wenn du keiner fertigen App vertrauen willst, baue sie selbst (unten).
3. Die vier Schritte im Fenster durchgehen, dann alles auf der Seite *Test* ausprobieren.

### Entfernen

*Sicherheit → Alle Daten löschen*, *Beim Anmelden öffnen* ausschalten, beenden und die App löschen.

## Updates

FakeID sucht alle sechs Stunden bei GitHub (abschaltbar) und installiert auf deinen Klick. Dafür muss alles gelten:

1. `update.json` trägt eine gültige Ed25519-Signatur des Schlüssels, der in deiner Kopie steckt,
2. die Version ist neuer,
3. das Archiv hat die dort genannte Größe und SHA-256,
4. die neue App erfüllt die Signatur-Anforderung der laufenden.

macOS bindet Schlüsselbund-Einträge von Apps ohne Apple-Team-ID an den exakten Build. Deshalb übergibt die alte Version sie der neuen durch eine anonyme Pipe, nachdem sie die Signatur des laufenden Prozesses geprüft hat (`Sources/FakeID/Handover.swift`).

## Selbst bauen

```bash
git clone https://github.com/dr-apple/fakeid-for-mac && cd fakeid-for-mac
swift test
./build.sh install
```

`build.sh` lädt das konvertierte Modell und prüft die Prüfsumme. Selbst konvertieren: `scripts/convert_model.py`. Eigene Builds sind ad hoc signiert: Sie können keine Updates installieren und verlieren bei jedem Neubau ihre Freigaben. `scripts/setup-signing.sh` erzeugt eine eigene Identität; Forks sollten das tun und die URLs ändern.

Für Maintainer: `./release.sh 1.2.0 "Was ist neu"`.

## Lizenz

MIT, siehe [LICENSE](LICENSE). AuraFace steht unter Apache-2.0, siehe [THIRD_PARTY.md](THIRD_PARTY.md).

Inspiriert von der Idee von [FaceUnlock](https://faceunlock.arvidson.tech/de/) von Arvidson Tech; komplett neu geschrieben, kein gemeinsamer Code, keine übernommenen Inhalte, keine Verbindung. Keine Verbindung zu Apple.
