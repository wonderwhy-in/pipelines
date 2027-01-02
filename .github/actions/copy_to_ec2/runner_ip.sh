#!/usr/bin/env bash
# Writes this runner's public IP to GITHUB_ENV as IP_ADDRESS, for the SSH rule of the security group.
# Only a plain IPv4 address is taken: the answer comes from an outside site and must never run as shell code.
# wonderWhy and pipelines each have this file: keep the two the same.
set -euo pipefail

: "${GITHUB_ENV:?}"

for url in https://checkip.amazonaws.com https://api.ipify.org https://ifconfig.me/ip; do
  ip=$(curl -4 -fsS --max-time 10 "$url") || ip=""
  # trim around the answer only: lines inside it stay, so two lines never become one address
  ip=${ip#"${ip%%[![:space:]]*}"}
  ip=${ip%"${ip##*[![:space:]]}"}
  if [[ $ip =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]; then
    echo "IP_ADDRESS=$ip" >>"$GITHUB_ENV"
    exit 0
  fi
  echo "::warning::$url did not give this runner's IP address."
done

echo "::error::No site gave this runner's IP address, so the server was not touched. Run the failed job again."
exit 1
