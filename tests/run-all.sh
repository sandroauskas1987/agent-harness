#!/usr/bin/env bash
# Все тесты обвязки: shellcheck (если установлен), хук секретов, хук зон, скрипты.
set -uo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
rc=0
step() { echo; echo "### $*"; }

if command -v shellcheck >/dev/null; then
    step "shellcheck"
    shellcheck -S warning "$here"/bin/harness-apply "$here"/bin/harness-status "$here"/hooks/*.sh "$here"/hooks/pre-commit \
        "$here"/tests/*.sh "$here"/examples/*.sh && echo "shellcheck: OK" || rc=1
else
    echo "shellcheck не установлен — пропуск"
fi
step "guard-secrets (tests/guard-test.sh)"
bash "$here/tests/guard-test.sh" "$here/tests/fixtures/zones-project" | tail -1; [ "${PIPESTATUS[0]}" = 0 ] || rc=1
step "guard-zones (tests/zones-test.sh)"
bash "$here/tests/zones-test.sh" | tail -1; [ "${PIPESTATUS[0]}" = 0 ] || rc=1
step "скрипты (tests/tools-test.sh)"
bash "$here/tests/tools-test.sh" || rc=1
echo
[ $rc = 0 ] && echo "ВСЕ ТЕСТЫ: OK" || echo "ВСЕ ТЕСТЫ: ЕСТЬ ПРОВАЛЫ"
exit $rc
