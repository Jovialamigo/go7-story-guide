# Make a Story Guide on Mac

[Русский](MAC.md) · [Reader setup](https://github.com/Jovialamigo/go7-story-guide/blob/v1.7/README.md#install-on-your-reader)

Use the same EPUB file on the Mac and reader. Story Guide matches the file by its SHA-256 digest. The book’s language, your guide language and your reader’s interface can all be different. Names and quoted evidence keep their original spelling.

## Install Story Guide 1.7

Choose one package. Both include the generator and require Python 3.9 or later and LuaJIT (`brew install luajit`).

- [Mac app](https://github.com/Jovialamigo/go7-story-guide/releases/download/v1.7/Story-Guide-Mac-arm64.zip) — Move `Story Guide.app` to Applications. Requires Apple Silicon and macOS 14 or later. The app is signed locally and has no Apple notarization.
- [Codex skill](https://github.com/Jovialamigo/go7-story-guide/releases/download/v1.7/Story-Guide-Skill.zip) — Unzip into `~/.codex/skills/`. Check that `~/.codex/skills/go7-story-guide/SKILL.md` exists and open a new chat.

[Choose a workflow](#choose-a-workflow) below to make a guide.

<details>
<summary>Optional build from source</summary>

The command line needs Python 3.9 or later and LuaJIT. The app requires macOS 14 or later. To build the app and archives, install Apple’s Command Line Tools and use a Git checkout. If you use Homebrew, you can install LuaJIT with `brew install luajit`.

```sh
git clone --branch v1.7 https://github.com/Jovialamigo/go7-story-guide.git
cd go7-story-guide
./desktop/package.sh dist
```

The script builds from the checked-out commit. Pick a fresh output directory if `dist` already contains packages. You can also run `./go7` directly from the checkout.

</details>

## Choose a workflow

**Mac app** — Click **Choose EPUB**, choose **Guide language** and check **Sections…**. Include the prologue and exclude promotional blurbs or endnotes. Pick a model. Enable **World and storyline connections** for places, organizations, objects, concepts and links between storylines. Click **Create guide** and review the request estimate before starting. Use **Show in Finder** when it finishes.

**Codex** — Try this first, replacing the path with your own.

> $go7-story-guide Plan an English guide for /path/to/book.epub. Show the proposed sections and request count. Keep the text local.

After checking the range, ask for a build using your chosen model and the same plan. Mention the desired guide language explicitly for a bilingual project.

**Command line** — This first command reads the EPUB locally and shows the proposed boundaries.

```sh
BOOK="/absolute/path/to/book.epub"
./go7 plan "$BOOK" --language en --window 48000
```

The following example sends selected passages to Codex. Sign in to the Codex CLI first and choose an available model. The short names are `terra`, `sol` and `luna`. Add the same `--start N --end M` to plan and build if you need to change the section range.

```sh
./go7 build "$BOOK" --language en --model terra --effort low --local-picks --window 48000
```

Use `--language ru` for Russian. The CLI keeps Russian as its default for older scripts. `GO7_UI_LANGUAGE=en` selects English console messages independently. The Mac app follows the system language and starts with that guide language selected.

| Content | English | Russian |
|---|---|---|
| Guide next to the EPUB | `output-en/koreader/storyguides/` | `output/koreader/storyguides/` |
| Comparison reports | `comparison-en/` | `comparison/` |
| Work under `~/Library/Caches/GO7StoryGuide/` | `en/<sha256>/` | `<sha256>/` |

Copy just the resulting `.go7.json` to the reader. Keep one file for each edition there. If you want both languages, keep the other copy on your Mac. A new language needs a new build. Reindexing or switching the interface preserves the original writing.

## Cost and privacy

- Planning, indexing and re-export are local. Building sends book passages and earlier context to the selected provider. Codex requires access to the chosen model.
- The fast path uses three base requests per episode before cache hits. `--world` adds one. Editing, model-based selection and retries can add more. `--limit N` bounds new calls in one build, not the total monetary cost across runs.
- The only DeepSeek option is Flash. `--model flash` uses its paid API. The generator can read `DEEPSEEK_API_KEY` or `deepseek_book_token` from the environment, or a simple assignment to `deepseek_book_token` in `~/.zshrc`. Never put a key into a book, command argument, shared guide or chat. Android has a separate key setting.
- Keep your EPUB, working files, guides and cached responses private. A guide may contain information about the entire book. Spoiler filtering happens on the reader.

## Compare models

```sh
./go7 compare "$BOOK" --language en --models terra sol --samples 3 --window 48000
```

This sends samples to the listed models. Use `--reference` for a verified guide with matching boundaries. Compare who did what, omissions, aliases, timing and spoilers against the actual text. Cache hits affect speed and cost. For a strict request allowance use a separate `build` with `--limit`, `--output` and `--work` for each trial.

## Update an existing guide

Keep the original file safe. Use a fresh destination. The CLI infers the saved language. In the Mac app select the language of the existing guide before updating it.

```sh
./go7 index "$BOOK" --guide "/path/to/Book.go7.json" --output ./indexed
./go7 metadata "$BOOK" --guide "/path/to/Book.go7.json" --output ./metadata
./go7 export "$BOOK" --guide "/path/to/working/guide.json" --output ./exported
```

`index` refreshes mentions on a finished reader file. `metadata` updates generator and capability information. `export` uses the working guide from a previous build. Keep a copy of the working guide and any edition-specific edits outside the cache. Use `--offline` when replaying a build using only cached responses. For more on editorial rules and overrides, see the [detailed Russian guide](MAC.md).
