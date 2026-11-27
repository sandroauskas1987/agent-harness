#!/usr/bin/env python3
"""harness-scan — проверка добавляемых строк unified diff (stdin) на ПДн и секреты.

Перед коммитом (вручную или из git-хука pre-commit, см. hooks/pre-commit):
    git diff --cached -U0 | python3 -I harness-scan.py
Выход 1 и список «файл: тип × N» в stderr, если что-то найдено. Сами значения не печатает —
чтобы найденный секрет не попал в лог или в контекст агента.
"""
import os
import re
import sys
from collections import Counter
from pathlib import Path

# адреса, которые не ПДн: noreply, примеры (a@x.ru, example.com), локальные учётки (*.local, *.test)
ALLOW_EMAIL = re.compile(
    r'@(users\.noreply\.github\.com|example\.(com|org|net)'
    r'|[a-z]\.(ru|com)|[\w.-]+\.(local|test|invalid))$')

PATTERNS = {
    'телефон': re.compile(r'(?<!\d)(?:\+?7|8)[\s(-]*9\d{2}[\s)-]*\d{3}[\s-]*\d{2}[\s-]*\d{2}(?!\d)'),
    'email': re.compile(r'[\w.+-]+@(?:[\w-]+\.)+[A-Za-z]{2,}\b'),
    'токен/пароль': re.compile(
        r'(?i)(bearer\s+\d+\|[A-Za-z0-9]{20,}'
        r'|(token|secret|password|passwd|api[_-]?key)\s*(?:=|:)[ \t]?["\']?[A-Za-z0-9_\-/+]{12,})'),
    'приватный ключ': re.compile(r'BEGIN [A-Z ]*PRIVATE KEY'),
}


# файлы с заведомо синтетическими образцами (тесты сканера) — по одному пути от корня репозитория, # — комментарий;
# ищется в текущем каталоге (корень проверяемого репозитория), HARNESS_SCAN_ALLOW — другой путь
ALLOW_FILE = Path(os.environ.get('HARNESS_SCAN_ALLOW', 'harness-scan.allow'))


def allowed_files():
    if not ALLOW_FILE.exists():
        return set()
    lines = ALLOW_FILE.read_text(encoding='utf-8').splitlines()
    return {ln.strip() for ln in lines if ln.strip() and not ln.lstrip().startswith('#')}


def main():
    found = Counter()
    skip = allowed_files()
    current = None
    for line in sys.stdin:
        if line.startswith('+++ '):
            current = line[6:].strip() if line.startswith('+++ b/') else line[4:].strip()
            continue
        if not line.startswith('+') or current in skip:
            continue
        body = line[1:]
        for name, pattern in PATTERNS.items():
            for m in pattern.finditer(body):
                if name == 'email' and ALLOW_EMAIL.search(m.group(0)):
                    continue
                found[(current, name)] += 1
    for (path, name), n in sorted(found.items()):
        print(f'  {path}: {name} × {n}', file=sys.stderr)
    return 1 if found else 0


if __name__ == '__main__':
    sys.exit(main())
