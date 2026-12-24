# Snag

<p align="center">
  <img src="assets/header.png" width="128" alt="Snag App Icon">
</p>

<p align="center">
    <a href="https://swift.org/package-manager/" alt="Swift Package Manager">
        <img src="https://img.shields.io/badge/SPM-compatible-4BC51D.svg?style=flat" />
    </a>
    <a href="https://central.sonatype.com/artifact/io.github.thanhcuong1990/snag" alt="Maven Central">
        <img src="https://img.shields.io/maven-central/v/io.github.thanhcuong1990/snag.svg" />
    </a>
    <a href="https://github.com/thanhcuong1990/Snag/releases" alt="Version">
        <img src="https://img.shields.io/github/release/thanhcuong1990/Snag.svg" />
    </a>
</p>

**Snag** is a native network debugger for iOS and Android. No proxies, no certificates, and zero configuration required. It uses **Bonjour** for automatic discovery, allowing you to monitor network traffic in real-time on a desktop viewer over your local network.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/hero-dark.webp">
    <img src="assets/hero-light.webp" width="900" alt="Snag showing the requests of an iPhone app and the JSON body of one of them">
  </picture>
</p>

## Quick start

1. **Mac:** download `Snag.zip` from the [latest release](https://github.com/thanhcuong1990/Snag/releases/latest) and [open it once](#download-from-github-releases-recommended).
2. **App:** add the SDK to your debug build.
   - iOS: the Swift package `https://github.com/thanhcuong1990/Snag.git`. A real iPhone also needs two [`Info.plist` keys](#local-network-permissions-required-on-real-devices).
   - Android: `debugImplementation 'io.github.thanhcuong1990:snag:2.6.1'`
3. Run the app on the same network as your Mac. It appears in the sidebar.

More for [iOS](#-ios-integration), [Android](#-android-integration), [React Native](#️-react-native-integration) and [AI agents](#use-it-from-an-ai-agent-mcp).

## See it in action

<p align="center">
  <img src="assets/demo.gif" width="900" alt="Requests arrive, one is opened, its response is mocked, the flow is checked, and Break My App finds two responses that crash the app">
</p>

## What it does

<table>
  <tr>
    <td width="50%" valign="top">
      <a href="assets/overview.webp"><img src="assets/overview.webp" alt="Request overview in Snag"></a><br>
      <b>Request overview</b><br>
      How long a call took, next to the last calls to the same endpoint.
    </td>
    <td width="50%" valign="top">
      <a href="assets/composer.webp"><img src="assets/composer.webp" alt="Edit and resend in Snag"></a><br>
      <b>Edit and resend</b><br>
      Change a captured request, send it and read the answer in one window.
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <a href="assets/mocks.webp"><img src="assets/mocks.webp" alt="Mock responses in Snag"></a><br>
      <b>Mock responses</b><br>
      Return any status, body or delay, to see empty and error states without the backend.
    </td>
    <td width="50%" valign="top">
      <a href="assets/bad-day.webp"><img src="assets/bad-day.webp" alt="Bad Day in Snag"></a><br>
      <b>Bad Day</b><br>
      Give one app a slow network, lost connections or server errors.
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <a href="assets/flow-check.webp"><img src="assets/flow-check.webp" alt="Flow Check in Snag"></a><br>
      <b>Flow Check</b><br>
      Use a feature, then see in one list what failed, changed or was sent twice.
    </td>
    <td width="50%" valign="top">
      <a href="assets/break-my-app.webp"><img src="assets/break-my-app.webp" alt="Break My App in Snag"></a><br>
      <b>Break My App</b><br>
      Change one response field at a time and see which change crashes the app.
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <a href="assets/flow-story.webp"><img src="assets/flow-story.webp" alt="Flow Story in Snag"></a><br>
      <b>Flow Story</b><br>
      Record the screens of a flow beside the requests and events they sent, as one web page.
    </td>
    <td width="50%" valign="top">
      <a href="assets/compare-runs.webp"><img src="assets/compare-runs.webp" alt="Compare two runs in Snag"></a><br>
      <b>Compare two runs</b><br>
      Do the same steps in two apps or versions and see what they call differently.
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <a href="assets/traffic-check.webp"><img src="assets/traffic-check.webp" alt="Traffic Check in Snag"></a><br>
      <b>Traffic Check</b><br>
      Find calls that fail, repeat, run once per item or are slow.
    </td>
    <td width="50%" valign="top">
      <a href="assets/api-spec.webp"><img src="assets/api-spec.webp" alt="API Spec in Snag"></a><br>
      <b>API Spec</b><br>
      Check responses against your OpenAPI file, or draft one from the traffic.
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <a href="assets/analytics.webp"><img src="assets/analytics.webp" alt="Analytics in Snag"></a><br>
      <b>Analytics</b><br>
      Read the events your app sends, and spot the ones sent twice or lost.
    </td>
    <td width="50%" valign="top">
      <a href="assets/logs.webp"><img src="assets/logs.webp" alt="Logs in Snag"></a><br>
      <b>Logs</b><br>
      Filter the app's logs by level or tag, with tokens hidden.
    </td>
  </tr>
</table>

Every feature is described in [Features](#features). The app in the pictures is made up.

## 🖥️ Desktop Viewer (Mac)

Minimum supported macOS: **macOS 14.0+**.

### Download from GitHub Releases (Recommended)

1. Download `Snag.zip` from the [latest release](https://github.com/thanhcuong1990/Snag/releases/latest).
2. Unzip it and drag `Snag.app` to your Applications folder.
3. **Important**: Since the app is not notarized, macOS will block it by default. Run the following command to remove the quarantine attribute:

```bash
sudo xattr -rd com.apple.quarantine "/Applications/Snag.app/"
```

4. Launch Snag from your Applications folder.

### Build from Source

1. Clone the repository.
2. Open `mac/Snag.xcodeproj` in Xcode.
3. Build and Run.

### Features

- **Live capture** — packets stream into the viewer in real time as your device makes requests; sidebar groups by device and project.
- **Sidebar at a glance** — see which apps are connected, how many requests each device made, and how many failed since you last looked. Fold apps, clear or remove devices from the right-click menu, and move with the arrow keys (⌥⌘1 focuses the sidebar).
- **Request list** — each row names the endpoint or file first, with its host and number of query parameters below. Failed requests are tinted, and a timing bar shows which requests ran at the same time.
- **Search & filter** — search matches the URL, method, status, header names and values, and text bodies up to 1 MB, ignoring case. `url:` limits a search to the URL; the host menu picks one server. **Errors**, **API** and **Media** filter the list and show how many requests match. To find one status, search for its code.
- **Packet detail** — an overview, the request (body, headers, query, cURL) and the response (body, headers) in one row of tabs, with body preview for JSON, text, images and hex. Show the details below the list or to its right (⌥⌘2).
- **Logs** — filter by level or tag, search, and click a long message to read all of it.
- **Composer (Snag's request runner)** — multi-tab editor for crafting and re-running HTTP requests, with key/value editors for params, headers, body (text / JSON / multipart), and an inline response pane. A request you resend unchanged stays out of your drafts.
- **Saved Requests** — pin frequently used drafts to the sidebar; tabs persist across launches.
- **Import** — paste or open a file containing **cURL** (single or batch), **HAR 1.2**, **Postman Collection v2.1**, or **raw HTTP/1.1** wire format. Snag auto-detects the format.
- **Export** — bulk-export selected drafts as **HAR** or **Postman Collection**, or copy a single draft as a code snippet in **cURL**, **HTTPie**, **raw HTTP**, **Python requests**, **JS fetch**, **JS axios**, **Node http**, or **PowerShell**.
- **Query from the command line** — `scripts/snag-query` lists devices, requests and logs, prints one request in full, compares two runs of a flow, waits for the next matching request, resends one and adds mock responses, so a script or an AI agent can work with captured traffic without the UI. `snag-query mcp` serves the same commands as MCP tools, and **Settings → Connect an AI tool** copies the setup for yours.
- **Copy for AI** — copy a request as Markdown (status, timing, headers, pretty-printed body) ready to paste into a chat, with secrets masked.
- **Secrets hidden by default** — tokens, passwords, cookies, API keys, session IDs and device IDs show as `Bearer ••••••••a1b2` in URLs, headers, the cURL tab and JSON or form bodies up to 2 MB. **Show Secrets** (⇧⌘E) reveals them until Snag quits; the eye next to a header or query value reveals that one value, and its **Copy Value** menu copies it as captured. Resend and Edit & Resend always use the captured values. Logs are free text, so Snag masks the forms it recognizes there: `name=value` and `name: value` pairs, cookies, URL passwords, Bearer and Basic credentials, and JWTs. Add your own names under **Settings** (⌘,).
- **Compare two requests** — right-click one and choose **Select for Compare**, then right-click another and choose **Compare with…**, or ⌘-click a second row to compare it with the selected one. A window lists what differs in the URL, query, headers and bodies; JSON values show their path, such as `$.items[2].price`. A changed token is reported even while its value is hidden.
- **Compare two runs** — **Capture → Compare Runs…**, or right-click a device. Do the same steps in two apps, such as the old and the new version, or twice in one app, and see which endpoints only one run called, which were called more often, and what differs in the query, headers and request bodies. A difference that many requests share, such as a missing header, is listed once. Times, tokens, random IDs and headers the system writes are left out and counted; **Changing Values** shows them. A run ends after a minute without requests, and **New Run** starts one now. Response bodies are not part of it: **Compare** on a row opens both requests in full. **Analytics** compares the events of the two runs instead: the ones only one run sent, and properties that are missing, have another value, or are text in one run and a number in the other.
- **Insights** — the stethoscope in the toolbar opens a window with five tabs for one app. **Copy for AI** copies any of them as Markdown.
  - **Flow Check** says whether one run went well. Press **New Run**, use a feature, and see whether requests failed, responses broke the API spec or changed, and analytics events were delivered once. What Snag could not check is marked, not passed.
    **Save as Test** writes the run as a Swift (`URLProtocol`, XCTest) or Kotlin (OkHttp interceptor, JUnit) test that answers the app's client from the recorded responses, with secrets hidden. It takes the first 200 calls.
  - **Traffic Check** lists calls worth fixing: requests that fail, are sent twice, run once per item, run one after another, are slow or large, or send secrets in a URL or without encryption.
  - **API Changes** lists responses that no longer fit what an endpoint returned before: a field that changed type, turned null, went missing or is new. The toolbar shows how many arrived since you last looked. Snag learns each endpoint from the JSON responses it receives and keeps field names and types, not values, in `~/Library/Application Support/Snag/API`. **Watch for API Changes** turns it off.
  - **API Spec** compares responses with your server's OpenAPI 3 spec and lists wrong types, nulls and missing fields the spec does not allow, values it does not list, and endpoints and statuses it does not have, each with the schema to look at. Fields the spec does not have are counted, and listed with **Show Extra Fields**. Choose one YAML or JSON file with everything in it; Snag reads it again when it changes. Only servers named in the spec and local ones are checked. Formats, patterns, lengths and what the app sends are not.
    Without a spec, **Draft Spec…** writes an OpenAPI 3 file from the captured JSON; with one, **Draft Missing Endpoints…** writes only what it lacks. It is a draft: it knows only the responses Snag saw, says nothing about authentication, and calls a field required after five responses that all had it.
  - **Analytics** lists the events inside captured requests, with their properties, and marks events that were sent twice or not delivered. Events that an SDK sends in a binary format, such as Firebase, cannot be read.
- **Test conditions** — the cloud in the toolbar makes one app on one device meet a bad network or an old session. Requests it touched are marked **SLOWED**, **BAD DAY** or **REPLAY**, and it ends when you turn it off or Snag quits.
  - **Bad Day** delays requests, loses connections or answers with error codes, for all requests or the URLs you choose.
  - **Replay** saves the captured responses of a flow and answers the app from them, in the same order, without the server. Requests that are not in the session fail, or go to the server if you allow it. Sessions are stored as captured, tokens included, in `~/Library/Application Support/Snag/Sessions`, which only your user account can read and backups skip.
  - Both need Snag SDK 2.5.0 or later and reach the same clients as mocks. They start once the app has connected to Snag, so the first requests after a launch can miss them. Requests to `localhost` are left alone.
- **Break My App** — right-click a request with a JSON response and choose **Break My App…**. Each time the app asks for that response again, Snag changes one field of the real one (null, missing, empty or another type) and watches whether the app keeps running. The list shows which changes ended the app. A screen that only looks wrong is yours to mark. It answers the app as a mock does, so it needs Snag SDK 2.6.1 or later and does not change anything on the server.
- **Flow Story** — **Capture → Flow Story…** records what is on the app's screen, once a second, beside the requests and analytics events it sends, and saves it as one web page to share. Tokens are hidden in requests, but **pictures show everything that was on the screen**. The app takes pictures only while you record, and it can refuse. Needs Snag SDK 2.6.1 or later, and Android 10 or later. Screens marked `FLAG_SECURE` are left out, and dialogs appear from Android 14.
- **Keep traffic after quit** — off by default. **Capture → Keep Traffic After Quit** stores captured requests on your Mac, so they and their `snag://` links are still there after a restart. They are stored as captured, tokens included, in `~/Library/Application Support/Snag/History`, which only your user account can read and backups skip. Snag deletes them after 1, 7 or 30 days, and keeps at most 2,000 requests per app and 200 MB. Clearing an app's requests also deletes its stored ones, **Capture → Clear All Traffic…** deletes everything, and turning the setting off deletes the file. Logs are not stored.
- **Mock responses** — right-click a request and choose **Mock Response…** to return a status, body or delay of your choice, so you can test error, empty and slow states without the backend. The app gets it on its next request, and the request is marked **MOCK** in the list. A mock applies to one app on one device. The masks button in the toolbar shows how many are on, and **Capture → Mocks…** lists them. Mocks stop when Snag quits or disconnects, and start turned off the next time. They need Snag SDK 2.3.0 or later and work with `URLSession` (default, ephemeral and shared sessions) and OkHttp clients that have the Snag interceptor. Snag stores them, bodies included, in `~/Library/Application Support/Snag/Mocks`, which only your user account can read and backups skip.
- **Request links** — `snag://request/<id>` opens a captured request in Snag. Copy one from a request's menu; `snag-query` prints one for every request.
- **Request overview** — shows how long a request took and what it sent and received, next to the app's last 20 calls to the same endpoint. It says when a request was much slower than usual or when the endpoint last worked, and opens **Compare** with that call. Numeric and UUID path parts are ignored, so `/items/1` and `/items/2` count as one endpoint. GraphQL requests have no history, because every operation shares one URL. It also shows the ID the server logs the request under, from `X-Request-Id`, `X-Correlation-Id` or `traceparent`. Enter your log search as **Settings → Server log address**, such as `https://logs.example.com/search?q={id}`, and a button beside the ID opens it. **Sent By** names the functions in the app that sent the request, with file and line on Android. It needs Snag SDK 2.6.1 or later. Release builds that strip symbols or shorten names show less.
- **Failed requests** — a request that got no response shows as **Failed** with the reason, such as “Host not found” or “Could not connect to the server”. A response that broke off keeps its status and shows the reason above its headers. The reason also appears in **Copy for AI**, **Compare**, search and `snag-query`. Needs Snag SDK 2.4.0 or later in the app.
- **Timeouts** — a request with no response 60 seconds after it started shows as **Timeout**, so a paused app or a lost request doesn't look like a slow one.
- **Settings** — appearance, language, where details appear, which devices to show, extra secret names, and how AI tools connect (⌘,).
- **Auto-update** — Sparkle-based silent updates from the project's AppCast feed.

### Fixture capture from the command line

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

### Query captured traffic from the command line

`scripts/snag-query` reads what the running Snag has captured. The app includes a copy at `Snag.app/Contents/Resources/snag-query`. It needs Python 3 (`python3`), which macOS installs with the Command Line Tools.

```bash
scripts/snag-query status                                  # is Snag up, and how much has it seen
scripts/snag-query devices                                 # devices, and the apps on each
scripts/snag-query requests --bundle com.example.app --status 4xx,5xx --since 10m
scripts/snag-query requests --url /api/cart --method POST --search sku-123 --limit 20
scripts/snag-query request <id> --max-body 4096            # headers, bodies and a cURL command
scripts/snag-query request <id> --reveal                   # with tokens, passwords and cookies as captured
scripts/snag-query compare <id> <other id>                 # what differs between two requests
scripts/snag-query compare-runs --bundle-a com.example.old --bundle-b com.example.new --since-a 10m --since-b 5m
scripts/snag-query compare-events --bundle-a com.example.old --bundle-b com.example.new   # analytics of two runs
scripts/snag-query flow-check --bundle com.example.app --since 2m --expect-event "Add to Cart" --expect-url /cart/items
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

- Lists return the last `--limit` matches (default 50 requests, 100 logs, at most 2,000), oldest first, ordered by when the device started each request.
- `--status` takes codes (`404`), classes (`4xx`), `pending` and `timeout` (no response 60 seconds after the request started), comma-separated. `--since` takes an age (`90s`, `5m`, `2h`, `1d`) or an ISO 8601 time. `--url` and `--search` ignore case; `--search` also looks at the method, status, headers and text bodies up to 1 MB. Replies mask secrets as the window does, including your own secret names; `--reveal` returns them as captured.
- `--device` matches a device id, or a device name exactly. `--bundle` matches the app that sent each request, which stays correct when two apps share a simulator.
- `request` prints a body as text when it is UTF-8 and as base64 otherwise, cut at `--max-body` bytes (default 64 KB), and a `snag://request/<id>` link that opens the request in Snag.
- `wait` takes the filters of `requests` and returns the app's next match that has its response, in full. It gives up after `--timeout` seconds (default 30, at most 120) with exit code 1. Start it before the action in the app, or pass `--since 10s` to count requests that already arrived.
- `compare-runs` compares the requests of two apps, or of one app at two times (`--since-a`, `--until-a`, `--since-b`, `--until-b`), and prints what **Compare Runs** shows. Times count from when Snag received a request. `--url` narrows it to some requests, `--all-types` adds media, scripts and fonts, and `--show-ignored` adds values that change on every run.
- `compare-events` compares the analytics events of two runs and takes the same flags, without `--all-types` and `--limit`. On Android, Snag sees only the events sent through an `OkHttpClient` that has the Snag interceptor, so add it to the analytics client too. When only one run has events, the result says so.
- `flow-check` prints what **Flow Check** shows. `--expect-event` takes an event's exact name and `--expect-url` part of a URL; repeat them for more. It exits with `4` when a check fails, so a script can stop on it.
- `resend` sends a captured request from your Mac with its captured tokens, prints the result, and lists it in Snag marked **RESENT**. `--method`, `--url`, `--header` and `--body` replace parts of it; an empty header value or body removes it. It is a real request that can change data, so it is off until you turn on **Settings → Let AI tools and scripts resend requests**. It goes only to the server the request was captured from, and does not follow redirects.
- `logs` works with the Logs tab closed: each query makes connected apps send their logs for the next 30 minutes. Logs from before the first query are missing, and the reply says so in a `note`. **Settings → Collect logs while the Logs tab is closed** keeps them coming all the time.
- Every command takes `--json` and prints the app's reply as is: `{"ok": true, "result": …}`, with an optional `note`, or `{"ok": false, "error": {"code", "message"}}`. Exit codes: `0` ok, `1` the app refused the query, `2` usage error, `3` Snag is not reachable, `4` the flow check failed.

#### Use it from an AI agent (MCP)

`snag-query mcp` is an MCP server over stdio with the tools `snag_status`, `snag_devices`, `snag_requests`, `snag_request`, `snag_compare`, `snag_compare_runs`, `snag_compare_events`, `snag_flow_check`, `snag_logs`, `snag_wait`, `snag_resend`, `snag_mocks`, `snag_mock_add`, `snag_mock_set`, `snag_mock_remove`, `snag_check`, `snag_events`, `snag_api_changes`, `snag_spec_check`, `snag_simulations`, `snag_bad_day`, `snag_session_save`, `snag_replay`, `snag_session_remove`, `snag_spec_draft`, `snag_flow_test`, `snag_break_start`, `snag_break_status`, `snag_break_skip`, `snag_break_mark`, `snag_break_stop`, `snag_story_start`, `snag_story_status`, `snag_story_stop` and `snag_story_save`. They take the same arguments as the CLI flags (`maxBodyBytes` for `--max-body`, `reveal` for `--reveal`, and `statusCode`, `delayMs` and `headers` for a mock's `--status`, `--delay` and `--header`, and `timeoutSeconds` for `--timeout`), so an agent sees secrets masked unless it asks for them. **Settings → Connect an AI tool** in Snag copies the command for Claude Code or Codex, or the JSON for other tools. For Claude Code it is:

```bash
claude mcp add --scope user snag -- /Applications/Snag.app/Contents/Resources/snag-query mcp
```

Only `mock`, `bad-day`, `session`, `break`, `story` and `resend` do more than read: `story` takes pictures of the app's screen, the first four decide what an app receives, and `resend` sends a real request. None of them alters captured traffic. Queries go over the Unix socket `~/Library/Application Support/Snag/query.sock`, which has mode `0600`, so only your user account can connect. When two copies of Snag run, the first keeps the socket, because it also holds the device ports. `SNAG_QUERY_SOCKET` points the CLI at another socket.

### Release a version

1. Write the notes in `release-notes/v<version>.md`.
2. Set the version in `android/snag/build.gradle.kts`, `android/publishing.md` and this README, then commit.
3. Push the commit and a `v<version>` tag.

GitHub Actions checks that the notes exist and runs every test. Only then does it publish the Mac app, the update feed and the Android library. Maven Central versions are permanent: a mistake needs a new version.

`Snag.dSYM.zip` on the release holds the symbols for reading crash reports.

### Build DMG + upload to GitHub Releases (local)

Prerequisites:

- `gh` installed and authenticated (`gh auth login`)
- Xcode command line tools installed

Commands:

```bash
chmod +x scripts/release_macos_dmg.sh
./scripts/release_macos_dmg.sh
```

This builds `Snag.app` (Release, signing disabled), creates `dist/Snag_<version>.dmg`, then uploads it to the GitHub Release tag `v<version>` (derived from `mac/Snag/App/Info.plist`).

---

## 📱 iOS Integration

### Installation

#### Swift Package Manager (Recommended)

Add the package URL to your project:
`https://github.com/thanhcuong1990/Snag.git`

Minimum supported iOS version: **iOS 17.0+** (macOS 14.0+ when the package is built for macOS)

### Usage

Snag is **zero-config** on iOS. Just add the dependency and it will automatically initialize itself in **Debug** builds.

> [!IMPORTANT]
> Snag uses an Objective-C loader to start automatically. This ensures it **only runs in DEBUG builds**, keeping your production app clean.

### Enable via Info.plist (e.g. for Staging)

By default, Snag only runs in DEBUG builds. To force-enable it (e.g. for Staging), add `SnagEnabled` (Boolean) to your `Info.plist`:

```xml
<key>SnagEnabled</key>
<true/>
```

### Enable via Launch Argument (Xcode Scheme)

You can force-enable Snag using launch arguments:

1.  In Xcode, go to **Product** > **Scheme** > **Edit Scheme...**
2.  Select **Run** from the left sidebar.
3.  Go to the **Arguments** tab.
4.  Under **Arguments Passed On Launch**, click **+** and add:
    - `-SnagEnabled` (to force-enable Snag)

### Configure via Info.plist

You can also configure Snag via your `Info.plist`:

```xml
<!-- Force enable Snag (e.g. for Staging) -->
<key>SnagEnabled</key>
<true/>
```

### Manual Initialization (Optional)

If you need to start Snag manually (e.g. for specific configurations):

```swift
import Snag

Snag.start()
```

### Local Network permissions (required on real devices)

Add the following to your app's `Info.plist` to allow Bonjour discovery on a real device:

```xml
<key>NSLocalNetworkUsageDescription</key>
<string>This app uses the local network to discover nearby devices using Bonjour.</string>
<key>NSBonjourServices</key>
<array>
    <string>_Snag._tcp</string>
</array>
```

### Configuration (Optional)

```swift
let config = SnagConfiguration()
config.project?.name = "My App"
config.device?.name = "Developer iPhone"

// Security Configuration
config.isSecurityEnabled = true

Snag.start(configuration: config)
```

### Mock responses

Snag for Mac can answer this app's requests with mock responses, and slow, fail or replay them. To refuse all of it, set `SnagMocksEnabled` to `false` in `Info.plist`, or `config.allowsMocks = false` before a manual start.

### Screenshots

While you record a Flow Story, Snag for Mac asks the app for pictures of its own windows. To refuse, set `SnagScreenshotsEnabled` to `false` in `Info.plist`, or `config.allowsScreenshots = false` before a manual start.

### Logging

Snag automatically captures logs from your application and displays them in the desktop viewer.

- **Automatic Capture**: Intercepts `print`, `NSLog`, and `OSLog` messages.
- **Manual Logging**: Send custom logs using `Snag.log("message")`.

To disable automatic log capture:

```swift
let config = SnagConfiguration()
config.enableLogs = false
Snag.start(configuration: config)
```

---

## 🤖 Android Integration

### Installation

Minimum supported Android: **API 24 (Android 7.0)**.

```groovy
// Use debugImplementation to automatically exclude Snag from release builds
debugImplementation 'io.github.thanhcuong1990:snag:2.6.1'
```

> [!TIP]
> Using `debugImplementation` is the recommended way to ensure Snag is not included in your production APK.

For detailed instructions on how to publish this package yourself, see [android/publishing.md](android/publishing.md).

### Usage

Snag is **zero-config** on Android. Just add the dependency and it will automatically:

1. Initialize itself on app startup.
2. Intercept and debug **OkHttp** requests (including those from **React Native**).
3. Capture **Logcat** logs.

> [!IMPORTANT]
> Snag only initializes itself if it detects that the app is debuggable or running in an emulator.

> [!NOTE]
> On Android 17+, apps need local network access to reach the viewer. Snag declares
> `ACCESS_LOCAL_NETWORK` and asks for it once when the first activity resumes; it connects within a
> few seconds of the user allowing it.

### Custom OkHttp Client

If you use a custom `OkHttpClient` (or want to use it with Retrofit/Apollo), you can manually add the Snag interceptor:

```kotlin
val builder = OkHttpClient.Builder()
Snag.addInterceptor(builder) // Safe to call multiple times
```

Use this instead of `builder.addInterceptor(SnagInterceptor.getInstance())`, so Snag can also show which function of your app sent each request. If you set your own `eventListenerFactory`, set it before this call.

### Enable/Configure via Manifest (e.g. for Staging)

By default, Snag only runs in debug builds or simulators, and security is enabled. To force-enable it or disable transport security, add this to your `AndroidManifest.xml`:

```xml
<!-- Force enable Snag -->
<meta-data
    android:name="com.snag.ENABLED"
    android:value="true" />

<!-- Disable Smart Security -->
<meta-data
    android:name="com.snag.SECURITY_ENABLED"
    android:value="false" />
```

Snag for Mac can answer this app's requests with mock responses, and slow, fail or replay them. To refuse all of it:

```xml
<meta-data
    android:name="com.snag.MOCKS_ENABLED"
    android:value="false" />
```

While you record a Flow Story, Snag for Mac asks the app for pictures of its own windows. To refuse:

```xml
<meta-data
    android:name="com.snag.SCREENSHOTS_ENABLED"
    android:value="false" />
```

### Manual Initialization (Optional)

If you want to customize other configuration options:

```kotlin
import com.snag.Snag
import com.snag.core.SnagConfiguration

val config = SnagConfiguration(
    projectName = "Custom Project Name",
    enableLogs = true,
    isSecurityEnabled = true
)
Snag.start(context, config)
```

### Logging

Snag automatically captures `Logcat` output and displays it in the desktop viewer.

- **Automatic Capture**: Intercepts standard Android logs (`Log.v`, `Log.d`, etc.).
- **Manual Logging**: Send custom logs using `Snag.log("message")`.

To disable automatic log capture:

```kotlin
// In your initialization logic
val config = SnagConfiguration.getDefault(context).copy(enableLogs = false)
Snag.start(context, config)
```

---

## ⚛️ React Native Integration

Snag provides a **truly zero-config** experience for React Native.

### 1. Zero-Config (Recommended)

Just add the native Snag library to your `ios` and `android` projects as described above. Snag will automatically:

- Intercept `console.log`, `console.warn`, and `console.error`.
- Capture all network requests (`fetch`, `XMLHttpRequest`).
- **No JavaScript changes or imports required.**

### 2. Manual Logging & Object Inspection

If you want to log complex objects or use custom tags from JavaScript, you can use the `react-native-snag` wrapper.

#### Installation

```bash
npm install react-native-snag
```

#### Usage

```javascript
import Snag from "react-native-snag";

// Manual logging with tags
Snag.log("User logged in", "info", "Auth");

// Note: console.log is already handled by the native hooks.
// Use Snag.log when you need more control.
```

---

## 🔄 How devices connect

Snag uses a secure connection flow to ensure your network traffic remains private. It balances high security with a "zero-config" developer experience:

### Smart Security (TLS)

Traffic is protected by **TLS** (Transport Layer Security). After TLS is established, clients send packets in clear JSON over the encrypted transport channel.

- **No PIN pairing flow**: Clients no longer require interactive PIN verification.
- **Security boundary**: Data remains protected in transit by TLS, which prevents other apps on the network from reading captured payloads.
- **Zero-config flow**: Clients connect, exchange `hello`/`auth_success`, and start streaming data.

```mermaid
sequenceDiagram
    participant Client as iOS/Android Client
    participant Server as Mac App (Snag)

    Client->>Server: Connect (TLS)
    Client->>Server: Hello (Device ID)
    Server-->>Client: Auth Success (Mode: Cleartext)
    loop Secure Data Stream
        Client->>Server: Send Data (Cleartext over TLS)
    end
```

When a new device connects over your local network, it appears in the sidebar and starts streaming after TLS + handshake (`hello`/`auth_success`).

### 🛡️ Security Verification

You can verify that traffic is encrypted using **Wireshark**:

1.  Capture traffic on your local network interface.
2.  Filter by port: `tcp.port == 43435`.
3.  You will see the **TLS handshake**, then only encrypted application data.

---

## 🤝 Contributing

Contributions are welcome! Here's how you can help:

1. **Fork** the repository
2. **Create** a feature branch (`git checkout -b feature/amazing-feature`)
3. **Commit** your changes (`git commit -m 'Add some amazing feature'`)
4. **Push** to the branch (`git push origin feature/amazing-feature`)
5. **Open** a Pull Request

### Guidelines

- Please ensure your code follows the existing code style
- Write clear, descriptive commit messages
- Update documentation as needed
- Add tests if applicable
- Make sure all existing tests pass

### Measure what the SDK costs an app

After a change to the iOS or Android SDK, check its CPU and memory with the example apps on a booted simulator or a running emulator:

```bash
scripts/sdk-benchmark ios
scripts/sdk-benchmark android --modes off,closed --size 900000 --requests 250 --rate 10
```

It runs the same requests without the SDK (`off`), with the SDK while the Snag app is closed (`closed`) and while it is running (`open`), then prints the numbers side by side. The example app is built with the SDK in this repository. Large bodies with Snag closed are the hardest case for memory. On iOS, quit Snag before measuring `closed`.

### Reporting Issues

Found a bug or have a feature request? Please open an [issue](https://github.com/thanhcuong1990/Snag/issues) with a clear description.

---

## License

MIT
