#!/usr/bin/env bash
# PreToolUse-хук (Bash): зоны доверия для сетевых команд (RULES §Безопасность).
# Определяет, куда идёт команда (ssh/scp/rsync — хост, curl/wget — URL), и при необходимости
# возвращает permissionDecision "ask" с причиной. Ничего не разрешает сам: allow дают правила settings
# (они проверяют каждую подкоманду), хук только поднимает до вопроса — даже если allow-правило совпало.
#   песочница (ZONE_HOME_RE: localhost, *.local, *.test, имена контейнеров) — разрушающее → ask;
#   общий дев (ZONE_DEV_RE)                                                  — любое изменение → ask;
#   stage / prod (ZONE_PROD_RE)                                              — всегда ask;
#   внешний интернет                                                         — ask;
#   хост не распознан (переменная, подстановка: ssh $H)                     — ask.
# Хосты зон — ERE в .claude/harness.conf проекта. Секреты — отдельно, guard-secrets.sh (exit 2).
# Тест — tests/zones-test.sh.

input="$(cat)"
# Claude Code — Bash, Copilot (VS Code) — run_in_terminal; поле команды у обоих command.
case "$(printf '%s' "$input" | jq -r '.tool_name // ""')" in Bash|run_in_terminal|runInTerminal) ;; *) exit 0 ;; esac
cmd="$(printf '%s' "$input" | jq -r '.tool_input.command // ""')"

ZONE_HOME_RE='^(localhost|127\.0\.0\.1|sandbox|.+\.(local|test|localhost))$'
ZONE_DEV_RE=''
ZONE_PROD_RE='^(prod|stage)[-.]'
dir="${CLAUDE_PROJECT_DIR:-$(printf '%s' "$input" | jq -r '.cwd // empty')}"
conf="${dir:-$PWD}/.claude/harness.conf"
# shellcheck source=/dev/null
[ -f "$conf" ] && . "$conf"

ask() {
    jq -cn --arg r "guard-zones: $1" \
        '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "ask", permissionDecisionReason: $r}}'
    exit 0
}

# zone <хост> → home | dev | prod | ext | unk
zone() {
    local h="${1##*@}"
    h="${h//[\"\']/}"
    h="${h%%:*}"
    h="${h,,}"
    case "$h" in
        *'$'*|*'`'*) echo unk; return ;;    # хост из переменной или подстановки — куда пойдёт, не видно
        '') return ;;
    esac
    if [ -n "$ZONE_PROD_RE" ] && [[ "$h" =~ $ZONE_PROD_RE ]]; then echo prod
    elif [ -n "$ZONE_DEV_RE" ] && [[ "$h" =~ $ZONE_DEV_RE ]]; then echo dev
    elif [[ "$h" =~ $ZONE_HOME_RE ]]; then echo home
    elif [[ "$h" == *.* ]]; then echo ext
    else echo home    # имя без точки — контейнер в локальной сети docker (db, redis, app:8080)
    fi
}

declare -A seen=()
add() { local z; z="$(zone "$1")"; [ -n "$z" ] && seen[$z]+="${seen[$z]:+, }${1##*@}"; }

