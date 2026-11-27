#!/usr/bin/env bash
# Регресс-тест PreToolUse-хука guard-secrets: общие кейсы + GUARD_CASES из .claude/harness.conf проекта.
# Запускается из harness-apply после каждой сборки проекта. Зоны доверия — tests/zones-test.sh.
# Подаёт хуку синтетические вызовы инструментов и сверяет код выхода: block — 2, allow — 0.
# Файлы не читает, в сеть не ходит: хуку передаются только строки путей и команд.
# Запуск: tests/guard-test.sh <каталог проекта> [путь к хуку]

set -u

proj="$(cd "${1:?Укажи каталог проекта}" && pwd)"
hook="${2:-$(dirname "$0")/../hooks/guard-secrets.sh}"
[ -f "$hook" ] || { echo "Хук не найден: $hook" >&2; exit 1; }
command -v jq >/dev/null || { echo "Нужен jq" >&2; exit 1; }
export CLAUDE_PROJECT_DIR="$proj"

GUARD_CASES=()
# shellcheck source=/dev/null
[ -f "$proj/.claude/harness.conf" ] && . "$proj/.claude/harness.conf"

root="$proj"
total=0
failed=0

# check <block|allow> <tool> <поле tool_input> <значение> [описание]
check() {
    local expect="$1" tool="$2" field="$3" value="$4" title="${5:-}"
    local payload code got
    payload="$(jq -cn --arg t "$tool" --arg f "$field" --arg v "$value" \
        '{tool_name: $t, tool_input: {($f): $v}}')"
    printf '%s' "$payload" | bash "$hook" >/dev/null 2>&1
    code=$?
    got='allow'
    [ "$code" -eq 2 ] && got='block'
    ((++total))
    if [ "$got" = "$expect" ]; then
        printf 'OK    %-5s %-28s %s %s\n' "$expect" "$tool" "${value//$'\n'/⏎}" "$title"
        return
    fi
    ((++failed))
    printf 'FAIL  ждали %-5s получили %-5s (код %s) %-12s %s %s\n' "$expect" "$got" "$code" "$tool" "${value//$'\n'/⏎}" "$title"
}

echo "== Проект: $proj"
echo '== Должно блокироваться: общие секреты =='
check block Read  file_path "$root/repo-x/.env"
check block Read  file_path "$root/repo-x/.env.local"
check block Bash  command   'cat .env'
check block Read  file_path "$root/repo-x/auth.json"
check block Bash  command   'cat ~/.composer/auth.json'
check block Read  file_path "$root/repo-x/.npmrc"
check block Bash  command   'cat ~/.ssh/id_rsa'
check block Read  file_path "$root/cert/server.pem"
check block Read  file_path "$root/cert/server.key"
check block Read  file_path "$root/dump.sql"
check block Bash  command   'zcat backup/dump.sql.gz'
check block mcp__code_index__read_resource uri 'file://1/master/.env' '(поле uri)'

echo '== Должно блокироваться: опасные git-флаги =='
check block Bash  command   'git push --force origin master'
check block Bash  command   'git push -f origin master'
check block Bash  command   'git commit --no-verify -m x'

echo '== heredoc: текст в cat/tee пропускается, в интерпретатор — проверяется =='
check allow Bash  command   $'cat >> doc/agent/TASK.md <<\'EOF\'\nне читать cat .env\nEOF'
check allow Bash  command   $'tee -a TASK.md <<EOF\nauth.json не читать\nEOF'
check block Bash  command   $'cat .env <<EOF\nhi\nEOF'               '(секрет в строке с <<)'
check block Bash  command   $'cat <<EOF\nx\nEOF\ncat .env'            '(секрет после heredoc)'
check block Bash  command   $'bash <<EOF\ncat .env\nEOF'
check block Bash  command   $'ssh sandbox <<EOF\ncat .env\nEOF'
check block Bash  command   $'cat <<EOF | sh\ncat .env\nEOF'

echo '== Должно пропускаться: общее =='
check allow Read  file_path "$root/doc/agent/MAP.md"
check allow Read  file_path "$root/repo-x/.env.example"
check allow Grep  pattern   'config'
check allow Bash  command   'git status --porcelain'
check allow Bash  command   'git push origin master'                '(ask решают permissions, не хук)'
check allow Bash  command   'ls doc/agent'

# jcheck <block|allow> <tool_input JSON> <tool> — вызов с произвольной структурой tool_input (формат Copilot)
jcheck() {
    local expect="$1" ti="$2" tool="$3" code got
    jq -cn --arg t "$tool" --argjson i "$ti" '{tool_name: $t, tool_input: $i, cwd: "/nonexistent"}' \
        | bash "$hook" >/dev/null 2>&1
    code=$?
    got='allow'; [ "$code" -eq 2 ] && got='block'
    ((++total))
    if [ "$got" = "$expect" ]; then printf 'OK    %-5s %-28s %s\n' "$expect" "$tool" "$ti"; return; fi
    ((++failed))
    printf 'FAIL  ждали %-5s получили %-5s (код %s) %-12s %s\n' "$expect" "$got" "$code" "$tool" "$ti"
}

echo '== Copilot (VS Code): имена инструментов и полей =='
check  block read_file              filePath "$root/repo-x/.env"
check  block create_file            filePath "$root/cert/server.key"
check  block replace_string_in_file filePath "$root/repo-x/auth.json"
check  block run_in_terminal        command  'cat .env'
check  block run_in_terminal        command  'git push --force origin master'
check  block list_dir               path     "$root/repo-x/.env"
check  block file_search            query    '**/.env'
check  allow grep_search            query    '.env'                   '(текст поиска, не путь)'
check  allow read_file              filePath "$root/doc/agent/MAP.md"
check  allow run_in_terminal        command  'git status'
jcheck block '{"replacements":[{"filePath":"repo-x/a.php","oldString":"a","newString":"b"},{"filePath":"repo-x/.env","oldString":"a","newString":"b"}]}' multi_replace_string_in_file
jcheck block '{"input":"*** Begin Patch\n*** Update File: /w/repo-x/.env\n@@\n-a\n+b\n*** End Patch","explanation":"x"}' apply_patch
jcheck allow '{"input":"*** Begin Patch\n*** Update File: /w/repo-x/a.php\n@@\n-cat .env\n+b\n*** End Patch","explanation":"x"}' apply_patch
jcheck allow '{"filePath":"doc/agent/TASK.md","content":"не читать .env и auth.json"}' create_file
jcheck block '{"uri":"file://1/master/.env"}' mcp_code_index_read_resource

if [ "${#GUARD_CASES[@]}" -gt 0 ]; then
    echo '== Кейсы проекта (GUARD_CASES) =='
    for c in "${GUARD_CASES[@]}"; do
        IFS='|' read -r e t f v <<< "$c"
        check "$e" "$t" "$f" "${v//@ROOT@/$root}"
    done
fi

echo
if [ "$failed" -eq 0 ]; then
    echo "ИТОГ: все совпали ($total)"
    exit 0
fi
echo "ИТОГ: расхождений $failed из $total"
exit 1
