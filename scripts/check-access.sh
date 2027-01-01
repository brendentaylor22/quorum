#!/usr/bin/env bash
# Check the identity-proxy split on a single-hostname deployment, from outside:
# the start page and room creation need a login, room links do not.
# See "On one hostname" in docs/self-hosting.md.
#
# Usage: scripts/check-access.sh https://quorum.example.org
#
# Run it logged out (curl sends no Access cookie) after changing the proxy and
# after every upgrade. It recognises Cloudflare Access redirects. It creates no
# room unless the wall is broken, which is the failure it exists to find.
set -uo pipefail

base="${1:-}"
base="${base%/}"
if [[ "$base" != https://* ]]; then
  echo "usage: $0 https://<hostname>" >&2
  exit 2
fi
fail=0

probe() { # method path -> "status redirect"
  curl -s -o /dev/null --max-time 15 --path-as-is -X "$1" \
    -H 'x-quorum-request: 1' -H "origin: $base" \
    -w '%{http_code} %{redirect_url}' "$base$2"
}
gated() { [[ "$1" == 30?\ *cloudflareaccess.com/* ]]; }
report() { # passed label
  if [[ "$1" == yes ]]; then echo "ok    $2"; else echo "FAIL  $2"; fail=1; fi
}

echo '== needs a login'
for request in 'GET /' 'GET /api/rooms' 'POST /api/rooms' 'POST /api/rooms?x=1' \
  'GET /health/ready'; do
  result=$(probe "${request%% *}" "${request#* }")
  gated "$result" && passed=yes || passed=no
  report "$passed" "$request (${result%% *})"
done

echo '== cannot create a room through a public path'
for path in /api/rooms/ /api/rooms// //api/rooms /api/rooms/. /api/rooms/%2e \
  /api/rooms/x/.. /api/host/../rooms /api/host/%2e%2e/rooms \
  /api/host/..%2frooms /api/rooms%2f /assets/../api/rooms; do
  result=$(probe POST "$path")
  { gated "$result" || [[ "$result" == 40[04]* ]]; } && passed=yes || passed=no
  report "$passed" "POST $path (${result%% *})"
done

echo '== open to anyone with a link'
# The page's own bundle too, so a build that loads from a new path shows up here
# instead of as a blank page for guests.
assets=$(curl -s --max-time 15 "$base/join/check" |
  grep -oE '(src|href)="/[^"]+"' | cut -d'"' -f2)
report "$([[ -n "$assets" ]] && echo yes || echo no)" 'join page names its assets'
for path in /join/check /host/check /privacy /api/instance /api/catalog $assets; do
  result=$(probe GET "$path")
  [[ "$result" == 200* ]] && passed=yes || passed=no
  report "$passed" "GET $path (${result%% *})"
done
for path in /api/invites/check /api/host/check /api/rooms/check; do
  # Quorum itself refusing a made-up token: the request got through.
  result=$(probe GET "$path")
  [[ "$result" == 40[014]* ]] && passed=yes || passed=no
  report "$passed" "GET $path (${result%% *})"
done

exit "$fail"
