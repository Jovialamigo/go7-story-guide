#!/bin/sh
set -eu
cd "$(dirname "$0")"
printf '\nGuide language / Язык справочника\n1 — English\n2 — Русский\nEnter — Exit / Выход\n'
IFS= read -r language
case "$language" in
  1) lang=en; suffix=-en ;;
  2) lang=ru; suffix= ;;
  *) exit 0 ;;
esac
message() {
  if [ "$lang" = en ]; then printf '%b' "$2"; else printf '%b' "$1"; fi
}
book=$(osascript -e 'POSIX path of (choose file with prompt "Choose an EPUB / Выбери книгу EPUB" of type {"epub"})') || exit 0
message '\n1 — собрать справочник\n2 — сравнить Sol, Terra и Luna на первых двух эпизодах\nEnter — выход\n' '\n1 — Create a guide\n2 — Compare Sol, Terra and Luna on the first two episodes\nEnter — Exit\n'
IFS= read -r mode
case "$mode" in
  1) message '\nМодель\n1 — Luna\n2 — Terra\n3 — Sol\n4 — DeepSeek Flash (платный API)\nМожно ввести полный идентификатор. Enter' '\nModel\n1 — Luna\n2 — Terra\n3 — Sol\n4 — DeepSeek Flash (paid API)\nOr enter a full model ID. Default'; printf ' — %s\n' "${GO7_MODEL:-luna}"
     IFS= read -r choice
     case "$choice" in
       1) model=luna ;;
       2) model=terra ;;
       3) model=sol ;;
       4) model=flash ;;
       *) model=${choice:-${GO7_MODEL:-luna}} ;;
     esac
     message '\n1 — быстрый запуск, low и локальный отбор фактов\n2 — стандартный, отбор фактов моделью\n3 — расширенная редактура и дополнительные запросы\nEnter — выход\n' '\n1 — Quick, low effort with local fact selection\n2 — Standard, model selects facts\n3 — Extended editing with extra requests\nEnter — Exit\n'
     IFS= read -r level
     case "$level" in
       1) effort=low; set -- --local-picks ;;
       2) effort=high; set -- ;;
       3) effort=high; set -- --deep ;;
       *) exit 0 ;;
     esac ;;
  2) model=sol; effort=low ;;
  *) exit 0 ;;
esac
message '\nРазмер эпизода в символах от 500 до 48000. Enter — 48000. Меньше означает более частые обновления и больше запросов.\n' '\nEpisode size in characters, from 500 to 48000. Press Enter for 48000. Smaller episodes mean more frequent updates and more requests.\n'
IFS= read -r window
window=${window:-48000}
./go7 plan "$book" --language "$lang" --model "$model" --effort "$effort" --window "$window"
if [ "$mode" = 2 ]; then
  message '\nПлан выше относится ко всей книге. Для сравнения берём до двух эпизодов, три модели, до 18 базовых вызовов.\n' '\nThe plan covers the entire book. Comparison uses up to two episodes, three models and up to 18 base calls.\n'
else
  message '\nПеред заменой справочника создаётся копия в .backups. Для других границ выбери новые папки.\n' '\nPrevious guides are backed up in .backups. Use fresh folders if boundaries change.\n'
fi
case "$model" in
  [Ff][Ll][Aa][Ss][Hh]|deepseek-flash) message '\nТекст получит DeepSeek Flash. API платный. Лимит в долларах не установлен.\n' '\nDeepSeek Flash will receive text. Its API charges fees. There is no spending cap.\n' ;;
  *) message '\nТекст выбранных фрагментов получит Codex.\n' '\nCodex will receive the selected passages.\n' ;;
esac
message '\nПроверь разделы со знаком +. Для запуска введи 1, для выхода нажми Enter.\n' '\nCheck the sections marked +. Enter 1 to start or press Enter to exit.\n'
IFS= read -r answer
[ "$answer" = 1 ] || exit 0
if [ "$mode" = 2 ]; then
  ./go7 compare "$book" --language "$lang" --window "$window" --models sol terra luna --samples 2
  open "$(dirname "$book")/comparison$suffix"
else
  ./go7 build "$book" --language "$lang" --model "$model" --effort "$effort" --window "$window" "$@"
  open "$(dirname "$book")/output$suffix/koreader/storyguides"
fi
