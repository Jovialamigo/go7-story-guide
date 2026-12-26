# Story Guide for KOReader

**English** · [Русский](README.ru.md)

Who is this character, and where have you seen them before? Select a name in an EPUB and tap **Story Guide**. Coming back after a break? Open **Where did I leave off?** to catch up on the last completed episode.

Character cards, relationships, mentions and episode recaps **work offline**. They unfold as you read. All you need on the reader is the plugin and one `.go7.json` guide for your EPUB.

## Get started

**English support is on `main`.** The [published 1.6.1 packages](https://github.com/Jovialamigo/go7-story-guide/releases/tag/v1.6.1) still use the Russian interface. To try the bilingual version now, choose the path that fits your setup.

- **I already have a guide.** [Download the source ZIP](https://github.com/Jovialamigo/go7-story-guide/archive/refs/heads/main.zip), extract it and [install the plugin](#install-on-your-reader). You can copy the plugin folder directly.
- **I need a guide.** Use the [Mac app, Codex skill or command line](MAC.en.md) with the exact EPUB you read. Planning runs locally. Generating new material sends the selected text to the model you choose.

### Choose a language

Go to **Settings → Story Guide → Language**. Choose **Follow KOReader** (default), **English** or **Русский**. Menus and new AI responses switch immediately. KOReader keeps its own language. In automatic mode, a Russian locale selects Russian and other locales select English.

The Mac app follows macOS. Choose **Guide language** separately when building a guide. Switching the plugin language keeps existing cards and episode recaps in their original language.

<details>
<summary>Download version 1.6.1 with the Russian interface</summary>

| Package | Install in |
|---|---|
| [KOReader plugin](https://github.com/Jovialamigo/go7-story-guide/releases/latest/download/Story-Guide-KOReader.zip) | `koreader/plugins/` |
| [Mac app](https://github.com/Jovialamigo/go7-story-guide/releases/latest/download/Story-Guide-Mac-arm64.zip) | Applications on Apple Silicon, macOS 14 or later |
| [Codex skill](https://github.com/Jovialamigo/go7-story-guide/releases/latest/download/Story-Guide-Skill.zip) | `~/.codex/skills/`, then start a new chat |

[Release notes and checksums](https://github.com/Jovialamigo/go7-story-guide/releases/latest)

</details>

## A look inside

| Characters | Character card | Mentions |
|:---:|:---:|:---:|
| [![Searchable list of characters and their roles](docs/screenshots/en/characters.png)](docs/screenshots/en/characters.png) | [![Vera’s background, recent events and relationships](docs/screenshots/en/character.png)](docs/screenshots/en/character.png) | [![Passages mentioning Vera, with page numbers](docs/screenshots/en/mentions.png)](docs/screenshots/en/mentions.png) |

We captured these screens on a BOOX Go 7 using *The Narrows Light*, a short story we wrote for this demo. Select any image to enlarge it.

<details>
<summary>Explore the story world, recap, settings and language options</summary>

| Story world | Where did I leave off? |
|:---:|:---:|
| [![Places, objects, organizations, concepts and storylines](docs/screenshots/en/world.png)](docs/screenshots/en/world.png) | [![Recap of the last completed episode at page 84](docs/screenshots/en/recap.png)](docs/screenshots/en/recap.png) |

| Settings | Language |
|:---:|:---:|
| [![AI provider, recap length, spoiler protection and name underlining](docs/screenshots/en/settings.png)](docs/screenshots/en/settings.png) | [![Story Guide language options with English selected](docs/screenshots/en/language.png)](docs/screenshots/en/language.png) |

</details>

## Install on your reader

1. Quit KOReader. Copy the entire `go7story.koplugin` folder from `koreader/plugins/` into your reader’s KOReader plugins folder. Replace the old folder when upgrading.
2. Create `storyguides` in KOReader’s data folder. Copy your `.go7.json` file there. Keep **one guide per EPUB edition** on the reader. The EPUB itself can live anywhere.
3. Open the EPUB and choose **Tools → Story Guide**. If you replace the guide while reading, close and reopen the book.

Example layout on BOOX Go 7

```text
/sdcard/koreader/
├── plugins/go7story.koplugin/main.lua
└── storyguides/Two Stations.go7.json
```

**Guide missing?** Check **Settings → Story Guide** for duplicates and verify the file extension. Story Guide matches the EPUB by content. Renaming is fine. Converting or repacking a book can change its identity.

## While reading

- **Who is this?** Enable **Underline names** in Story Guide settings. Tap a name for a short introduction, then **Full card** for history and relationships.
- **Where did that happen?** Open **Mentions** on a card with an [index](MAC.en.md#update-an-existing-guide). Previewing an excerpt keeps your place. **Open in book** moves your reading position and may trigger progress sync.
- **What did I miss?** After the first complete episode, **Where did I leave off?** shows a recap. Use **All events** to browse earlier episodes.
- **Avoiding spoilers?** Choose **Strict** under **Spoiler protection** to delay cards until a meaningful introduction. Going back hides later information again. The guide file itself covers the entire processed text. Mistakes in the underlying annotations can still reveal details early.

## Optional AI on Android

In **Settings → Story Guide**, select a provider and model and enter your API key. Choose DeepSeek Flash, OpenAI or Claude. OpenAI and Claude also accept custom model IDs. The model on your reader is independent of the one that built the guide.

**Send** and **Recap with AI** can start a paid request immediately. The provider receives your question when applicable, facts available at your position and selected passages from before the current page. Check **Sources** to see the material used. Models can make mistakes or reveal spoilers.

Matching cached answers open offline. KOReader stores up to 16 answers and 16 recaps in its private Android folder. API keys are stored unencrypted and other KOReader plugins can read them. Connect manually or use [GO7 Cover Sync](https://github.com/Jovialamigo/go7-cover-sync) for temporary Wi-Fi.

## Documentation and credits

[Mac setup and commands](MAC.en.md) · [Technical notes in Russian](docs/TECHNICAL.md) · [Release history](https://github.com/Jovialamigo/go7-story-guide/releases) · [Project on GitHub](https://github.com/Jovialamigo/go7-story-guide)

The generator uses the Story Guide module from [KOAssistant](https://github.com/zeeyado/koassistant.koplugin/tree/b9ff61267e47c905a02c14bc1a53239b558976ff). See the [GPLv3 license](LICENSE). The bundled dkjson file carries its own license notice.
