#!/bin/bash
# Run on the tablet: sudo bash install.sh     Undo: sudo bash install.sh undo
set -e; cd "$(dirname "$0")"
D=/etc/systemd/system/y700-charged.service.d
if [[ $1 == undo ]]; then
  rm -f /usr/local/libexec/y700-charged "$D/enforce-thresholds.conf"
else
  install -Dm755 y700-charged /usr/local/libexec/y700-charged
  install -Dm644 override.conf "$D/enforce-thresholds.conf"
fi
systemctl daemon-reload; systemctl restart y700-charged; sleep 12
systemctl is-active y700-charged; journalctl -u y700-charged -n 5 --no-pager -o cat
cd /sys/class/power_supply/qcom-battmgr-bat; grep -H . capacity status current_now constant_charge_current charge_control_end_threshold
