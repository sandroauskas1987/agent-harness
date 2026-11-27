# Матрица агентов: что каждый читает сам

Проверено по коду установленных версий (Claude Code 2.1.3xx, KODA 0.9.8, Copilot Chat из VS Code 1.145–1.146),
а не по документации. Версии сверки — `doc/agents.verified`; `harness-status` сообщает, когда агент обновился
и матрицу пора сверить заново. Codex — по документации, не по коду: он читает `AGENTS.md`; на хуки обвязки для него не рассчитываем —
запреты держатся на правилах и его песочнице.

| | Claude Code | Copilot (VS Code) | KODA 0.9.8 | Codex |
|---|---|---|---|---|
| Главный файл проекта | `CLAUDE.md`, импорты `@файл` | `AGENTS.md`, `CLAUDE.md`, `.github/copilot-instructions.md` | **один** первый найденный: `KODA.md` → `AGENTS.md` → …; импортов нет | `AGENTS.md` |
| Доп. правила | `.claude/rules/` | `.github/instructions/`, `.claude/rules/` | `.kodarules` (целиком в системный промпт) | вложенные `AGENTS.md` |
| Скиллы | `~/.claude/skills`, `.claude/skills` | `.agents/skills`, `.claude/skills`, `~/.agents/skills`, `~/.claude/skills` | `.agents/skills`, `~/.agents/skills` и др. | не проверено |
| Скиллы-симлинки | работают | не проверено | **не видит** (обходчик считает папкой только настоящий каталог) | не проверено |
| Хуки до вызова инструмента | `PreToolUse` в `.claude/settings.json` | `PreToolUse`, в т.ч. из `.claude/settings.json` при `chat.useClaudeHooks` | **нет** | не рассчитываем |
| Разрешения | deny/ask/allow в `settings.json` | автоодобрение терминала | нет | режимы песочницы |
| Ignore | — | — | `.kodaignore` | — |
| Старт сессии | хук `SessionStart` | хук `SessionStart` | первая инструкция `AGENTS.md` | первая инструкция `AGENTS.md` |

## Выводы, на которых построена обвязка

1. Отдельный генератор правил под каждый агент не нужен: опора на стандарты (`AGENTS.md`, `SKILL.md`, MCP,
   формат хуков Claude) и тонкий свой сборщик `harness-apply`.
2. Главный файл для всех, кроме Claude, — `AGENTS.md`. Импортов у части агентов нет, поэтому он собирается
   целиком (ядро + правила + протокол), а Claude читает тот же файл через `@AGENTS.md`.
3. `KODA.md` в проекте заслоняет `AGENTS.md` — `harness-status` это ловит.
4. Скиллы: ссылки в `~/.claude/skills` (Claude, Copilot) и настоящие копии в `~/.agents/skills` (для агентов,
   которые не видят симлинки); свежесть копий проверяет `harness-status`.
5. Хуки — один формат (Claude), скрипты `guard-*` разбирают поля обоих агентов (`Bash`/`run_in_terminal`,
   `file_path`/`filePath`, `apply_patch`). Copilot по умолчанию хуки Claude не исполняет — нужна настройка
   `chat.useClaudeHooks`, её тоже проверяет `harness-status`.
6. У агентов без хуков запреты держатся только на тексте правил и защите уровня ОС/git — поэтому скиллы,
   которые ходят в прод (`prod-*`, `ssh-*`), таким агентам не раскладываются.
7. Что агент получил обвязку, проверяет скрипт, а не модель: модель только запускает `harness-status` и
   показывает вывод.
