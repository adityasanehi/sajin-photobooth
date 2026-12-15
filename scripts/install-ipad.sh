#!/bin/sh
# Install a .tipa on the USB-connected jailbroken iPad through TrollStore (key-only SSH over iproxy).
# Usage: scripts/install-ipad.sh [dist/Sajin-x.y.z.tipa]
set -e
TIPA=${1:-$(ls -t dist/*.tipa | head -1)}
PORT=2222
pgrep -f "iproxy.* $PORT:22" >/dev/null || { iproxy $PORT:22 >/dev/null 2>&1 & sleep 1; }
S="ssh -o BatchMode=yes -p $PORT mobile@127.0.0.1"
scp -q -o BatchMode=yes -P $PORT "$TIPA" mobile@127.0.0.1:/tmp/sajin.tipa
$S 'sudo -n $(ls /var/containers/Bundle/Application/*/TrollStore.app/trollstorehelper | head -1) install /tmp/sajin.tipa; rm -f /tmp/sajin.tipa'
echo "installed $(basename "$TIPA")"
