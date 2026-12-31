#!/bin/sh
# Test explicit proxy: usage test-proxy.sh [url]
URL="${1:-https://www.gstatic.com/generate_204}"
curl -s -o /dev/null -w '%{http_code}\n' -x http://127.0.0.1:7890 "$URL" --max-time 15
