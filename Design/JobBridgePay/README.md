# JobBridge Pay

Die blaue Karte in der Jobliste zeigt den Gesamtverdienst und die Anzahl bezahlter Jobs. Die Zahl kommt aus der bisherigen Übersicht. Der Server liefert nur die letzten zehn Änderungen mit. Daraus zeigt die App die bezahlten Jobs, ohne die Summe aus diesem Ausschnitt neu zu berechnen.

Ein Tipp auf das Bild in der Übersicht öffnet die ganze Karte. Beides sind Entwürfe. Vor einer Veröffentlichung die Freigabe für das Kartenlogo klären oder eine Variante ohne Fremdmarke verwenden.

## Nächster Schritt für die Work-Version

- Auch dort die Einrichtung von Zahlungsmitteln und Auszahlungen aus Jobangebot, Bewerbung und Profil entfernen. Die Vergütung pro Stunde oder Auftrag bleibt sichtbar.
- Zuerst klären, wie beide Seiten einen bar bezahlten Job bestätigen und wie sie einen falschen Betrag korrigieren können. Ein abgeschlossener Job allein belegt noch keine Bezahlung.
- Bestehende Verdienste übernehmen. Eindeutige Termine verhindern, dass derselbe Verdienst beim Wechsel zweimal zählt. Für Korrekturen und offene Fälle muss der Support erreichbar bleiben.
- Vor der Umstellung zusammen mit der Webplattform prüfen, ob der Server Angebote und Bewerbungen ohne Zahlungseinrichtung zulässt. Elternfreigaben und Nachweise bleiben Voraussetzung.
- Dasselbe Testkonto in Work und iOS prüfen. Gesamtverdienst und Anzahl müssen nach Bestätigung, Korrektur und erneutem Laden übereinstimmen.

## Bilder neu rendern

Die beiden Ansichten stammen aus Blender 4.4. Die Kontur der Brücke liegt in `bridge.json`, die Schrift in `app-ios/Fonts`. Die Befehle laufen vom Stammverzeichnis des Projekts aus.

```sh
blender --factory-startup --background --threads 1 --python-exit-code 1 --python Design/JobBridgePay/karte.py -- /tmp/pay-detail 1792 17 --save
blender --factory-startup --background --threads 1 --python-exit-code 1 --python Design/JobBridgePay/karte.py -- /tmp/pay-full 1472 15 --full --save
```

Jeder Ordner enthält ein Bild und die bearbeitbare Szene. Nur die beiden Bilder kommen in die App, als `PayCardDetail` und `PayCardFull`.
