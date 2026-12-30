# Wortschatz

**A visual iPhone app for mastering German vocabulary (A1–B1): articles, plurals, verb forms and pronunciation.**

Created and maintained by **Felipe Vélez Moreno**.

![Platform](https://img.shields.io/badge/platform-iOS%2018%2B-blue)
![Swift](https://img.shields.io/badge/Swift-SwiftUI%20%7C%20SwiftData-orange)
![License](https://img.shields.io/badge/license-MIT-green)

<p align="center">
  <img src="docs/screenshots/01-home.png" width="200" alt="Home screen">
  <img src="docs/screenshots/03-noun-checked.png" width="200" alt="Noun card after checking">
  <img src="docs/screenshots/05-verb-revealed.png" width="200" alt="Verb card">
  <img src="docs/screenshots/06-conjugation.png" width="200" alt="Conjugation sheet">
</p>

Wortschatz turns the official Goethe-Zertifikat word lists (≈ 3,000 words) into flash cards built for
visual learners. Every noun is colour- and shape-coded by gender, the stressed syllable is underlined, and
the app keeps bringing back the words you get wrong, without ever fully forgetting the ones you already know.

The interface is entirely in German, so you practise the language while using the app.

---

## Features

### Learning
- **Noun cards:** pick the article (`der` / `die` / `das`) and type the plural. Both are checked; double-gender
  nouns (e.g. *der/die Bekannte*) accept either article.
- **Plural hint:** a lightbulb reveals the plural pattern (e.g. `¨-e`). It disappears once the word is close to
  mastery (from the 4th correct answer in a row).
- **Other words (verbs, adjectives, prepositions…):** reveal the card and self-assess with *Gewusst* / *Nicht gewusst*.
  Verbs show their principal parts and the required preposition (e.g. *warten auf + Akk.*) as an optional hint.
- **Verb conjugation** on demand, see [How verb conjugation works](#how-verb-conjugation-works).
- **Pronunciation:** IPA transcription, the stressed syllable underlined in bold, and text-to-speech (German system
  voice) for the word, the example sentence and every conjugated form.
- **Example sentence** for almost every word.
- **Spanish translation** behind a button. Using it is honest: the card then counts as *not known*.
  Exception: words spelled exactly like another entry (e.g. *der See* "lago" / *die See* "mar") show their
  translation on the front for free, since the card would otherwise be ambiguous.
- **Genus rules (Genus-Regeln):** after checking a noun, right or wrong, a card explains the rule that applies
  to the word (e.g. *-ung → die*), or warns that it is an exception to the usual gender (e.g. *der Käse*). The 42 rules (27 by word ending, 15 by topic such as
  days, months, alcoholic drinks or metals) are listed in `genus_rules.json` and can be browsed in the app. Topic rules
  match the exact lemma from their word list (e.g. *die Orange* → fruit, *das Orange* → colours) and take priority over endings.

### Visual design
- Gender system: **der = blue ●**, **die = red ▲**, **das = green ■**. Colour plus shape, so it works without
  relying on colour alone.
- Level badges (A1 / A2 / B1), topic chips with icons and part-of-speech badges.
- Light and dark mode.

### Study modes
- **Alles gemischt:** all words.
- **Tagestraining (daily training):** new words (up to half of them started on an earlier day, longest unseen first; the rest random) + every mastered word that is due for review, chosen once per day. In Einstellungen you set
  how many new words (50 by default), after how many days a mastered word is due again (1 by default: at most one whole day without review;
  0 = every day; more mastered words usually call for a higher number, otherwise the daily list grows long) and which levels (A1, A2, B1; one or several) the
  words come from. Due words are not capped. Changing the settings later the same day rebuilds the list but keeps today's
  words (within the chosen levels), so new words being learned are not re-drawn and words reviewed today still count.
  While mastered words are due, about 2 of 3 cards are due words; afterwards about 30 % are mastered ones. It is complete
  when all its words are mastered and none is due any more (a word failed in its review has to be mastered again). Completing it
  earns a yellow star in the calendar and, the first time that day, a short celebration (star, confetti in the
  der/die/das colours and a summary; a simple fade with "Reduce Motion").
- **Nach Niveau:** A1, A2 or B1.
- **Nach Thema:** 20 topics (food, travel, work, feelings, …).
- **Nach Wortart:** nouns, verbs, adjectives, adverbs, prepositions, …
- **Schwierigste Wörter:** only the words you have got wrong.

### Smart repetition
- A word is **mastered** after 5 correct answers in a row; any mistake sends it back to *learning*.
- **Mistakes** count up to 5 per word. Once a word is mastered, each further correct answer takes one back.
- **Weighted selection:** words with more mistakes come up more often (weight `1 + 2·mistakes − min(streak, 5)`, never
  below the weight of a new word), while mastered words still make up about 12 % of a session (more in the Tagestraining) so they are never forgotten.
- A card is not repeated until at least 3 others have been shown (in very small lists, as many as possible).

### Progress
- **Statistik:** overall and per-level progress, plus a list of the hardest words.
- **Kalender:** practice time per day against a daily goal (green = goal reached, red = missed, ★ = daily training done), plus a line chart of the total mastered words per day for the month on screen
  (the history starts the day the chart was added; days without study repeat the last value).
- **Session timer:** counts only active study time (study screen open and app in the foreground).

### Data and privacy
- Everything is stored **locally** with SwiftData. No account, no analytics, no tracking.
- The word list ships inside the app. Updating the CSV re-imports it automatically **without losing progress**;
  words removed from the list are hidden, not deleted.
- **Optional cloud backup** to a backend you host yourself, see [Cloud backup](#optional-cloud-backup).

---

## How verb conjugation works

The word list only contains a verb's principal parts (e.g. *schneidet, hat geschnitten*). The full overview is
loaded the first time you tap **Konjugation ansehen** on a revealed verb card:

1. **Download:** the app calls the public MediaWiki API of the German Wiktionary
   (`de.wiktionary.org/w/api.php?action=parse&prop=wikitext&page=<verb>`) and receives the raw wikitext of the
   verb's page. No API key is needed.
2. **Parse:** [`ConjugationService`](Wortschatz/Services/ConjugationService.swift) finds the
   `{{Deutsch Verb Übersicht}}` template (handling nested templates and links), reads its parameters and strips wiki
   markup, references and HTML. It keeps nine key forms:

   | Group | Forms |
   |---|---|
   | Präsens | ich, du, er/sie/es |
   | Vergangenheit & Perfekt | ich (Präteritum), Partizip II, Hilfsverb (*haben* / *sein*) |
   | Imperativ & Konjunktiv II | Imperativ (du), Imperativ (ihr), ich (Konjunktiv II) |

3. **Cache:** the result is stored on the word itself (SwiftData), so each verb is downloaded **only once** and
   then works offline. If cloud backup is enabled, downloaded conjugations are backed up too.
4. **Display:** forms are grouped by tense, every form has a speaker button, and the auxiliary verb is shown as a
   coloured badge (*haben* in blue, *sein* in purple). The source is credited at the bottom of the sheet.

If there is no connection or Wiktionary has no overview for that verb, the sheet shows a message with a
**retry** button. The principal parts from the word list are always shown underneath.

---

## Screenshots

| Home (dark mode) | Topics (dark mode) | Calendar (dark mode) |
|---|---|---|
| <img src="docs/screenshots/01-home.png" width="230"> | <img src="docs/screenshots/10-topics.png" width="230"> | <img src="docs/screenshots/08-calendar.png" width="230"> |

| Noun card | Checked answer | Statistics |
|---|---|---|
| <img src="docs/screenshots/02-noun-question.png" width="230"> | <img src="docs/screenshots/03-noun-checked.png" width="230"> | <img src="docs/screenshots/07-stats.png" width="230"> |

| Other words | Verb card | Conjugation |
|---|---|---|
| <img src="docs/screenshots/04-word-card.png" width="230"> | <img src="docs/screenshots/05-verb-revealed.png" width="230"> | <img src="docs/screenshots/06-conjugation.png" width="230"> |

| Settings |
|---|
| <img src="docs/screenshots/09-settings.png" width="230"> |

---

## Getting started

**Requirements:** a recent version of Xcode (the project uses the new `project.xcproj` format) and iOS 18 or later.
No third-party dependencies.

```sh
git clone https://github.com/velezfel/Wortschatz-App.git
cd Wortschatz-App
open Wortschatz.xcodeproj
```

1. Select the **Wortschatz** scheme and an iPhone simulator.
2. To run on a device, choose your own team under *Signing & Capabilities* (and change the bundle identifier if needed).
3. Press **Run** (⌘R). The word list is imported on first launch.

Run the tests with **⌘U**: 99 unit tests and a UI smoke test, written with Swift Testing, cover the CSV parser and importer, weighted
selection, answer checking, mastery rules, daily training, the session timer, syllables, conjugation parsing, and
the whole sync logic.

---

## Project structure

```
Wortschatz/                      iOS app (SwiftUI + SwiftData)
├── Models/                      Word (SwiftData model), Genus (gender colours/shapes), StudyMode, GenusRule
├── Services/
│   ├── CSVParser, WordImporter  RFC 4180 CSV parsing, idempotent import that keeps progress
│   ├── WordPicker               Weighted random selection
│   ├── AnswerChecker            Article + plural checking
│   ├── GenusRuleService         Loads the gender rules from genus_rules.json
│   ├── DailyTraining, PracticeLog, SessionTimer
│   ├── ConjugationService       Wiktionary download and parsing
│   ├── SpeechService, Syllables Text-to-speech, stressed-syllable marking
│   └── SyncService, SyncClient, CloudSettings, DeviceKeyStore   Optional cloud backup
├── Views/                       Home, Study, Card, Conjugation, Stats, Calendar, Settings, …
└── Resources/
    ├── words_clean.csv          Full word list (3,019 entries)
    ├── words_sample.csv         41-word sample, used if the full list is missing
    └── genus_rules.json         42 gender rules (endings and topics) with explanations and examples
WortschatzTests/                 Unit tests (Swift Testing)
WortschatzUITests/               UI tests (XCUIAutomation)
cloudflare-worker/               Optional self-hosted backup backend (separate from the app)
docs/screenshots/                Images used in this README
```

### Word list format

`words_clean.csv` (UTF-8, comma-separated, with header). Columns are matched by name, so their order doesn't matter;
unknown columns are ignored and missing ones are left empty.

| Column | Example | Description |
|---|---|---|
| `lemma` | `Rucksack` | The word (required). |
| `article` | `der` | `der`, `die`, `das` or `der/die`; empty for non-nouns. |
| `plural` | `Rucksäcke` | Plural form. |
| `plural_notation` | `¨-e` | Plural pattern, shown as a hint. |
| `plural_check` | `confirmado en ejemplos` | How the plural is known; `solo plural` / `solo singular` mark plural-only and singular-only nouns. |
| `forms` | `schneidet, hat geschnitten` | Verb principal parts. |
| `reflexive` | `ja` / `optional` | Reflexive verbs (shown as *sich* / *(sich)*). |
| `preposition` | `auf Akk` | Governed preposition and case. |
| `level` | `A2` | `A1`, `A2` or `B1`. |
| `example` | `Ich nehme nur meinen Rucksack mit.` | Example sentence. |
| `ipa` | `ˈʁʊkzak` | IPA pronunciation. |
| `stress_syllable` | `1` | Stressed syllable, counted from 1. |
| `topic` | `Reisen und Verkehr` | Topic for *Nach Thema*. |
| `translation_es` | `mochila` | Spanish translation. |
| `example_es` | … | Spanish translation of the example. |
| `wortart` | `Substantiv` | Part of speech for *Nach Wortart*. |

A word is identified by `lemma + article`, so homonyms such as *der See* / *die See* are separate cards.

### Translations in another language

The bundled list comes with **Spanish** translations only. To get translations in another language (English,
French, Portuguese…), you need to edit the CSV yourself; the app has no other language built in.

1. Open `Wortschatz/Resources/words_clean.csv` in a spreadsheet app or text editor (keep it UTF-8, comma-separated).
2. Replace the contents of the `translation_es` column with the translation of each word, and `example_es` with
   the translation of the example sentence, in your language. **Keep the column names as they are**: the app reads
   these two columns by name, whatever language they contain. The label in the app is just *Übersetzung*.
3. Leave every other column unchanged, especially `lemma` and `article`, which identify each word and its progress.
4. Build and run the app again. The new list is imported automatically and your progress is kept.

Empty cells are fine: words without a translation simply don't show the *Übersetzung* button. Machine translation is
a reasonable starting point, but check the results, since many words have several meanings.

---

## Optional cloud backup

The app works completely offline. If you want your progress to survive reinstalling the app or moving to a new
iPhone, you can deploy the small backend in [`cloudflare-worker/`](cloudflare-worker/README.md) to **your own**
Cloudflare account (Workers + D1, free tier is enough).

- Server address and app token are entered in **Einstellungen**; nothing is hard-coded in the app.
- The app token lives in the Keychain. A random device key identifies your backup; the server only stores a
  SHA-256 hash of it.
- The device key syncs through iCloud Keychain and can also be copied as a recovery key.
- Sync is incremental, batched and *last write wins* per word. See [`cloudflare-worker/API.md`](cloudflare-worker/API.md).

---

## Data sources and credits

- **Vocabulary:** based on the official word lists of the *Goethe-Zertifikat A1 (Start Deutsch 1)*, *A2* and *B1*
  by the [Goethe-Institut](https://www.goethe.de).
- **Example sentences:** from the Goethe-Institut word lists and from [wejn/goethe-b1-wortliste](https://github.com/wejn/goethe-b1-wortliste).
- **Pronunciation (IPA, stress):** extracted from Wiktionary via [kaikki.org](https://kaikki.org), licensed
  [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/).
- **Verb conjugations:** downloaded at runtime from the [German Wiktionary](https://de.wiktionary.org),
  licensed [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/).
- **Topics, parts of speech and Spanish translations:** compiled for this project with automated tools and manual review.

The MIT license below applies to the **source code** only. Because the IPA and stress data come from Wiktionary,
the word list (`words_clean.csv`) is shared under [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/),
as far as this project holds rights to it: you may reuse and adapt it, as long as you credit the sources above and
share your changes under the same license. Content taken from the Goethe-Institut word lists remains subject to the
Goethe-Institut's own terms. This is a non-commercial, educational project; if you are a rights holder and want
something removed, please open an issue.

---

## Roadmap

Ideas for future versions: images per word, recorded native pronunciation, daily reminders, a home-screen widget,
and full spaced repetition (SM-2).

## Author

**Felipe Vélez Moreno** designed and built Wortschatz.

## License

Code released under the [MIT License](LICENSE). © 2026 Felipe Vélez Moreno.
