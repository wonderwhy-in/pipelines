#!/usr/bin/env bash
# Takes every hidden file and folder out of the web zip; the folder .well-known
# stays. The web server never serves them, and this zip becomes an artifact of a
# public repo: anybody can read what is in it. Run by x_deploy_base_web.yml.
#
#   bash strip_hidden.sh <webDeploy.zip>
#
# Fails when a hidden path is left, or when a file that app links and passkeys
# need is not in the zip.
set -euo pipefail

zip_file=${1:?usage: strip_hidden.sh <webDeploy.zip>}

# Entries with a hidden part anywhere in their path, ".well-known" itself aside.
hidden() {
  unzip -Z1 "$zip_file" | awk -F/ '{
    for (i = 1; i <= NF; i++)
      if ($i ~ /^\./ && $i != ".well-known") { print; next }
  }'
}

names=$(hidden)
if [ -n "$names" ]; then
  printf 'Taking out of the zip:\n%s\n' "$names"
  list=()
  while IFS= read -r name; do list+=("$name"); done <<<"$names"
  # -nw: a name is a name, not a pattern. Exit 12 is "nothing to take out".
  zip -q -nw -d "$zip_file" "${list[@]}" || [ $? -eq 12 ]
fi

left=$(hidden)
if [ -n "$left" ]; then
  echo "::error::Hidden files are still in the web zip, so it is not uploaded or shipped: $(tr '\n' ' ' <<<"$left")"
  exit 1
fi
entries=$(unzip -Z1 "$zip_file")
for file in assetlinks.json apple-app-site-association; do
  path="webDeploy/wondermoveSite/.well-known/$file"
  if ! grep -qxF "$path" <<<"$entries"; then
    echo "::error::$path is not in the web zip, so it is not uploaded or shipped. App links and passkeys need it."
    exit 1
  fi
done
