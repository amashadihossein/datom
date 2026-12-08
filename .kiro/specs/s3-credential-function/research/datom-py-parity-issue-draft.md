## Bring datom-py's S3 credentials and address handling in line with R datom 0.3.0

R datom's `s3-credential-function` spec (amashadihossein/datom#134, part 3b) settled how a store takes credentials and where requests go. As agreed in October, datom-py follows in its own PR. Each row below says what R does now and what datom-py does (datom-py 0.1.0, read on 2026-11-10).

| Point | R datom 0.3.0 | datom-py 0.1.0 |
|---|---|---|
| Who renews short-lived keys | datom, before each request, once 15 minutes or less are left | botocore's refreshable credentials |
| A renewal that fails 10-15 minutes before expiry | Stops at once with `datom_credentials_failed` | botocore logs it and keeps using the held keys until 10 minutes before expiry |
| A credential failure inside a command | Reaches the caller as itself, never reworded or turned into a warning | Not checked |
| Saved store or connection | Function form holds no key (keys live in private memory under an id); keys form holds them, documented | Open (its pickling task) |
| First call of the function | When the store checks the bucket; otherwise the first request | At connect |
| Where the endpoint is given | On the store; with governance, from `ref.json` | No endpoint argument; standard AWS only |
| `AWS_ENDPOINT_URL*` set with no endpoint | Refused, naming the variable | Silently ignored |
| Other configured endpoints (`~/.aws/config`) | The address is always passed explicitly | Ignored through a botocore setting |
| Regions with no `s3.<region>.amazonaws.com` address | Refused unless an endpoint is given | Resolved by botocore |
| `ref.json`'s `endpoint` field | Read and followed | Not applicable until datom-py reads `ref.json` |
| A location from `ref.json` that is not standard AWS | A message at connect | Not applicable until then |

Writes and the writer floor do not apply: datom-py only reads.

### Shared reader cases

No new reader case is needed for this: the change is in how a store is built and where requests go, not in what a read returns. If datom-py later reads `ref.json`, the `endpoint` field is the one to follow.

### Scope for datom-py

One PR, decided there. The rows most likely to matter to readers are the first three (renewal, a failed renewal, the failure reaching the caller) and the endpoint on the store.
