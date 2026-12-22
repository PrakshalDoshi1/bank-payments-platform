#!/usr/bin/env bash
# Puts your GitHub repository name into the files that need it. Run once, then commit.
source "$(dirname "$0")/lib.sh"

url=$(git remote get-url origin 2>/dev/null) || fail "Add your GitHub repository first: git remote add origin https://github.com/YOU/REPO.git"
slug=$(sed -E 's#^(https://github\.com/|git@github\.com:|ssh://git@github\.com/)##; s#\.git/?$##; s#/$##' <<<"$url")
[[ $slug =~ ^[A-Za-z0-9-]+/[A-Za-z0-9._-]+$ ]] || fail "This is not a GitHub repository address: $url"
image=${slug,,} # Image names must be lower case.

mapfile -t files < <(grep -rl 'OWNER/REPO' chart deploy README.md || true)
[ ${#files[@]} -gt 0 ] || { echo "Already configured."; exit 0; }
sed -i -e "s#ghcr\.io/OWNER/REPO#ghcr.io/$image#g" -e "s#OWNER/REPO#$slug#g" "${files[@]}"
echo "Configured for $slug. Changed:"
printf '  %s\n' "${files[@]}"
