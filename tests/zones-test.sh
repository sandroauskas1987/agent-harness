#!/usr/bin/env bash
# Регресс-тест PreToolUse-хука guard-zones на вымышленных хостах (tests/fixtures/zones-project).
# ask — хук вернул permissionDecision "ask", pass — промолчал. В сеть не ходит: хук только разбирает строку команды.
# Запуск: tests/zones-test.sh   → в конце «ИТОГ: …», код 1 при расхождениях.
set -u

here="$(cd "$(dirname "$0")" && pwd)"
zhook="$here/../hooks/guard-zones.sh"
command -v jq >/dev/null || { echo "Нужен jq" >&2; exit 1; }
export CLAUDE_PROJECT_DIR="$here/fixtures/zones-project"
total=0; failed=0

# zcheck <ask|pass> <команда> [инструмент]
zcheck() {
    local expect="$1" value="$2" tool="${3:-Bash}" got
    got="$(jq -cn --arg t "$tool" --arg v "$value" '{tool_name: $t, tool_input: {command: $v}}' | bash "$zhook" 2>/dev/null \
        | jq -r '.hookSpecificOutput.permissionDecision // empty' 2>/dev/null)"
    got="${got:-pass}"
    ((++total))
    if [ "$got" = "$expect" ]; then
        printf 'OK    %-5s %-16s %s\n' "$expect" "$tool" "${value//$'\n'/⏎}"
        return
    fi
    ((++failed))
    printf 'FAIL  ждали %-5s получили %-5s %-12s %s\n' "$expect" "$got" "$tool" "${value//$'\n'/⏎}"
}

echo '== Песочница — без вопросов, разрушающее — ask =='
zcheck pass "ssh sandbox 'docker ps'"
zcheck pass "ssh -o BatchMode=yes sandbox 'docker exec -i db mariadb -e \"SELECT 1\"'"
zcheck pass "ssh sandbox 'docker restart app'"
zcheck pass "ssh sandbox 'psql -c \"select * from t where updated_at > now()\"'"
zcheck pass "curl -s -X POST http://api.test/v1/x -d '{}'"
zcheck pass "scp file.sql sandbox:~/tmp/"
zcheck ask  "ssh sandbox 'docker exec -i db mariadb -e \"DROP DATABASE x\"'"
zcheck ask  "ssh sandbox 'cd ~/containers/x && docker compose up -d'"
zcheck ask  "ssh sandbox 'sed -i s/a/b/ ~/containers/nginx/x.conf'"
zcheck ask  "ssh sandbox 'docker exec app php artisan migrate'"
echo '== Песочница — закрытые дыры (REPLACE, LOAD DATA, RENAME, DELETE t FROM, COPY FROM, Redis, rm вне /tmp) =='
zcheck ask  "ssh sandbox 'docker exec -i db mariadb -e \"REPLACE INTO t VALUES (1)\"'"
zcheck ask  "ssh sandbox 'mariadb -e \"replace low_priority into t select * from s\"'"
zcheck ask  "ssh sandbox 'mariadb -e \"LOAD DATA INFILE \\\"/tmp/x.csv\\\" INTO TABLE t\"'"
zcheck ask  "ssh sandbox 'mariadb -e \"RENAME TABLE a TO b\"'"
zcheck ask  "ssh sandbox 'mariadb -e \"DELETE t1 FROM t1 JOIN t2 ON t1.id = t2.id\"'"
zcheck ask  "ssh sandbox 'psql -c \"COPY users (id, name) FROM STDIN\"'"
zcheck ask  "ssh sandbox 'docker exec redis redis-cli FLUSHALL'"
zcheck ask  "ssh sandbox 'docker exec redis redis-cli del session:1'"
zcheck ask  "ssh sandbox 'rm -f ~/important.sql'"
zcheck ask  "ssh sandbox 'cd ~/data && rm *.sql'"
zcheck pass "ssh sandbox 'rm -f /tmp/x.sql /var/tmp/y'"
zcheck pass "ssh sandbox 'docker exec redis redis-cli get session:1'"
zcheck pass "ssh sandbox 'mariadb -e \"SELECT REPLACE(name, 1, 2) FROM t\"'"
zcheck pass "ssh sandbox 'mariadb -e \"SELECT * FROM t WHERE note = 1\"'"
zcheck pass "ssh sandbox 'psql -c \"COPY (SELECT 1) TO STDOUT\"'"
zcheck pass "ssh sandbox 'grep -c form /var/log/x; docker logs --since 5m app'"
echo '== Copilot run_in_terminal — те же правила =='
zcheck ask  "ssh prod-web1 uptime" run_in_terminal
zcheck ask  "curl -s https://example.com/" run_in_terminal
zcheck pass "ssh sandbox docker ps" run_in_terminal
echo '== Хост в переменной — ask =='
zcheck ask  "H=prod-db-1; ssh \$H 'cat /var/log/x'"
zcheck ask  "ssh -o BatchMode=yes \"\$HOST\" 'docker ps'"
zcheck ask  "ssh \$(cat hosts | head -1) uptime"
echo '== Общий дев — чтение без вопросов, изменение — ask =='
zcheck pass "ssh -o BatchMode=yes dev-box 'docker logs --since 10m api'"
zcheck pass "curl -s https://api.dev.example.com/health"
zcheck ask  "ssh -o BatchMode=yes dev-box 'docker restart api'"
zcheck ask  "ssh dev-box 'docker exec api sed -i s/a/b/ x'"
zcheck ask  "curl -s -X POST https://api.dev.example.com/v1/x"
echo '== Прод, стейдж, внешний интернет — ask =='
zcheck ask  "ssh -o BatchMode=yes -o ConnectTimeout=10 prod-api-1 'docker ps'"
zcheck ask  "scp stage-web-2:/var/log/x ."
zcheck ask  "curl -s https://www.shop.example/health"
zcheck ask  "curl -s https://api.github.com/repos/x"
zcheck pass 'git status && ls'
zcheck pass 'ls' Read

echo
if [ "$failed" -eq 0 ]; then echo "ИТОГ: все совпали ($total)"; exit 0; fi
echo "ИТОГ: расхождений $failed из $total"
exit 1
