[← Snag](../README.md)

# Command line and AI agents

- [Query captured traffic](#query-captured-traffic)
- [Check a flow while a test runs](#check-a-flow-while-a-test-runs)
- [Use it from an AI agent (MCP)](#use-it-from-an-ai-agent-mcp)
- [Record responses to files](#record-responses-to-files)

## Query captured traffic

`scripts/snag-query` reads what the running Snag has captured. The app includes a copy at `Snag.app/Contents/Resources/snag-query`. It needs Python 3 (`python3`), which macOS installs with the Command Line Tools.

```bash
scripts/snag-query status                                  # is Snag up, and how much has it seen
scripts/snag-query devices                                 # devices, and the apps on each
scripts/snag-query requests --bundle com.example.app --status 4xx,5xx --since 10m
scripts/snag-query requests --url /api/cart --method POST --search sku-123 --limit 20
scripts/snag-query request <id> --max-body 4096            # headers, bodies, timing and a cURL command
scripts/snag-query request <id> --reveal                   # with tokens, passwords and cookies as captured
scripts/snag-query compare <id> <other id>                 # what differs between two requests
scripts/snag-query compare-runs --bundle-a com.example.old --bundle-b com.example.new --since-a 10m --since-b 5m
scripts/snag-query compare-events --bundle-a com.example.old --bundle-b com.example.new   # analytics of two runs
scripts/snag-query flow-check --bundle com.example.app --since 2m --expect-event "Add to Cart" --expect-url /cart/items
scripts/snag-query flow-baseline --bundle com.example.app --since 2m --output flows/add-to-cart.json
scripts/snag-query flow-check --bundle com.example.app --since 2m --baseline flows/add-to-cart.json
scripts/snag-query check --bundle com.example.app          # calls that fail, repeat, are slow or leak secrets
scripts/snag-query events --bundle com.example.app --search checkout
scripts/snag-query api-changes --since 1d                  # response fields that changed
scripts/snag-query spec-check --spec openapi.yaml --bundle com.example.app   # responses that differ from the spec
scripts/snag-query spec-draft --bundle com.example.app --output draft.yaml   # an OpenAPI file from the captured JSON
scripts/snag-query flow-test --bundle com.example.app --since 2m --language kotlin --output ./CartFlowTest
scripts/snag-query logs --device <simulator UDID> --level error --since 5m
scripts/snag-query wait --url /api/cart --timeout 60       # the app's next request to it, in full, once it is answered
scripts/snag-query resend <id> --header 'X-Debug: 1'       # send it again from the Mac and print the result
scripts/snag-query mock add --from <id> --status 503       # answer that request with a 503 from now on
scripts/snag-query mock add --bundle com.example.app --url '*/v1/cart' --body '{"items":[]}' --delay 2000
scripts/snag-query mock list
scripts/snag-query mock off all                            # also: on, remove
scripts/snag-query bad-day on --bundle com.example.app --errors 30 --status 500,503 --delay 800
scripts/snag-query bad-day off --bundle com.example.app
scripts/snag-query session save --bundle com.example.app --since 5m --name 'Cart flow'
scripts/snag-query session replay <session id> --bundle com.example.app  # also: list, stop, remove
scripts/snag-query break start <id>                        # change that response field by field; also: status, skip, mark, stop
scripts/snag-query story start --bundle com.example.app    # then use the app; also: status, stop
scripts/snag-query story save --output ./cart-story        # screens as JPEG, story.md and story.html
```

- Lists return the last `--limit` matches (default 50 requests, 100 logs, at most 3,000), oldest first, ordered by when the device started each request.
- `--status` takes codes (`404`), classes (`4xx`), `pending` and `timeout` (no response 60 seconds after the request started), comma-separated. `--since` takes an age (`90s`, `5m`, `2h`, `1d`) or an ISO 8601 time. `--url` and `--search` ignore case; `--search` also looks at the method, status, headers and text bodies up to 1 MB. Replies mask secrets as the window does, including your own secret names; `--reveal` returns them as captured.
- `requests --type api|media|asset` leaves out the other kinds. While an app plays a video, `--type api` finds its API requests.
- `--device` matches a device id, or a device name exactly. `--bundle` matches the app that sent each request, which stays correct when two apps share a simulator.
- `request` says when a request was much slower than usual and what took the time, and `compare` and `compare-runs` compare timing without counting it as a difference.
- `request` prints a body as text when it is UTF-8 and as base64 otherwise, cut at `--max-body` bytes (default 64 KB), and a `snag://request/<id>` link that opens the request in Snag.
- `wait` takes the filters of `requests` and returns the app's next match that has its response, in full. It gives up after `--timeout` seconds (default 30, at most 120) with exit code 1. Start it before the action in the app, or pass `--since 10s` to count requests that already arrived.
- `compare-runs` compares the requests of two apps, or of one app at two times (`--since-a`, `--until-a`, `--since-b`, `--until-b`), and prints what **Compare Runs** shows. Times count from when Snag received a request. `--url` narrows it to some requests, `--all-types` adds media, scripts and fonts, and `--show-ignored` adds values that change on every run.
- `compare-events` compares the analytics events of two runs and takes the same flags, without `--all-types` and `--limit`. On Android, Snag sees only the events sent through an `OkHttpClient` that has the Snag interceptor, so add it to the analytics client too. When only one run has events, the result says so.
- `flow-check` prints what **Flow Check** shows. `--expect-event` takes an event's exact name and `--expect-url` part of a URL; repeat them for more. It exits with `4` when a check fails, so a script can stop on it.
- `flow-baseline` saves a good run as a file to commit, and `flow-check --baseline` compares a later run with it. [Flow baselines](features.md#flow-baselines) says what fails and what is only a note. `--replace` writes a new version and keeps what the file marks as optional. `--url` limits the saved requests, not the events.
- `resend` sends a captured request from your Mac with its captured tokens, prints the result, and lists it in Snag marked **RESENT**. `--method`, `--url`, `--header` and `--body` replace parts of it; an empty header value or body removes it. It is a real request that can change data, so it is off until you turn on **Settings → Let AI tools and scripts resend requests**. It goes only to the server the request was captured from, and does not follow redirects.
- `logs` works with the Logs tab closed: each query makes connected apps send their logs for the next 30 minutes. Logs from before the first query are missing, and the reply says so in a `note`. **Settings → Collect logs while the Logs tab is closed** keeps them coming all the time.
- Every command takes `--json` and prints the app's reply as is: `{"ok": true, "result": …}`, with an optional `note`, or `{"ok": false, "error": {"code", "message"}}`. Exit codes: `0` ok, `1` the app refused the query, `2` usage error, `3` Snag is not reachable, `4` the flow check failed.

## Check a flow while a test runs

`run` starts your command, such as a UI test, and then does a `flow-check` of what the app sent while it ran:

```bash
scripts/snag-query run --bundle com.example.app --baseline flows/add-to-cart.json \
  --expect-event "Add to Cart" --report flow.md -- \
  xcodebuild test -scheme App -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:AppUITests/CartTests
```

Everything after `--` is your command. The app needs the Snag SDK, and Snag must be open on this Mac.

| Exit code | Meaning |
|---|---|
| `0` | The command and the check passed |
| `1` | Nothing could be checked, for example because the app sent no requests |
| `2` | A flag is wrong, or the command could not be started |
| `3` | Snag is not reachable |
| `4` | The command passed, but the check failed |
| any other | The command failed with this code. Its traffic is still checked |

A command that fails keeps its own code, which can also be one of these. `--json` has it as `run.exitCode`.

- Before it starts the command, `run` stops when Snag is closed, the baseline or spec is missing, or the app is on several devices and `--device` does not name one.
- Everything the app sends while your command runs counts, also before your test opens the app. Close the app first, or use `--url` to check only your own API.
- Analytics events are missing when your test starts the app with analytics turned off. Leave out `--expect-event` there.
- Some requests and events come late. `run` waits up to 10 seconds for them, and ends sooner once the check passes and nothing new arrives. If your analytics sends events in batches, pass a longer time, such as `--settle 40`.
- `--report` writes the result as Markdown for a pull request or a ticket. It names your command without its arguments, because they can hold a password.
- With `--json`, standard output holds only the result, and the output of your command goes to standard error.
- Snag keeps the last 2,000 requests of an app. Check a long test suite in parts.

## Use it from an AI agent (MCP)

`snag-query mcp` is an MCP server over stdio with the tools `snag_status`, `snag_devices`, `snag_requests`, `snag_request`, `snag_compare`, `snag_compare_runs`, `snag_compare_events`, `snag_flow_check`, `snag_flow_baseline`, `snag_logs`, `snag_wait`, `snag_resend`, `snag_mocks`, `snag_mock_add`, `snag_mock_set`, `snag_mock_remove`, `snag_check`, `snag_events`, `snag_api_changes`, `snag_spec_check`, `snag_simulations`, `snag_bad_day`, `snag_session_save`, `snag_replay`, `snag_session_remove`, `snag_spec_draft`, `snag_flow_test`, `snag_break_start`, `snag_break_status`, `snag_break_skip`, `snag_break_mark`, `snag_break_stop`, `snag_story_start`, `snag_story_status`, `snag_story_stop` and `snag_story_save`. They take the same arguments as the CLI flags (`maxBodyBytes` for `--max-body`, `reveal` for `--reveal`, and `statusCode`, `delayMs` and `headers` for a mock's `--status`, `--delay` and `--header`, and `timeoutSeconds` for `--timeout`), so an agent sees secrets masked unless it asks for them. **Settings → Connect an AI tool** in Snag copies the command for Claude Code or Codex, or the JSON for other tools. For Claude Code it is:

```bash
claude mcp add --scope user snag -- /Applications/Snag.app/Contents/Resources/snag-query mcp
```

### What the commands can change

Only `mock`, `bad-day`, `session`, `break`, `story` and `resend` do more than read: `story` takes pictures of the app's screen, the first four decide what an app receives, and `resend` sends a real request. None of them alters captured traffic. Queries go over the Unix socket `~/Library/Application Support/Snag/query.sock`, which has mode `0600`, so only your user account can connect. When two copies of Snag run, the first keeps the socket, because it also holds the device ports. `SNAG_QUERY_SOCKET` points the CLI at another socket.

## Record responses to files

The **Capture** menu records every completed response to a folder as `NNNN-<slug>.json` (the exact bytes the server sent) plus a `.meta.json` sidecar. `scripts/snag-capture` drives the same recording without the menu, so a script or an agent can run it:

```bash
scripts/snag-capture devices                       # devices and apps Snag has seen
scripts/snag-capture start --folder ~/captures/pdp \
  --host api-staging.example.com --device <simulator UDID> --bundle com.example.app
scripts/snag-capture status                        # or: status --json
scripts/snag-capture stop
```

- `start` creates the folder, refuses one that already holds files unless `--append` (which continues the numbering), and keeps only the given host, device and bundle id. With no filter it records everything. The folder must be an absolute path.
- `--device` matches a device name or id exactly, so `iPhone 16 Pro` never picks up `iPhone 16 Pro Max`. On a simulator the id is its UDID.
- A scripted recording leaves the menu's saved folder, host filter and device setting untouched, and shows `REC` on the dock icon while it runs.
- Every command takes `--json` and prints the raw status file (`devices --json` prints the device list), so a script never has to parse the human summary. Exit codes: `0` ok, `1` the app refused the command, `2` usage error, `3` the app did not answer in time.
- Commands reach the app through the `snag://capture/{start,stop,status}` URL scheme, and the app answers in `~/Library/Application Support/Snag/capture-status.json`. Set `SNAG_APP` to target a specific build (default `/Applications/Snag.app`); a running Snag older than this feature ignores the commands, and the CLI reports a timeout.

A URL scheme is open to anything on the machine, a web page included, so Snag writes a token to `~/Library/Application Support/Snag/capture-token` (mode `0600`) on first launch and refuses any command that does not carry it. The CLI reads the file for you; only a caller that can read it can start a recording. The token is passed on the `open(1)` command line, so it appears briefly in the process list.
