#!/usr/bin/env bash
# SessionStart-хук (Claude Code; Copilot — через chat.useClaudeHooks): сводка в контекст сессии —
# самопроверка обвязки (harness-status), ветки репозиториев repo-*, текущая задача и задачи «в ожидании».
# Только быстрые локальные проверки, без сети, чтобы старт не зависал.
# Вывод — JSON hookSpecificOutput.additionalContext: его понимают оба агента (Copilot plain text не берёт).
# Ручной запуск (посмотреть сводку текстом): hooks/session-start.sh --text

here="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
text=''; [ "${1:-}" = "--text" ] && text=1
input=''; [ -n "$text" ] || input="$(cat 2>/dev/null || true)"
dir="${CLAUDE_PROJECT_DIR:-$(printf '%s' "$input" | jq -r '.cwd // empty' 2>/dev/null)}"
dir="${dir:-$PWD}"
cd "$dir" 2>/dev/null || exit 0

summary() {
    HARNESS_PROJECT="$(basename "$dir")"
    # shellcheck source=/dev/null
    [ -f .claude/harness.conf ] && . .claude/harness.conf

    echo "## Среда на старте сессии ($HARNESS_PROJECT)"
    "$here/bin/harness-status" "$dir" 2>&1 | sed '1s/^/- /'

    local branches="" r b d
    for r in repo-*/; do
        r="${r%/}"
        [ -d "$r/.git" ] || continue
        b="$(git -C "$r" branch --show-current 2>/dev/null)"
        d="$(git -C "$r" status --porcelain 2>/dev/null | wc -l)"
        branches="$branches $r:${b:-detached}$([ "$d" -gt 0 ] && echo "(+$d)")"
    done
    [ -n "$branches" ] && echo "- ветки:$branches"

    if [ -f doc/agent/TASK.md ]; then
        echo "- задача (doc/agent/TASK.md):"
        sed -n '/^## Текущая задача/,/^## /p' doc/agent/TASK.md | sed '1d;/^## /d;/^$/d;/^<!--/,/-->/d' | head -5 | sed 's/^/  /'
        local waiting
        waiting="$(sed -n '/^## В ожидании/,/^## /p' doc/agent/TASK.md | grep -oE '^- \[[^]]+\]' | sed 's/^- \[//;s/\]$//' | paste -sd' ' -)"
        [ -n "$waiting" ] && echo "- в ожидании: $waiting"
    fi
    return 0
}

if [ -n "$text" ]; then summary; exit 0; fi
summary | jq -Rsc '{hookSpecificOutput: {hookEventName: "SessionStart", additionalContext: .}}'
exit 0
