#!/bin/sh
set -eu
cd "$(dirname "$0")"
book=$(osascript -e 'POSIX path of (choose file with prompt "Выбери книгу EPUB для разметки" of type {"epub"})') || exit 0
printf '\n1 — собрать справочник\n2 — сравнить Sol, Terra и Luna на первых двух эпизодах\nEnter — выход\n'
IFS= read -r mode
case "$mode" in
  1) printf '\nМодель\n1 — Luna\n2 — Terra\n3 — Sol\n4 — DeepSeek Flash (платный API)\nМожно ввести полный идентификатор. Enter — %s\n' "${GO7_MODEL:-luna}"
     IFS= read -r choice
     case "$choice" in
       1) model=luna ;;
       2) model=terra ;;
       3) model=sol ;;
       4) model=flash ;;
       *) model=${choice:-${GO7_MODEL:-luna}} ;;
     esac
     printf '\n1 — быстрый запуск, low и локальный отбор фактов\n2 — стандартный, отбор фактов моделью\n3 — расширенная редактура и дополнительные запросы\nEnter — выход\n'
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
printf '\nРазмер эпизода в символах от 500 до 48000. Enter — 48000. Меньше означает более частые обновления и больше запросов.\n'
IFS= read -r window
window=${window:-48000}
./go7 plan "$book" --model "$model" --effort "$effort" --window "$window"
if [ "$mode" = 2 ]; then
  printf '\nПлан выше относится ко всей книге. Для сравнения берём до двух эпизодов, три модели, до 18 базовых вызовов. Результаты в comparison.\n'
else
  printf '\nПеред заменой справочника создаётся копия в .backups. Для других границ выбери новые папки.\n'
fi
case "$model" in
  [Ff][Ll][Aa][Ss][Hh]|deepseek-flash) printf '\nТекст получит DeepSeek Flash. API платный. Лимит в долларах не установлен.\n' ;;
  *) printf '\nТекст выбранных фрагментов получит Codex.\n' ;;
esac
printf '\nПроверь разделы со знаком +. Для запуска введи 1, для выхода нажми Enter.\n'
IFS= read -r answer
[ "$answer" = 1 ] || exit 0
if [ "$mode" = 2 ]; then
  ./go7 compare "$book" --window "$window" --models sol terra luna --samples 2
  open "$(dirname "$book")/comparison"
else
  ./go7 build "$book" --model "$model" --effort "$effort" --window "$window" "$@"
  open "$(dirname "$book")/output/koreader/storyguides"
fi
