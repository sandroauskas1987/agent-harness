#!/usr/bin/env bash
# tools-test.sh — регресс скриптов обвязки без сети и секретов:
#   harness-scan — образцы ПДн/секретов (собираются в рантайме, в файле их нет) и ложные срабатывания;
#   task-move    — перенос туда-обратно на синтетическом проекте, починка ссылок;
#   harness-apply / harness-status — подключение пустого проекта во временном $HOME.
# Запуск: tests/tools-test.sh   → в конце «ИТОГ: …», код 1 при провале.
set -uo pipefail

H="$(cd "$(dirname "$0")/.." && pwd)"
SK=$H/skills
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
pass=0; fail=0
ok()  { pass=$((pass + 1)); }
bad() { fail=$((fail + 1)); echo "FAIL: $*"; }
# expect <ok|err> <описание> <команда…>
expect() {
    local want=$1 name=$2 got; shift 2
    if "$@" >/dev/null 2>&1; then got=ok; else got=err; fi
    [ "$got" = "$want" ] && ok || bad "$name (ожидал $want, получил $got)"
}

# ---------- harness-scan ----------
scan() { python3 -I "$H/bin/harness-scan.py"; }
# образцы склеиваются из частей, чтобы сам тест не выглядел как утечка для внешних сканеров
pw="pass""word=Sup3r""Secret""Value123"
key="-----BEGIN OPENSSH PRIV""ATE KEY-----"
printf '+++ b/f\n+%s\n' "$pw" | scan 2>/dev/null; [ $? = 1 ] && ok || bad "scan: пароль"
printf '+++ b/f\n+tel 8 (9%s) 345-67-89\n' 12 | scan 2>/dev/null; [ $? = 1 ] && ok || bad "scan: телефон"
printf '+++ b/f\n+mail ivan.petrov@%s\n' "mail.ru" | scan 2>/dev/null; [ $? = 1 ] && ok || bad "scan: email"
printf '+++ b/f\n+%s\n' "$key" | scan 2>/dev/null; [ $? = 1 ] && ok || bad "scan: ключ"
printf '+++ b/f\n+API_KEY = "%s"\n' "sk_test_""Zx81Qa""Lm42Np" | scan 2>/dev/null; [ $? = 1 ] && ok || bad "scan: api key с пробелами"
printf '+++ b/f\n+Authorization: Bearer 20|%s\n' "abcdefghijklmnop""qrstuvwxyz" | scan 2>/dev/null; [ $? = 1 ] && ok || bad "scan: bearer"
out=$(printf '+++ b/f\n+%s\n' "$pw" | scan 2>&1); [[ $out != *Sup3r* && $out == *"f: токен/пароль × 1"* ]] && ok || bad "scan: значение не печатается: $out"
printf '+++ b/f\n+user@10.1.2.3 dev@example.com bot@users.noreply.github.com a@x.ru\n+API_PASSWORD= API_TOKEN=\n+printf "Bearer %%s"\n-password=old_removed_line_123\n' \
    | scan 2>/dev/null; [ $? = 0 ] && ok || bad "scan: ложные срабатывания"
printf 'tests/x.sh\n' > "$TMP/allow"
printf '+++ b/tests/x.sh\n+%s\n' "$pw" | HARNESS_SCAN_ALLOW="$TMP/allow" scan 2>/dev/null; [ $? = 0 ] && ok || bad "scan: allow-файл"

# ---------- task-move ----------
P="$TMP/proj"; mkdir -p "$P/doc/agent" "$P/doc/T-1" "$P/doc/T-2" "$P/doc/done/OLD" "$TMP/skills/s"
printf '# idx\n- [T-1](../T-1/TASK.md)\n- [OLD](../done/OLD/TASK.md)\n' > "$P/doc/agent/TASK.md"
printf '# T-1\nсм. [T-2](../T-2/TASK.md), [OLD](../done/OLD/TASK.md), [map](../agent/MAP.md)\nистория: doc/T-1/x.sql\n' > "$P/doc/T-1/TASK.md"
printf '# T-2\nсвязано: [T-1](../T-1/TASK.md)\n' > "$P/doc/T-2/TASK.md"
printf '# OLD\n' > "$P/doc/done/OLD/TASK.md"; printf '# map\n' > "$P/doc/agent/MAP.md"
printf 'пример — `proj/doc/T-1/TASK.md`\n' > "$TMP/skills/s/SKILL.md"
cp -r "$P" "$TMP/proj.orig"; cp -r "$TMP/skills" "$TMP/skills.orig"
tm() { TASK_MOVE_SKILLS="$TMP/skills" python3 -I "$SK/task-close/task-move" "$@"; }
tm "$P" T-1 "done" >/dev/null 2>&1 && [ -d "$P/doc/done/T-1" ] && ok || bad "task-move done"
links_ok=1
while read -r f link; do [ -e "$(dirname "$f")/$link" ] || { links_ok=0; echo "  битая: $f → $link"; }; done < <(
    grep -roE '\]\([^)]+\)' "$P/doc" --include=*.md | sed -E 's/:\]\(/ /; s/\)$//')
