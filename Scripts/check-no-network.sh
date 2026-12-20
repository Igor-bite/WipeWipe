#!/bin/bash
# Запрет сетевого кода в Sources/ (комментарии игнорируются).
cd "$(dirname "$0")/.."
hits=$(grep -rnE 'URLSession|NWConnection|import Network|CFNetwork|https?://' Sources/ | grep -vE '^[^:]+:[0-9]+:[[:space:]]*//')
if [ -n "$hits" ]; then
    echo "Сетевой код запрещён:" >&2
    echo "$hits" >&2
    exit 1
fi
echo "OK: сетевого кода нет"
