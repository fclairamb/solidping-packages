#!/bin/sh
# Post-remove script: forgets the removed unit. /var/lib/solidping and the
# solidping account are kept, as other packages do with their data.
if [ -d /run/systemd/system ]; then
  systemctl daemon-reload >/dev/null 2>&1 || true
fi
exit 0
