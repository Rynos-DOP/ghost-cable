#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
wrangler kv key list --binding ACTIVE --remote --prefix 'v1:' | python3 -c 'import json,sys,time; print("Active installations (30 days):",sum(k.get("expiration",0)>time.time() for k in json.load(sys.stdin)))'
