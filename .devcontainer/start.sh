#!/bin/sh
set -eu
cd "$(dirname "$0")/../superset-demo"
mkdir -p .runtime
chmod 700 .runtime

nohup sh start.sh > .runtime/start.log 2>&1 < /dev/null &
pid=$!
until curl -fsS --max-time 3 http://127.0.0.1:8088/health >/dev/null 2>&1; do
    if ! kill -0 "$pid" 2>/dev/null; then
        tail -n 40 .runtime/start.log
        exit 1
    fi
    sleep 1
done
echo "Apache Superset готов. Откройте порт 8088 на вкладке Ports."
