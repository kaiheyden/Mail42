#!/bin/bash
# Holt die mitgelieferten Filterlisten (EasyList, EasyPrivacy, EasyList Germany; GPLv3 / CC BY-SA 3.0).
# Die App erneuert sie später selbst. Aufruf vor einem Release: ./filterlisten.sh
set -euo pipefail
cd "$(dirname "$0")"
base=https://raw.githubusercontent.com
{
  curl -fsSL $base/uBlockOrigin/uAssets/master/thirdparties/easylist/easylist.txt
  curl -fsSL $base/uBlockOrigin/uAssets/master/thirdparties/easylist/easyprivacy.txt
  for f in adservers general_block specific_block specific_hide; do curl -fsSL $base/easylist/easylistgermany/master/easylistgermany/easylistgermany_$f.txt || true; done
} | grep -v -E '^!|^\[|#\?#|#\$#|#%#|\$.*(redirect|removeparam|csp=|replace=)' | grep -v -E '^##' > /tmp/filter.txt
wc -l /tmp/filter.txt
gzip -9 -n -c /tmp/filter.txt > app/src/main/assets/filter.txt.gz
