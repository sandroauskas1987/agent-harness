# agent-harness

Обвязка для ИИ-агентов, которые пишут код: протокол работы по задаче, правила, скиллы, guard-хуки и самопроверка —
один источник для Claude Code, Codex, Copilot и KODA.

[![Презентация](docs/preview.png)](https://sandroauskas1987.github.io/agent-harness/)

[Презентация (10 слайдов)](https://sandroauskas1987.github.io/agent-harness/) · [CI](.github/workflows/ci.yml) · MIT

## Проблема

Агент без обвязки:
- **угадывает** — правит, не выяснив симптом и ожидаемое поведение;
- **ломает** — читает `.env`, делает `push --force`, ходит на прод: правило в тексте модель может забыть;
- **забывает** — после сжатия контекста или смены агента теряет, что уже проверено и решено;
- у каждого агента свой формат (`CLAUDE.md`, `AGENTS.md`, `.github/instructions`, скиллы, хуки) — правила расходятся.

## Как устроено

Содержание пишется один раз и нейтрально, доставка — через адаптеры. Запреты, которые нельзя доверить модели,
исполняет код вне модели (хук `PreToolUse`). Что агент получил обвязку, проверяет скрипт, а не модель.

```mermaid
flowchart LR
    subgraph H[agent-harness]
        R[RULES.md<br/>PROTOCOL.md<br/>AGENTS.common.md]
        S[skills/]
        K[hooks/<br/>guard-secrets, guard-zones,<br/>session-start]
        B[claude/settings.base.json]
    end
    A[bin/harness-apply]
    R --> A
    B --> A
    S --> A
    subgraph P[проект]
        AG[AGENTS.md]
        CL[CLAUDE.md → @AGENTS.md<br/>.claude/settings.json]
        CP[.github/instructions/]
        KI[.kodaignore]
        T[doc/agent/TASK.md<br/>doc/&lt;TICKET&gt;/]
    end
    A --> AG & CL & CP & KI
    A --> SK[~/.claude/skills — ссылки<br/>~/.agents/skills — копии]
    K -. PreToolUse / SessionStart .-> CL
    ST[bin/harness-status] -. сверяет сборку, скиллы,<br/>версии агентов .-> P
```

Протокол работы по задаче (`PROTOCOL.md`):

| Шаг | Что делает агент |
|---|---|
| S0 старт | читает `doc/agent/TASK.md`; спрашивает только недостающее: симптом, ожидаемое, слой |
| S1 план | ≤ 5 шагов с ожидаемым результатом; одно «да» = разрешение на файлы плана |
| S2 исследование | длинное исследование — промежуточный итог в карточку задачи |
| S3 правка | только в слое задачи; решения — в `DECISIONS.md`; чувствительное — security-review |
| S4 закрытие шага | проверка вживую и тесты, запись «сделано / проверено / отброшено» |
| S5 закрытие задачи | итог, хвосты в BACKLOG, перенос в `doc/done/` с починкой ссылок, знания — в скиллы |

Состояние задачи живёт в файлах проекта, а не в памяти модели: после сжатия контекста или смены агента работа
продолжается с того же места.

## Быстрый старт

Нужны `bash` 4+, `jq`, `python3`, `git`.

```bash
git clone https://github.com/sandroauskas1987/agent-harness ~/agent-harness
~/agent-harness/bin/harness-apply ~/my-app --init   # заготовки проекта + сборка файлов агентов + тест хука
~/agent-harness/bin/harness-apply --global          # скиллы: ~/.claude/skills (ссылки), ~/.agents/skills (копии)
~/agent-harness/bin/harness-status ~/my-app         # → harness: OK
```

Дальше: заполнить `.kodarules` (слои, секреты, команды проекта) и `.claude/harness.conf` (секреты проекта, хосты
зон доверия), пересобрать `harness-apply ~/my-app`. Для Copilot в VS Code — включить `chat.useClaudeHooks`.
Проверка ПДн и секретов перед коммитом: `ln -s ~/agent-harness/hooks/pre-commit <repo>/.git/hooks/pre-commit`.

## Демо

`examples/demo.sh` — пустой проект `examples/demo-project` проходит весь путь во временном `$HOME`
(настоящие `~/.claude` не трогаются, сеть не нужна). Скрины ниже — настоящий вывод из чистого контейнера.

| | |
|---|---|
| Подключение: `harness-status` → `harness-apply --init` → `--global` | ![](docs/img/01-install.png) |
| Самопроверка и сводка, которую хук кладёт в контекст на старте | ![](docs/img/02-status.png) |
| Хуки: `.env` и `push --force` — блок; прод, разрушающее и интернет — «спросить» | ![](docs/img/03-hooks.png) |
| Сканер: фейковый ключ и email в коммите → коммит отклонён, значения не печатаются | ![](docs/img/04-scanner.png) |

## Что внутри

| Путь | Что |
|---|---|
| `AGENTS.common.md`, `RULES.md`, `PROTOCOL.md` | ядро для всех агентов; собирается в `AGENTS.md` проекта |
| `CLAUDE.common.md` | только то, чего нет у других агентов (субагенты Claude) |
| `bin/harness-apply` | сборщик: `AGENTS.md`, `.claude/settings.json`, `.github/instructions/…`, `.kodaignore`; `--init`, `--check`, `--dry-run`, `--global` |
| `bin/harness-status` | самопроверка: подключён ли проект, свежа ли сборка, разложены ли скиллы, не обновился ли агент; `--all` |
| `bin/harness-scan.py` | ПДн и секреты в добавляемых строках diff; печатает «файл: тип × N» без значений |
| `hooks/guard-secrets.sh` | PreToolUse: секреты и опасные git-флаги для любого инструмента (Bash, Read, Grep, MCP; поля Claude и Copilot); не разобрал вызов — блок |
| `hooks/guard-zones.sh` | PreToolUse: зоны доверия по хосту ssh/scp/curl — песочница, дев, прод, интернет; только поднимает до «спросить» |
| `hooks/session-start.sh` | SessionStart: сводка (самопроверка, ветки `repo-*`, текущая задача) в контекст |
| `hooks/pre-commit` | git-хук со сканером |
| `claude/settings.base.json` | общие deny/ask/allow и подключение хуков |
| `skills/` | `task-start`, `step-close`, `task-close` (+ `task-move`), `tdd` |
| `templates/` | заготовки проекта: `CLAUDE.md`, `.kodarules`, `harness.conf`, индекс задач, карта, среда |
| `doc/AGENTS-MATRIX.md` | что каждый агент читает сам (проверено по коду агентов) и выводы для обвязки |
| `examples/` | демо-проект и сценарий `demo.sh` |
| `tests/` | регресс хуков и скриптов |

Раскладка проекта, на которую рассчитаны правила: корень проекта — документы агента (`doc/agent/`, `doc/<TICKET>/`)
и конфиги, код — в подкаталогах-репозиториях `repo-*/`.

## Тесты

```bash
tests/run-all.sh      # shellcheck + guard-test (43) + zones-test (43) + tools-test (41)
```

Хуки проверяются синтетическими вызовами инструментов (формат Claude Code и Copilot), без сети и настоящих файлов.
`tools-test.sh` подключает пустой проект во временном `$HOME` и проверяет весь цикл `harness-apply` /
`harness-status`, сканер и `task-move`. CI — `.github/workflows/ci.yml` (тесты и демо).
Чистый прогон в контейнере:

```bash
docker run --rm -v "$PWD":/app -w /app alpine:latest sh -c \
  'apk add -q bash jq python3 git shellcheck findutils coreutils diffutils grep sed && tests/run-all.sh && examples/demo.sh'
```

![](docs/img/05-tests.png)

## Совместимость

| Агент | Что получает |
|---|---|
| Claude Code | `CLAUDE.md` → `@AGENTS.md`, `.claude/settings.json` (permissions + хуки), скиллы в `~/.claude/skills` |
| Copilot (VS Code) | `AGENTS.md`, `.github/instructions/`, хуки Claude при `chat.useClaudeHooks`, скиллы |
| Codex | `AGENTS.md` (правила и протокол); хуков нет — запреты держатся на правилах и его песочнице |
| KODA | `.kodarules`, `AGENTS.md`, `.kodaignore`, копии скиллов в `~/.agents/skills` (симлинки он не видит) |

**Superpowers.** Обвязка рассчитана на совместную работу со скиллами
[obra/superpowers](https://github.com/obra/superpowers) (MIT, © Jesse Vincent): `systematic-debugging`,
`verification-before-completion`, `receiving-code-review`, `requesting-code-review`, `dispatching-parallel-agents`,
`writing-skills`. В репозиторий они не входят — ставятся отдельно по инструкции оригинала (плагин Claude Code или
копия нужных папок `skills/<имя>` в `~/.claude/skills`). При расхождении правы `PROTOCOL.md`, `RULES.md` и скиллы
этой обвязки.

## Ключевые решения

- **Один источник, тонкие адаптеры.** Опора на стандарты (`AGENTS.md`, `SKILL.md`, формат хуков Claude), свой
  сборщик на bash+jq вместо генератора правил под каждого агента.
- **`AGENTS.md` собирается целиком**, а не ссылками: импортов `@файл` у части агентов нет.
- **Запреты — в коде, не в тексте.** Хук не зависит от того, «вспомнила» ли модель правило. Хук зон ничего не
  разрешает сам, только поднимает до «спросить»; хук секретов при неразборчивом вызове блокирует.
- **Сканер не печатает значения** — найденный секрет не должен попасть в лог или контекст агента.
- **Самопроверка — скриптом.** Модель только запускает `harness-status` и показывает вывод.
- **Сгенерированное не правится руками** и защищено deny-правилами; `--check` ловит расхождение.
- **Скиллы с доступом к проду не раскладываются агентам без хуков** (`prod-*`, `ssh-*` не копируются в `~/.agents/skills`).

## Ограничения

- Хуки работают только у агентов, которые их исполняют (Claude Code, Copilot с `chat.useClaudeHooks`). У остальных
  защита — текст правил плюс средства ОС и git.
- `guard-secrets` проверяет пути и команды, а не содержимое правок; `guard-zones` разбирает ssh/scp/rsync/URL,
  но не любые сетевые клиенты. Это защита от ошибок агента, а не от злонамеренного обхода.
- Сканер — регулярные выражения (телефоны РФ, email, токены, ключи); для полноты стоит добавить gitleaks.
- Матрица агентов сверена на конкретных версиях (`doc/agents.verified`); после обновлений агентов её нужно сверять.
- Правила и интерфейс — на русском.

## Лицензия

MIT — [LICENSE](LICENSE).
