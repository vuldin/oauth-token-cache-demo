# OAuth Token Cache Demo (per-pod single-flight)

A self-contained Redpanda Connect demo of a **per-pod** OAuth token cache with **request dedupe**:
a high volume of app calls - and a burst of simultaneous 401s - collapse to roughly **one** real
token fetch instead of one per request. There is no token shared across pods, so revoking one
pod's token never makes every pod stampede the identity provider at once. Runs with no real
credentials - a mock IdP issues tokens.

## The idea
- The cache is **local to this Connect instance** ("pod"). Scale to N pods = N independent
  caches, each owning its own refresh - so one pod's revocation never stampedes from all pods.
- A `cached` processor wraps the token fetch. A request for an already-cached key is served the
  cached token **without** running the fetch. That is the dedupe: many requests -> few IdP hits.
- On a 401 / revocation the key is evicted; the next request refetches. `cached` coalesces the
  waiting requests so the refetch happens ~once, not once per request.

## Architecture
```
                ┌───────────────────────────────────────────────┐
                │  Redpanda Connect = one "pod" (streams mode)    │
  mock IdP      │                                                 │
  POST /token   │   consumer (10 req/s, threads=4)                │
  :4196 ◄───────┼──┐  each request:                               │
   counts hits  │  │   cached[key=oauth_token_app, ttl=24s]       │
   idp_mint_..  │  │     └─ on MISS only: POST /token, parse      │
                │  │   -> use Bearer token                        │
                │  │                                              │
                │  │   pod-local memory cache: token_cache        │
                │  └─ evictor (every 45s): delete key  = mock 401 │
                │   metrics :4195/metrics                         │
                └───────────────────────────────────────────────┘
```

## Quick Start
```bash
make up        # start Redpanda Connect in Docker
make stats     # requests served vs REAL IdP hits  <-- the payoff
make watch     # tail the token-flow lines (Ctrl+C to exit)
make clean     # tear down
```
No Docker? `make run-local` runs the same configs via host `rpk connect`.

## What you'll see (measured on a ~52s run)
```
consumer_requests_total  523     # app calls that needed a token
idp_mint_total           4       # times we ACTUALLY hit the IdP
```
523 requests, 4 real fetches. `make watch` shows requests streaming through on a constant token,
an `EVICTED token (simulating a 401 ...)` line every 45s, and ~one `IdP HIT` right after each
eviction.

## Honest caveat on "single-flight"
`cached` collapses the vast majority of concurrent misses, but it is **not a strict lock**: in
the run above, one eviction produced **two** near-simultaneous refetches (threads=4) while
another produced exactly one. So this is "near single-flight," which is plenty to kill the
stampede (523 -> 4). If you need a hard guarantee of exactly one fetch per refresh, serialize the
fetch path - e.g. route the token fetch through a component with `threads: 1` / `max_in_flight: 1`,
or gate it with a `cache` `add` (set-if-absent) lock key.

## Files
| Path | Role |
|------|------|
| `docker-compose.yml` | one Connect container, streams mode, ports 4195 (metrics) + 4196 (IdP) |
| `config/resources.yaml` | per-pod `token_cache` (memory) |
| `config/streams/idp.yaml` | mock IdP: `POST /token`, counts real hits via `idp_mint_total` |
| `config/streams/consumer.yaml` | the pod: steady requests, `cached` dedupe, per-scope key |
| `config/streams/evictor.yaml` | evicts the token every 45s to simulate a 401 / revocation |

## Adapting to production
- **Real IdP:** delete `config/streams/idp.yaml`; point `consumer.yaml`'s `http.url` at your
  token endpoint and supply `client_id`/`client_secret` from env.
- **expires_in-driven TTL:** instead of the fixed `ttl: 24s`, fetch the token explicitly, read
  `expires_in`, and `cache set` with `ttl` at ~80% of it.
- **Per scope** (one token type per business domain): one `cached` key (and/or cache) per scope,
  so evicting one scope's token never touches the others.
- **Strict single-flight:** see the caveat above.
- **Match your Connect version:** `CONNECT_VERSION=4.87.0 make up`.

## Credits
Structure inspired by [vuldin/redpanda-migrator-demo](https://github.com/vuldin/redpanda-migrator-demo).
