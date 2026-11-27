#!/usr/bin/env bash
# PreToolUse-хук: блокирует обращение к секретам (RULES §Безопасность) любым инструментом,
# включая Bash, Grep, Glob и MCP-серверы (поиск по коду), где permission-правила Read(...) не срабатывают.
# Общие секреты — здесь, секреты проекта — SECRET_RE в $CLAUDE_PROJECT_DIR/.claude/harness.conf.
# Проверяются только пути/шаблоны/команды, а не содержимое правок.
# Exit 2 — вызов отклоняется, stderr уходит модели.
# Агенты: Claude Code и Copilot (VS Code, chat.useClaudeHooks) — вход одного формата {tool_name, tool_input, cwd?},
# различаются имена инструментов и полей: Bash/run_in_terminal, file_path/filePath, apply_patch с путями в тексте.

input="$(cat)"
tool="$(printf '%s' "$input" | jq -r '.tool_name // ""')"
# Пути и команды из любых известных полей на любой глубине (multi_replace_string_in_file: replacements[].filePath),
# query — только у поиска файлов по шаблону (у grep_search это текст поиска), пути из заголовков apply_patch.
if ! target="$(printf '%s' "$input" | jq -r '
    .tool_name as $t
    | [ .tool_input | .. | objects | to_entries[]
        | select((.key | IN("file_path", "filePath", "path", "dirPath", "notebook_path", "pattern", "glob",
                            "includePattern", "command", "uri"))
                 or (.key == "query" and ($t | IN("file_search", "fileSearch"))))
        | .value | strings ]
      + [ .tool_input.input // empty | strings | scan("\\*\\*\\* (?:Update|Add|Delete) File: ([^\n]+)") | .[0] ]
    | join(" ")')"; then
    # не разобрали вызов — не пропускаем вслепую
    echo "Заблокировано guard-secrets ($tool): не удалось разобрать вызов инструмента. Покажи это пользователю." >&2
    exit 2
fi
case "$tool" in Bash|run_in_terminal|runInTerminal) shell=1 ;; *) shell='' ;; esac

SECRET_RE=''
dir="${CLAUDE_PROJECT_DIR:-$(printf '%s' "$input" | jq -r '.cwd // empty')}"
conf="${dir:-$PWD}/.claude/harness.conf"
# shellcheck source=/dev/null
[ -f "$conf" ] && . "$conf"

# Тело heredoc, которое только пишется в файл (`cat`/`tee` без пайпа), — текст, а не обращение к файлам:
# не проверяем. Heredoc в интерпретатор (bash, python, ssh, ...) проверяется целиком.
# Строка с самим «<<» и всё после закрывающего маркера проверяются как раньше.
if [ -n "$shell" ]; then
    target="$(printf '%s\n' "$target" | awk '
        inside { if ($0 ~ ("^[[:space:]]*" tag "[[:space:]]*$")) inside = 0; next }
        { print }
        $0 ~ /^[[:space:]]*(cat|tee)[[:space:]]/ && $0 !~ /\|/ && match($0, /<<-?[[:space:]]*["\047]?[A-Za-z_][A-Za-z0-9_]*/) {
            tag = substr($0, RSTART, RLENGTH); sub(/^<<-?[[:space:]]*["\047]?/, "", tag); inside = 1
        }')"
fi

common_re='(^|[ /"'\''=])\.env(\.(local|testing|production|prod|stage|staging|dev|development|backup|bak|old))?([ "'\'']|$)|(^|[ /"'\''])auth\.json|(^|[ /"'\''])\.npmrc|id_rsa|\.pem([ "'\'']|$)|(/|\*)[A-Za-z0-9_.-]*\.key([ "'\'']|$)|\.sql\.gz([ "'\'']|$)|dump[A-Za-z0-9_.-]*\.sql([ "'\'']|$)'
secret_re="$common_re${SECRET_RE:+|$SECRET_RE}"

if printf '%s' "$target" | grep -Eq "$secret_re"; then
    echo "Заблокировано guard-secrets ($tool): обращение к секретам запрещено (RULES §Безопасность, .kodarules «Секреты»). Не обходи блокировку — спроси пользователя." >&2
    exit 2
fi

if [ -n "$shell" ] && printf '%s' "$target" | grep -Eq -- '--no-verify|git[[:space:]]+push[^|;&]*(-f([[:space:]]|$)|--force)'; then
    echo "Заблокировано guard-secrets: --no-verify и push --force запрещены (RULES §Git)." >&2
    exit 2
fi

exit 0
