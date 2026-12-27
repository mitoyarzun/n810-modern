#!/usr/bin/env bash
# Upload dist/apt to a Cloudflare R2 bucket. THIS PUBLISHES THE PACKAGES when
# the bucket has a public domain.
#
#   tools/upload-apt-repo.sh BUCKET            # needs "npx wrangler login" first
#   WHERE=--local tools/upload-apt-repo.sh X   # a test on this computer only
#
# On the domain, "Always Use HTTPS" must be off for this host: see mk-apt-repo.sh.
set -euo pipefail
export WRANGLER_HIDE_BANNER=true

BUCKET="${1:?usage: tools/upload-apt-repo.sh BUCKET}"
WHERE="${WHERE:---remote}"
cd "${DIST:-$PWD/dist}/apt"
if grep -q example.invalid ./*.install; then
  echo "the address is a placeholder: run mk-apt-repo.sh with REPO_URL" >&2; exit 1
fi

# The packages go first and Release last, so that the index never names a file
# that is not there yet. A package file never changes, but the index does.
{ find pool -type f; find . -maxdepth 1 -type f ! -name '.*'; find dists -name 'Packages*'; find dists -name 'Release*' | sort; } |
sed 's|^\./||' | while read -r f; do
  cache="no-store"
  case "$f" in
    pool/*) type=application/x-debian-package; cache="public, max-age=31536000, immutable" ;;
    *.install) type=application/x-install-instructions ;;
    *.gz) type=application/gzip ;;
    *) type=text/plain ;;
  esac
  echo "$f"
  npx --yes wrangler@4 r2 object put "$BUCKET/$f" --file "$f" --content-type "$type" \
    --cache-control "$cache" "$WHERE" </dev/null >/dev/null
done