# ssh: первый аргумент, не являющийся опцией (у -o -p -i -l -J -F … — значение следующим словом)
read -ra w <<< "${cmd//[$'\n;&|()']/ }"
for ((i = 0; i < ${#w[@]}; i++)); do
    case "${w[i]}" in
        ssh|*/ssh)
            for ((j = i + 1; j < ${#w[@]}; j++)); do
                case "${w[j]}" in
                    -[bcDEeFIiJLlmOopQRSWw]) ((j++)) ;;
                    -*) ;;
                    *) add "${w[j]}"; break ;;
                esac
            done ;;
        scp|rsync)
            for ((j = i + 1; j < ${#w[@]}; j++)); do
                [[ "${w[j]}" =~ ^[\'\"]?([A-Za-z0-9_.@-]+):  ]] && add "${BASH_REMATCH[1]}"
            done ;;
    esac
done

# URL в любом месте команды (curl/wget, в том числе внутри ssh '…')
while read -r u; do
    [ -n "$u" ] && add "$u"
done < <(printf '%s' "$cmd" | grep -oE 'https?://[A-Za-z0-9_.@:-]+' | sed -E 's#^https?://##')

[ ${#seen[@]} -eq 0 ] && exit 0

# Разрушающее (сравнивается в нижнем регистре): данные БД, контейнеры, рекурсивное удаление, миграции, правка compose-каталогов.
# docker restart своих контейнеров в песочнице — разрешён.
destroy_re='\b(drop|truncate)[[:space:]]|\bdelete[[:space:]]+from\b|\bupdate[[:space:]]+[`"a-z0-9_.]+[[:space:]]+set\b|\binsert[[:space:]]+into\b|\balter[[:space:]]+(table|database|schema|user|role)\b|\bcreate[[:space:]]+(database|schema|user|role)\b|\b(grant|revoke)[[:space:]]'
destroy_re+='|\breplace[[:space:]]+((low_priority|delayed)[[:space:]]+)?into\b|\bload[[:space:]]+data\b|\brename[[:space:]]+(table|user)\b'
destroy_re+='|\bdelete[[:space:]]+[`"a-z0-9_.,[:space:]]*[[:space:]]from\b|\bcopy[[:space:]]+[`"a-z0-9_.]+([[:space:]]*\([^)]*\))?[[:space:]]+from\b'
destroy_re+='|\b(flushall|flushdb)\b|redis-cli[^;|&]*[[:space:]](del|unlink)[[:space:]]'
destroy_re+='|docker[[:space:]]+(rm|rmi|kill|stop|build|system[[:space:]]+prune|volume[[:space:]]+(rm|prune)|image[[:space:]]+(rm|prune)|container[[:space:]]+(rm|prune)|network[[:space:]]+rm)\b'
destroy_re+='|(docker[[:space:]]+compose|docker-compose)[[:space:]]+(up|down|build|rm|stop|kill|pull|create)\b'
destroy_re+='|\brm[[:space:]]+-[a-z]*r|\b(chmod|chown)[[:space:]]+-r\b|\bsudo\b|\b(reboot|shutdown|mkfs)\b|systemctl[[:space:]]+(stop|restart|disable|mask)'
destroy_re+='|artisan[[:space:]]+(migrate|db:(wipe|seed)|tinker|down\b|queue:(flush|forget|retry)|key:generate)'
# На общем деве изменением считается и правка файлов, рестарт, сброс кэша
devwrite_re="$destroy_re|sed[[:space:]]+-i|\\btee\\b|\\b(cp|mv|touch|mkdir|kill)[[:space:]]|docker[[:space:]]+restart|compose[[:space:]]+restart|supervisorctl[[:space:]]+(start|stop|restart)|artisan[[:space:]]+[a-z]+:(clear|cache)"
# HTTP с телом или методом записи (флаги curl регистрозависимы: -F форма, -f --fail)
post_re='-X[[:space:]]*(POST|PUT|PATCH|DELETE)\b|--request[[:space:]]+(POST|PUT|PATCH|DELETE)\b|[[:space:]](-d|--data[a-z-]*|-F|--form|--json)[[:space:]]'

lc="${cmd,,}"
containers_write() { [[ "$lc" == *containers/* ]] && printf '%s' "$lc" | grep -Eq 'sed[[:space:]]+-i|\btee\b|\b(cp|mv)[[:space:]]|[^0-9&]>[[:space:]]*[^&[:space:]/]'; }
# rm без -r (с -r ловит destroy_re): разрешено только во временных каталогах
rm_outside_tmp() {
    local seg a
    local -; set -f    # аргументы rm не раскрывать как шаблоны файлов
    while read -r seg; do
        for a in ${seg#rm}; do
            a="${a//[\"\']/}"
            case "$a" in -*|'') ;; /tmp/*|/var/tmp/*) ;; *) return 0 ;; esac
        done
    done < <(printf '%s' "$lc" | grep -oE "(^|[[:space:];&|(\"'])rm[[:space:]]+[^;&|)\"'<>]*" | sed -E "s/^[[:space:];&|(\"']+//")
    return 1
}

[ -n "${seen[prod]:-}" ] && ask "ПРОД/стейдж (${seen[prod]}): каждая команда — только с подтверждения."
[ -n "${seen[unk]:-}" ] && ask "хост не распознан (${seen[unk]}): адрес в переменной или подстановке — зону не определить."
[ -n "${seen[ext]:-}" ] && ask "внешний адрес (${seen[ext]}): обращения в интернет — по согласованию."
if [ -n "${seen[dev]:-}" ]; then
    { printf '%s' "$lc" | grep -Eq "$devwrite_re" || printf '%s' "$cmd" | grep -Eq -- "$post_re"; } \
        && ask "общий дев-стенд (${seen[dev]}): изменение затронет коллег."
fi
if [ -n "${seen[home]:-}" ]; then
    { printf '%s' "$lc" | grep -Eq "$destroy_re" || containers_write || rm_outside_tmp; } \
        && ask "песочница (${seen[home]}): разрушающая операция (БД, контейнеры, rm -r, миграции, compose-каталоги)."
fi
exit 0
