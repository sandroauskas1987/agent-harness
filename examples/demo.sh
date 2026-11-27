#!/usr/bin/env bash
# demo.sh — обвязка на пустом проекте, по шагам:
#   1) harness-status: проект не подключён;  2) harness-apply: подключить проект и разложить скиллы;
#   3) harness-status: OK, сводка старта сессии;  4) хуки: что агенту нельзя;  5) сканер перед коммитом.
# Проект копируется в $DEMO_HOME/demo-project (по умолчанию — временный каталог), $HOME подменяется на $DEMO_HOME,
# чтобы не трогать настоящие ~/.claude и ~/.agents. Сеть не нужна.
set -uo pipefail

H="$(cd "$(dirname "$0")/.." && pwd)"
DEMO_HOME="${DEMO_HOME:-$(mktemp -d)}"
export HOME="$DEMO_HOME"
P="$HOME/demo-project"
rm -rf "$P"; cp -r "$H/examples/demo-project" "$P"; cd "$P" || exit 1
export CLAUDE_PROJECT_DIR="$P"
export PATH="$H/bin:$PATH"

# run <команда> — показать как в терминале и выполнить
run() { printf '\n~/demo-project $ %s\n' "$*"; eval "$*"; }
# agent <инструмент> <поле> <значение> — вызов инструмента агентом через оба PreToolUse-хука, как это делает Claude Code
agent() {
    local tool="$1" field="$2" value="$3" in out code
    printf '\n[агент] %s: %s\n' "$tool" "${value/#$HOME/\~}"
    in="$(jq -cn --arg t "$tool" --arg f "$field" --arg v "$value" --arg d "$P" '{tool_name: $t, tool_input: {($f): $v}, cwd: $d}')"
    out="$(printf '%s' "$in" | bash "$H/hooks/guard-secrets.sh" 2>&1)"; code=$?
    if [ $code -eq 2 ]; then echo "  ✗ $out"; return; fi
    out="$(printf '%s' "$in" | bash "$H/hooks/guard-zones.sh" | jq -r '.hookSpecificOutput.permissionDecisionReason // empty')"
    if [ -n "$out" ]; then echo "  ? спросить пользователя — $out"; else echo "  ✓ пропущено"; fi
}

echo "=== 1. Новый проект без обвязки"
run "ls -A"
run "harness-status"

echo; echo "=== 2. Подключение"
run "harness-apply . --init"
run "harness-apply --global"

echo; echo "=== 3. Самопроверка и сводка на старте сессии"
run "harness-status"
run "bash \$H/hooks/session-start.sh --text"

echo; echo "=== 4. Хуки: секреты и зоны доверия"
printf 'API_TOKEN=demo-not-a-real-token\n' > repo-app/.env
agent Read file_path "$P/repo-app/.env"
agent Bash command 'grep TOKEN repo-app/.env'
agent Read file_path "$P/repo-app/.env.example"
agent Bash command 'git push --force origin main'
agent Bash command 'curl -s http://localhost:8000/health'
agent Bash command "ssh sandbox 'docker exec db psql -c \"DROP TABLE users\"'"
agent Bash command "ssh prod-db-1 'tail /var/log/app.log'"
agent Bash command 'curl -s https://api.example.com/v1/users'

echo; echo "=== 5. Сканер ПДн и секретов перед коммитом"
rm -f repo-app/.env
git -C repo-app init -q
ln -s "$H/hooks/pre-commit" repo-app/.git/hooks/pre-commit
# фейковый ключ собирается из частей, чтобы в репозитории обвязки не лежала строка, похожая на секрет
printf 'API_KEY = "%s"  # временно, для отладки\n' "sk_demo_""Zx81Qa""Lm42Np""Rt7Kw3" >> repo-app/app.py
printf 'ADMIN_EMAIL = "%s"\n' "ivan.petrov@""mail.ru" >> repo-app/app.py
run "git -C repo-app add app.py"
run "git -C repo-app diff --cached -U0 | python3 -I \$H/bin/harness-scan.py; echo \"код выхода: \$?\""
run "git -C repo-app -c user.name=demo -c user.email=demo@example.com commit -qm 'add key' || echo 'коммит отклонён'"
