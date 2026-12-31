[← Snag](../README.md)

# Features

The app in the pictures is made up.

- [Browse traffic](#browse-traffic): [Live capture](#live-capture), [Sidebar at a glance](#sidebar-at-a-glance), [Request list](#request-list), [Search & filter](#search--filter), [Packet detail](#packet-detail), [Request overview](#request-overview), [Request timing](#request-timing), [Failed requests](#failed-requests), [Timeouts](#timeouts), [Logs](#logs), [Request links](#request-links)
- [Send and share requests](#send-and-share-requests): [Composer](#composer-snags-request-runner), [Saved Requests](#saved-requests), [Import](#import), [Export](#export), [Copy for AI](#copy-for-ai)
- [Find problems](#find-problems): [Insights](#insights), [Flow baselines](#flow-baselines), [Compare two requests](#compare-two-requests), [Compare two runs](#compare-two-runs)
- [Test difficult cases](#test-difficult-cases): [Mock responses](#mock-responses), [Test conditions](#test-conditions), [Break My App](#break-my-app), [Flow Story](#flow-story)
- [Privacy and storage](#privacy-and-storage): [Secrets hidden by default](#secrets-hidden-by-default), [Keep traffic after quit](#keep-traffic-after-quit)
- [App](#app): [Query from the command line](#query-from-the-command-line), [Settings](#settings), [Auto-update](#auto-update)

## Browse traffic

### Live capture

Packets stream into the viewer in real time as your device makes requests; sidebar groups by device and project.

### Sidebar at a glance

See which apps are connected, how many requests each device made, and how many failed since you last looked. Fold apps, clear or remove devices from the right-click menu, and move with the arrow keys (⌥⌘1 focuses the sidebar).

### Request list

Each row names the endpoint or file first, with its host and number of query parameters below. Failed requests are tinted, and a timing bar shows which requests ran at the same time. The requests of one video or song, its playlists and pieces, share one row with their count and total size; click it to see them. Snag keeps the last 2,000 requests of an app and another 1,000 for images, video and audio, so a playing video does not push out API requests.

### Search & filter

Search matches the URL, method, status, header names and values, and text bodies up to 1 MB, ignoring case. `url:` limits a search to the URL; the host menu picks one server. **Errors**, **API** and **Media** filter the list and show how many requests match. To find one status, search for its code.

### Packet detail

An overview, the request (body, headers, query, cURL) and the response (body, headers) in one row of tabs, with body preview for JSON, text, images and hex. Show the details below the list or to its right (⌥⌘2).

### Request overview

<img src="../assets/overview.webp" width="760" alt="Request overview in Snag">

Shows how long a request took and what it sent and received, next to the app's last 20 calls to the same endpoint. It says when a request was much slower than usual and what took the extra time, such as “the server took 600 ms longer to answer” or “opening a new connection took 230 ms”. It also says when the endpoint last worked, and opens **Compare** with that call. The reason needs request timing and is left out when no single part explains at least half of the extra time. Numeric and UUID path parts are ignored, so `/items/1` and `/items/2` count as one endpoint. GraphQL requests have no history, because every operation shares one URL. It also shows the ID the server logs the request under, from `X-Request-Id`, `X-Correlation-Id` or `traceparent`. Enter your log search as **Settings → Server log address**, such as `https://logs.example.com/search?q={id}`, and a button beside the ID opens it. **Sent By** names the functions in the app that sent the request, with file and line on Android. It needs Snag SDK 2.6.1 or later. Release builds that strip symbols or shorten names show less.

### Request timing

**Timing**, below the details in the overview, shows where the time of a request went: queued, DNS, connect, TLS, request, waiting for the server and download. The longest part stands out. A redirect shows each address it went through, and a note says when the response came from the device's cache or used a connection that was already open. **Copy for AI** and `snag-query request` include it. Requests sent from Snag itself have no timing. Needs Snag SDK 2.8.0 or later in the app; on Android, see [Custom OkHttp Client](android.md#custom-okhttp-client).

### Failed requests

A request that got no response shows as **Failed** with the reason, such as “Host not found” or “Could not connect to the server”. A response that broke off keeps its status and shows the reason above its headers. The reason also appears in **Copy for AI**, **Compare**, search and `snag-query`. Needs Snag SDK 2.4.0 or later in the app.

### Timeouts

A request with no response 60 seconds after it started shows as **Timeout**, so a paused app or a lost request doesn't look like a slow one.

### Logs

<img src="../assets/logs.webp" width="760" alt="Logs in Snag">

Filter by level or tag, search, and click a long message to read all of it.

### Request links

`snag://request/<id>` opens a captured request in Snag. Copy one from a request's menu; `snag-query` prints one for every request.

## Send and share requests

### Composer (Snag's request runner)

<img src="../assets/composer.webp" width="760" alt="Composer in Snag">

Multi-tab editor for crafting and re-running HTTP requests, with key/value editors for params, headers, body (text / JSON / multipart), and an inline response pane. A request you resend unchanged stays out of your drafts.

### Saved Requests

Pin frequently used drafts to the sidebar; tabs persist across launches.

### Import

Paste or open a file containing **cURL** (single or batch), **HAR 1.2**, **Postman Collection v2.1**, or **raw HTTP/1.1** wire format. Snag auto-detects the format.

### Export

Bulk-export selected drafts as **HAR** or **Postman Collection**, or copy a single draft as a code snippet in **cURL**, **HTTPie**, **raw HTTP**, **Python requests**, **JS fetch**, **JS axios**, **Node http**, or **PowerShell**.

To save captured traffic with its responses and [timing](#request-timing), use the export button above the request list, which writes the requests the list shows, or right-click one request and choose **Export as HAR…**. Browser developer tools and HAR viewers open the file. Secrets are masked unless they are shown, and video and audio are left out. When the device did not measure the phases, the whole time is in `wait` and a comment says so.

### Copy for AI

Copy a request as Markdown (status, timing, headers, pretty-printed body) ready to paste into a chat, with secrets masked.

## Find problems

### Insights

The stethoscope in the toolbar opens a window with five tabs for one app. **Copy for AI** copies any of them as Markdown.

#### Flow Check

<img src="../assets/flow-check.webp" width="760" alt="Flow Check in Snag">

**Flow Check** says whether one run went well. Press **New Run**, use a feature, and see whether requests failed, responses broke the API spec or changed, and analytics events were delivered once. What Snag could not check is marked, not passed. [`snag-query run`](command-line.md#check-a-flow-while-a-test-runs) does the same around a test you start from a script.

**Save as Test** writes the run as a Swift (`URLProtocol`, XCTest) or Kotlin (OkHttp interceptor, JUnit) test that answers the app's client from the recorded responses, with secrets hidden. It takes the first 200 calls.

#### Traffic Check

<img src="../assets/traffic-check.webp" width="760" alt="Traffic Check in Snag">

**Traffic Check** lists calls worth fixing: requests that fail, are sent twice, run once per item, run one after another, are slow or large, or send secrets in a URL or without encryption.

#### API Changes

**API Changes** lists responses that no longer fit what an endpoint returned before: a field that changed type, turned null, went missing or is new. The toolbar shows how many arrived since you last looked. Snag learns each endpoint from the JSON responses it receives and keeps field names and types, not values, in `~/Library/Application Support/Snag/API`. **Watch for API Changes** turns it off.

#### API Spec

<img src="../assets/api-spec.webp" width="760" alt="API Spec in Snag">

**API Spec** compares responses with your server's OpenAPI 3 spec and lists wrong types, nulls and missing fields the spec does not allow, values it does not list, and endpoints and statuses it does not have, each with the schema to look at. Fields the spec does not have are counted, and listed with **Show Extra Fields**. Choose one YAML or JSON file with everything in it; Snag reads it again when it changes. Only servers named in the spec and local ones are checked. Formats, patterns, lengths and what the app sends are not.

Without a spec, **Draft Spec…** writes an OpenAPI 3 file from the captured JSON; with one, **Draft Missing Endpoints…** writes only what it lacks. It is a draft: it knows only the responses Snag saw, says nothing about authentication, and calls a field required after five responses that all had it.

#### Analytics

<img src="../assets/analytics.webp" width="760" alt="Analytics in Snag">

**Analytics** lists the events inside captured requests, with their properties, and marks events that were sent twice or not delivered. Events that an SDK sends in a binary format, such as Firebase, cannot be read.

### Flow baselines

Save one good run of a flow, such as adding to the cart, as a file in your app's repository. Later runs are checked against it, in Snag, in a script or by an AI agent. It also works between two apps: save the run in the old app, and check the new one against it.

1. Press **New Run** in **Insights → Flow Check** and use the feature.
2. Choose **Baseline → Save Run as Baseline…** and commit the file. Snag checks against it from now on.
3. Next time, choose **Baseline → Check Against Baseline…** and do the same steps.

| The check fails when | It is only a note when |
|---|---|
| a request or an event is gone | a request or an event is new, or there are more or fewer of them |
| the app no longer sends a header, parameter, body field or event property | the app sends a new one, or null in one |
| a field the app sends or receives has another type | a response field is null or missing, because that follows the server's data |

The file holds endpoints, header and field names, and types. It holds no values, so no tokens or customer data, but paths are kept as sent, except for numbers and UUIDs. The server's name does not matter, so a baseline from staging also fits production.

Some things do not happen on every run. Mark them in the file, and Snag keeps the marks when you save a new version over it:

```json
{ "method": "GET", "path": "/v1/config", "optional": true }
```

```json
"body": { "$.product_id": "number", "$.coupon": "string?", "$.note": "string|null" }
```

`?` after a type, or after the name of a header or parameter, means that a run may lack it. With text in **Only URLs with…**, only those requests are saved, and always every event. Apps send events in batches, so wait for the last ones before you check. For scripts, see [`flow-baseline`](command-line.md#query-captured-traffic).

### Compare two requests

Right-click one and choose **Select for Compare**, then right-click another and choose **Compare with…**, or ⌘-click a second row to compare it with the selected one. A window lists what differs in the URL, query, headers and bodies; JSON values show their path, such as `$.items[2].price`. A changed token is reported even while its value is hidden. **Timing** puts the phases of both requests next to each other and names what made one slower. Times differ on every call, so they do not count as differences.

### Compare two runs

<img src="../assets/compare-runs.webp" width="760" alt="Compare two runs in Snag">

**Capture → Compare Runs…**, or right-click a device. Do the same steps in two apps, such as the old and the new version, or twice in one app, and see which endpoints only one run called, which were called more often, and what differs in the query, headers and request bodies. A difference that many requests share, such as a missing header, is listed once. Times, tokens, random IDs and headers the system writes are left out and counted; **Changing Values** shows them. A run ends after a minute without requests, and **New Run** starts one now. Response bodies are not part of it: **Compare** on a row opens both requests in full. **Slower in One Run** lists endpoints whose usual time, the median of the requests that worked, differs by at least 100 ms and half as much again, with what took longer. It does not count as a difference. **Analytics** compares the events of the two runs instead: the ones only one run sent, and properties that are missing, have another value, or are text in one run and a number in the other.

## Test difficult cases

### Mock responses

<img src="../assets/mocks.webp" width="760" alt="Mock responses in Snag">

Right-click a request and choose **Mock Response…** to return a status, body or delay of your choice, so you can test error, empty and slow states without the backend. The app gets it on its next request, and the request is marked **MOCK** in the list. A mock applies to one app on one device. The masks button in the toolbar shows how many are on, and **Capture → Mocks…** lists them. Mocks stop when Snag quits or disconnects, and start turned off the next time. They need Snag SDK 2.3.0 or later and work with `URLSession` (default, ephemeral and shared sessions) and OkHttp clients that have the Snag interceptor. Snag stores them, bodies included, in `~/Library/Application Support/Snag/Mocks`, which only your user account can read and backups skip.

### Test conditions

The cloud in the toolbar makes one app on one device meet a bad network or an old session. Requests it touched are marked **SLOWED**, **BAD DAY** or **REPLAY**, and it ends when you turn it off or Snag quits.

#### Bad Day

<img src="../assets/bad-day.webp" width="760" alt="Bad Day in Snag">

**Bad Day** delays requests, loses connections or answers with error codes, for all requests or the URLs you choose.

#### Replay

**Replay** saves the captured responses of a flow and answers the app from them, in the same order, without the server. Requests that are not in the session fail, or go to the server if you allow it. Sessions are stored as captured, tokens included, in `~/Library/Application Support/Snag/Sessions`, which only your user account can read and backups skip.

Both need Snag SDK 2.5.0 or later and reach the same clients as mocks. They start once the app has connected to Snag, so the first requests after a launch can miss them. Requests to `localhost` are left alone.

### Break My App

<img src="../assets/break-my-app.webp" width="760" alt="Break My App in Snag">

Right-click a request with a JSON response and choose **Break My App…**. Each time the app asks for that response again, Snag changes one field of the real one (null, missing, empty or another type) and watches whether the app keeps running. The list shows which changes ended the app. A screen that only looks wrong is yours to mark. It answers the app as a mock does, so it needs Snag SDK 2.6.1 or later and does not change anything on the server.

### Flow Story

<img src="../assets/flow-story.webp" width="760" alt="Flow Story in Snag">

**Capture → Flow Story…** records what is on the app's screen, once a second, beside the requests and analytics events it sends, and saves it as one web page to share. Tokens are hidden in requests, but **pictures show everything that was on the screen**. The app takes pictures only while you record, and it can refuse. Needs Snag SDK 2.6.1 or later, and Android 10 or later. Screens marked `FLAG_SECURE` are left out, and dialogs appear from Android 14.

## Privacy and storage

### Secrets hidden by default

Tokens, passwords, cookies, API keys, session IDs and device IDs show as `Bearer ••••••••a1b2` in URLs, headers, the cURL tab and JSON or form bodies up to 2 MB. **Show Secrets** (⇧⌘E) reveals them until Snag quits; the eye next to a header or query value reveals that one value, and its **Copy Value** menu copies it as captured. Resend and Edit & Resend always use the captured values. Logs are free text, so Snag masks the forms it recognizes there: `name=value` and `name: value` pairs, cookies, URL passwords, Bearer and Basic credentials, and JWTs. Add your own names under **Settings** (⌘,).

### Keep traffic after quit

Off by default. **Capture → Keep Traffic After Quit** stores captured requests on your Mac, so they and their `snag://` links are still there after a restart. They are stored as captured, tokens included, in `~/Library/Application Support/Snag/History`, which only your user account can read and backups skip. Snag deletes them after 1, 7 or 30 days, and keeps at most 2,000 requests per app, 1,000 more for images, video and audio, and 200 MB in all. Clearing an app's requests also deletes its stored ones, **Capture → Clear All Traffic…** deletes everything, and turning the setting off deletes the file. Logs are not stored.

## App

### Query from the command line

`scripts/snag-query` lists devices, requests and logs, prints one request in full, compares two runs of a flow, waits for the next matching request, resends one and adds mock responses, so a script or an AI agent can work with captured traffic without the UI. `snag-query mcp` serves the same commands as MCP tools, and **Settings → Connect an AI tool** copies the setup for yours.

### Settings

Appearance, language, where details appear, which devices to show, extra secret names, and how AI tools connect (⌘,).

### Auto-update

Sparkle-based silent updates from the project's AppCast feed.
