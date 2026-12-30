/// How many requests of one app are kept. Media has a limit of its own, because one video that plays
/// sends hundreds of requests and would push out the calls to the API.
enum RequestLimit {
    static let requests = 2_000
    static let media = 1_000

    static let summary = "the last 2,000 requests per app, and 1,000 more for images, video and audio"
}
