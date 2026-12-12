#!/bin/sh
url=http://127.0.0.1/wp-admin/install.php

while true; do
    if status=$(curl --fail --silent --show-error --max-time 5 --output /dev/null --write-out '%{http_code}' "$url"); then
        printf '%s OK HTTP %s\n' "$(date -u +%FT%TZ)" "$status"
    else
        printf '%s FAIL HTTP %s\n' "$(date -u +%FT%TZ)" "$status" >&2
    fi
    sleep 30
done
