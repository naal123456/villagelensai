# Travel photo reading candidate

Owner field feedback on December 6 confirmed that the mobile gallery fixes were
working well. In Akihabara, the owner used VillageLens to understand Japanese
product backs before making purchases. The owner also read Chinese text at
Hong Kong airport. The report does not establish which spoken Chinese variety
would be appropriate for that text.

## Candidate behavior

In `/a/` English mode, **New photo language** defaults to **Auto** and also
offers Spanish, Catalan, Portuguese, Arabic, and French. The chosen option stays
selected on the phone for new camera and photo-library captures. Auto keeps the existing
immediate Kannada and English reader and uses the cloud reader's detected
languages when available. An explicit selection uses the corresponding local
recognition model. Catalan also loads Spanish and English, and Arabic also
loads French and English for mixed signs. The existing word and sentence
controls use the source-language label when the image evidence supplies one,
then read the English translation.

Source playback uses Spain Spanish, Catalan, European Portuguese, Modern Standard
Arabic, and French. The English image reader
preserves prices, times, units, and negation and prompts for separate readings
when parallel text on a sign disagrees.

## Itinerary

- Barcelona uses Catalan and Spanish for printed material, including signs.
  [Turisme de Barcelona](https://bid.barcelonaturisme.com/wv3/en/page/45/language.html)
- Madrid and Málaga use the Spanish photo reader. Málaga's spoken Andalusian
  varieties belong in later conversation validation.
  [Junta de Andalucía](https://edea.juntadeandalucia.es/bancorecursos/file/e1a39488-708f-44e3-ae20-94be3014289a/1/es-an_2021062512_9203540.zip/Andaluz.pdf)
- Gibraltar uses English for official signs. The photo reader also handles
  Spanish text. Spoken Llanito is a separate conversation test.
  [Visit Gibraltar](https://www.visitgibraltar.gi/general-info)
- Lisbon and the confirmed Pena Palace stop in Sintra use European Portuguese.
  [Parques de Sintra](https://www.parquesdesintra.pt/pt/parques-monumentos/parque-e-palacio-nacional-da-pena/)
- Tangier uses the Arabic or French photo option as appropriate. The museum
  sample includes Amazigh script alongside Arabic and French. Recognition
  and source playback are available for Arabic and French.
  Spoken Darija belongs in later conversation validation.
  [Moroccan National Tourist Office](https://www.visitmorocco.com/en/useful-information)

## Validation

The [public samples](../tests/fixtures/travel/README.md) exercise Spanish
vehicle restrictions, a Catalan street plaque, Portuguese warnings, Arabic
wayfinding, and the French line on Tangier's Kasbah Museum sign. Local capture
recognized the test phrases in all five fixtures with Tesseract 5.5.1 and
repository-local models. The uncropped photos contained background false
positives and errors in small print. The Arabic line on the Tangier museum sign,
a worn Marrakesh street plaque, and a slanted bilingual camping warning were
also difficult for the local reader.

API tests exercise the captured text, language routing, Arabic right-to-left
word order, and preservation of the full source text in the translation
request. Browser logic tests exercise source pronunciation routing and play the
English translation after the source phrase with mocked speech. These checks
keep provider calls and storage outside local validation.

## Deployment checkpoint

Candidate version `2026-12-06.1` is local. The prior production release is
`2026-10-06.1` on revision `vlens-a-00166-tav`. The existing Cloud Run limits
for a subsequent candidate are minimum zero, maximum one, concurrency eight,
and a 3,600-second timeout. The candidate uses the existing server-side
credentials and providers for the photo reader.

Before promotion, record the serving revisions and immutable image digest.
Verify the sample photos on the candidate and check a new camera capture
and Kannada audio on physical iPhone Safari at the public URL. If production
is promoted from the recorded prior revision, rollback is to route traffic
back to `vlens-a-00166-tav`.
