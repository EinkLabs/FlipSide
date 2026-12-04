# FlipSide for KOReader

## Introduction

FlipSide is a free, cross-platform vocabulary learning plugin for KOReader, extensively tested on Kindle and Android. Turn words and sentences from your books into flashcards, review them with spaced repetition, and enrich them with optional AI-generated or manually saved dictionary meanings.

**FlipSide 2.0.0 is being prepared for release.** The screenshots and features below describe the upcoming version, not the currently published 1.0.1 release.

## AI-powered vocabulary learning

Generate definitions while reading, create meanings for individual flashcards, enable automatic generation for newly added words, or process cards without saved meanings with Batch AI Define.

<table>
<tr><td align="center"><img src="docs/images/ai-definition.webp" alt="AI definition" width="250"><br><sub>AI definition</sub></td><td align="center"><img src="docs/images/ai-word-details.webp" alt="Detailed word information" width="250"><br><sub>Detailed word information</sub></td><td align="center"><img src="docs/images/ai-batch.webp" alt="Batch AI Define" width="250"><br><sub>Batch AI Define</sub></td></tr>
</table>

- **Quick:** concise meanings; **General:** general definitions; **Contextual:** definitions informed by the original sentence; **Mixed:** one of each (three meanings).
- Choose one to five meanings per card outside Mixed mode, CEFR level (Auto or A1–C2), definition language, length and optional examples.
- Optional word details: part of speech, synonyms, antonyms, IPA, translations, usage notes, collocations and word forms.
- Batch AI Define supports All books, Current book and Current collection, progress tracking, Pause, Resume and Stop. Resume may briefly remain disabled while an in-flight request completes.

AI is optional. Generated definitions may contain errors; review important meanings before relying on them.

## AI providers

Choose a provider in **Setup → Meanings & AI → AI Define settings**. For API access, enter your own key and select a compatible text model. The built-in catalogue, model discovery and manual model IDs help configure available models; Test connection checks the API configuration.

OpenAI, Anthropic (Claude), Google Gemini, OpenRouter, DeepSeek, Groq, Mistral, xAI (Grok), Requesty, Qwen, Kimi, Together AI, Fireworks AI, SambaNova, Cerebras, Minimax, DeepInfra, Novita, Hyperbolic, NVIDIA, Nebius, Chutes, Featherless, Vercel and Z.ai.

ChatGPT Subscription is also available as a separate integration. Kindle device sign-in is experimental; access may depend on account eligibility and provider changes. FlipSide is not affiliated with these providers. Their own pricing, limits and terms apply; catalogue entries do not guarantee model availability.

## Review modes

<p align="center">
<img src="docs/images/main-menu.webp" alt="FlipSide main menu" width="280">
</p>

- **Due:** scheduled reviews with Forgot and Got it ratings; the Never Reviewed collection also offers first reviews.
- **Practice:** study saved words without changing scheduled review dates.
- **Meaning Recall:** recall a word's meaning; **Contextual Retrieval:** recall a word from its sentence; **Sentence Card:** review the word with its original context.
- **Adaptive Dual Retrieval:** combines meaning and contextual retrieval as a review strategy.
- **Cram:** extra study with Intensive and Ultra options; **Advance today:** bring eligible reviews forward.

Select all books, individual books, or virtual collections such as Added today, Added yesterday and Never Reviewed. Search for saved words and switch styles or review strategies from the floating menu.

## Flashcard styles

<table>
<tr><td align="center"><img src="docs/images/card-default.webp" alt="Default" width="180"><br><sub>Default</sub></td><td align="center"><img src="docs/images/card-angular.webp" alt="Angular" width="180"><br><sub>Angular</sub></td><td align="center"><img src="docs/images/card-black-header.webp" alt="Black header" width="180"><br><sub>Black header</sub></td><td align="center"><img src="docs/images/card-technical.webp" alt="Technical" width="180"><br><sub>Technical</sub></td></tr>
</table>

Choose a plain or framed layout. Setup → Appearance provides font family, global interface font size, five menu sizes and white/gray menu and card backgrounds. Card meaning text has a separate font-size control. Long content is fitted to the available space.

## Dictionary integration

Use Add to FlipSide while reading, or enable Auto add new words. In the dictionary, turn ON to select text, hold and drag to select the desired passage, then tap Save. Selection handles support fine adjustments. Turn OFF to return to normal dictionary behavior. The padlock remembers a dictionary position. Saved meanings can be edited, prioritized or deleted, and AI meanings are also supported.

Import from Vocabulary Builder is a manual, one-way action under Setup → Library management. Verify your imported cards before making changes to the original database.

## Learning analysis

Statistics and the reading calendar provide review and study history, accuracy information and study activity views. Practice and extra CRAM training are distinct from normal scheduled review progress.

## Cloud synchronization

Configure supported Dropbox or WebDAV destinations in **Setup → Sync → Sync settings** (for example, Koofr via WebDAV). The six sync components are Flashcards, CRAM, Statistics, Calendar, Dictionary and Saved meanings. Dictionary and Saved meanings share their cloud folder configuration; Calendar can use its own destination.

Use matching destinations on both devices, update both devices to the same version, and run Cloud sync. Verify the result before changing data on the other device. Keep independent backups: sync is not a backup. This version records intentional flashcard deletions, validates databases, preserves pre-sync backups and guards recovery and conflicting updates. Ambiguous destructive changes may be blocked; older clients may not record compatible deletion information. Use isolated data to test a new destination.

## Installation & Update

1. Close KOReader. Back up its settings and databases, including `koreader/settings/flipside/` if present, and keep your previous plugin folder.
2. Download and extract the installation ZIP from [Releases](https://github.com/EinkLabs/FlipSide/releases) when version 2.0.0 is available. Place `flipside.koplugin/` in `koreader/plugins/`. For an update, replace only the plugin folder, not settings or databases; avoid nesting the plugin folder.
3. Restart KOReader, open FlipSide in the search/magnifier menu, and verify your cards, saved meanings and settings before syncing.

## Compatibility

Designed for KOReader, including Kindle e-ink and Android. The development host tests and user-reported physical checks cover the tested configurations; not every KOReader version or device is certified. Internet access is required for AI and cloud services, not ordinary local review. Android icon folders use `.nomedia` to avoid cluttering the media gallery.

## Privacy & License

AI requests send the word and any context/reference data required by the chosen generation mode to the selected provider. Cloud sync sends the corresponding study data to the configured destination. API keys are stored locally and are not encrypted or synced. Subscription sessions prefer private device storage, with an explicitly consented settings fallback where available. Do not share credentials, personal databases or unsanitized logs.

FlipSide incorporates code derived from KOReader Vocabulary Builder and provider-related components adapted from KOAssistant. AGPL-3.0 and applicable GPL-3.0 notices are retained; see [COPYING](COPYING), [NOTICE.txt](NOTICE.txt) and the third-party notices bundled in the upcoming plugin. The plugin is free; external AI or cloud services may charge separately.

[Upcoming 2.0.0 release notes](RELEASE_NOTES.md)
