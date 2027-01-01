#!/bin/bash
# Запрет сетевого кода в Sources/ (комментарии игнорируются). Исключение одно: Sources/AppUpdate —
# обновление самого приложения из GitHub Releases, и ходить он может только на github.com.
cd "$(dirname "$0")/.."
pattern='URLSession|NWConnection|import Network|CFNetwork|https?://|NSURLConnection|URLRequest|CFStream|(^|[^[:alnum:]_])socket\(|getaddrinfo'
hits=$(grep -rnE "$pattern" Sources/ | grep -vE '^[^:]+:[0-9]+:[[:space:]]*//' | grep -v '^Sources/AppUpdate/')
if [ -n "$hits" ]; then
    echo "Сетевой код запрещён:" >&2
    echo "$hits" >&2
    exit 1
fi
foreign=$(grep -rnoE 'https?://[^/"\\]+' Sources/AppUpdate | grep -vE '//(api\.)?github\.com$')
if [ -n "$foreign" ]; then
    echo "Обновление ходит не на GitHub:" >&2
    echo "$foreign" >&2
    exit 1
fi
echo "OK: сетевой код только в обновлении"
