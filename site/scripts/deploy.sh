#!/bin/sh
# Build and deploy porter.md to Cloudflare Pages (account ID-Sky).
#   sh scripts/deploy.sh            production: only from a clean `main`
#   sh scripts/deploy.sh --preview  preview deploy of the current branch, any state
set -eu
cd "$(dirname "$0")/.."

ACCOUNT_ID=d25ec8516e8bff3746a7e4a2052334bd
PROJECT=porter-md
branch=$(git rev-parse --abbrev-ref HEAD)

if [ "${1:-}" = "--preview" ]; then
  target=$branch
  if [ "$target" = main ]; then
    echo "deploy: on main a preview would be a production deploy; use a branch" >&2
    exit 1
  fi
else
  target=main
  if [ "$branch" != main ]; then
    echo "deploy: production deploys only from main (on '$branch'); use npm run deploy:preview" >&2
    exit 1
  fi
  if [ -n "$(git status --porcelain -- .)" ]; then
    echo "deploy: uncommitted changes under site/; commit them or use a preview" >&2
    exit 1
  fi
fi

npx astro build
# Wrangler 3 caches the account here, and for `pages deploy` the cache wins over CLOUDFLARE_ACCOUNT_ID.
rm -f node_modules/.cache/wrangler/pages.json
CLOUDFLARE_ACCOUNT_ID=$ACCOUNT_ID npx wrangler pages deploy dist --project-name="$PROJECT" --branch="$target"