[ $links_ok = 1 ] && ok || bad "task-move: битые ссылки после done"
grep -q 'doc/done/T-1/' "$TMP/skills/s/SKILL.md" && ok || bad "task-move: текстовый путь в скилле"
grep -q 'история: doc/T-1/x.sql' "$P/doc/done/T-1/TASK.md" && ok || bad "task-move: история переписана"
tm "$P" T-1 reopen >/dev/null 2>&1 && diff -r "$TMP/proj.orig" "$P" >/dev/null && diff -r "$TMP/skills.orig" "$TMP/skills" >/dev/null \
    && ok || bad "task-move: туда-обратно не совпало"
expect err "task-move: нет папки"      tm "$P" NOPE "done"
expect err "task-move: имя done"       tm "$P" "done" "done"
expect err "task-move: имя ../x"       tm "$P" ../x "done"
expect err "task-move: занято"         bash -c "mkdir -p '$P/doc/done/T-2' && TASK_MOVE_SKILLS='$TMP/skills' python3 -I '$SK/task-close/task-move' '$P' T-2 done"

# ---------- harness-apply / harness-status: пустой проект во временном $HOME ----------
export HOME="$TMP/home"; mkdir -p "$HOME"
D="$TMP/new-project"; mkdir -p "$D"
st() { "$H/bin/harness-status" "$@"; }
out=$(st "$D"); [[ $out == "harness: НЕ ПОДКЛЮЧЁН"* ]] && ok || bad "status до подключения: $out"
expect ok  "apply --init"              "$H/bin/harness-apply" "$D" --init
for f in CLAUDE.md .kodarules AGENTS.md .claude/settings.json .claude/CLAUDE.harness.md .claude/harness.conf \
         .github/instructions/project.instructions.md .kodaignore doc/agent/TASK.md; do
    [ -f "$D/$f" ] && ok || bad "apply --init: нет $f"
done
grep -q '@HARNESS@' "$D/AGENTS.md" "$D/.claude/settings.json" && bad "apply: не подставлен @HARNESS@" || ok
jq -e --arg h "$H" '.hooks.PreToolUse[0].hooks[0].command == "bash \($h)/hooks/guard-secrets.sh"' "$D/.claude/settings.json" >/dev/null \
    && ok || bad "apply: путь хука в settings.json"
out=$(st "$D"); [[ $out == "harness: ПРОБЛЕМЫ"*"скиллы не разложены"* ]] && ok || bad "status без скиллов: $out"
expect ok  "apply --global"            "$H/bin/harness-apply" --global
[ -L "$HOME/.claude/skills/tdd" ] && [ -f "$HOME/.agents/skills/tdd/SKILL.md" ] && ok || bad "apply --global: скиллы"
out=$(st "$D"); [[ $out == "harness: OK"* ]] && ok || bad "status после подключения: $out"
expect ok  "apply --check свежая"      "$H/bin/harness-apply" "$D" --check
echo '# правка' >> "$D/.kodarules"
out=$(st "$D"); [[ $out == *"сборка устарела"*"project.instructions.md"* ]] && ok || bad "status после правки .kodarules: $out"
expect err "apply --check устаревшая"  "$H/bin/harness-apply" "$D" --check
expect ok  "apply пересборка"          "$H/bin/harness-apply" "$D"
cp "$D/CLAUDE.md" "$TMP/claude.md"; printf 'x\n' > "$D/CLAUDE.md"
out=$(st "$D"); [[ $out == *"CLAUDE.md не подключает @AGENTS.md"* ]] && ok || bad "status: CLAUDE.md без @AGENTS.md"
cp "$TMP/claude.md" "$D/CLAUDE.md"
out=$(CLAUDE_PROJECT_DIR="$D" bash "$H/hooks/session-start.sh" </dev/null | jq -r .hookSpecificOutput.additionalContext)
[[ $out == *"Среда на старте сессии"*"harness: OK"* ]] && ok || bad "session-start: $out"

echo "ИТОГ: прошло $pass, провалено $fail"
[ "$fail" = 0 ]
