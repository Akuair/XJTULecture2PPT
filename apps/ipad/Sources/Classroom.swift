import Foundation
import WebKit

struct ClassroomError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct Semester: Identifiable, Decodable {
    @FlexibleID var id: String
    let name: String
    let realName: String?
    let sort: Int
    let isActive: Bool
}

struct Course: Identifiable, Decodable {
    @FlexibleID var id: String
    let name: String
    let displayName: String?
    var title: String { displayName.flatMap { $0.isEmpty ? nil : $0 } ?? name }
}

struct Lecture: Identifiable, Decodable {
    struct Details: Decodable {
        let lessonResourceId: FlexibleID?
    }
    struct Suite: Decodable {
        let videos: [Video]?
    }
    @FlexibleID var id: String
    let type: String?
    let title: String?
    let startTime: String?
    let data: Details?
    let videoSuite: Suite?
    var name: String { title ?? "未命名课堂" }
    var hasReplay: Bool { type == "lesson" && data?.lessonResourceId != nil }
}

struct Video: Decodable {
    let cameraType: String?
    let label: String?
    let fileUrl: URL?
    var path: String? { fileUrl?.path }
    var supportsDownload: Bool {
        guard let url = fileUrl, url.scheme == "https", url.host != nil else { return false }
        return !["m3u8", "mpd"].contains(url.pathExtension.lowercased())
    }
}

struct Recording: Identifiable {
    let course: Course
    let lecture: Lecture
    let videoPath: String
    let videoLabel: String

    var id: String { "\(course.id)/\(lecture.id)/\(videoPath)" }
    var title: String { "\(course.title) · \(lecture.name) · \(videoLabel)" }
}

@propertyWrapper
struct FlexibleID: Decodable {
    let wrappedValue: String
    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        if let string = try? value.decode(String.self) {
            wrappedValue = string
        } else {
            wrappedValue = String(try value.decode(Int.self))
        }
    }
}

@MainActor
final class Classroom {
    static let origin = URL(string: "https://class.xjtu.edu.cn")!
    static let home = URL(string: "https://class.xjtu.edu.cn/user/courses#/?pageIndex=1")!
    let websiteData = WKWebsiteDataStore.default()
    private let session = URLSession(configuration: .ephemeral)

    func semesters() async throws -> [Semester] {
        struct Response: Decodable { let semesters: [Semester] }
        let result: Response = try await json("/api/my-semesters")
        return result.semesters.sorted { $0.sort > $1.sort }
    }

    func courses(semester: String) async throws -> [Course] {
        struct Response: Decodable { let courses: [Course]; let pages: Int }
        var results: [Course] = []
        var page = 1
        while true {
            let result: Response = try await json("/api/my-courses", body: [
                "fields": "id,name,display_name,semester_id",
                "page": page, "page_size": 10,
                "conditions": [
                    "semester_id": [semester], "keyword": "",
                    "classify_type": "recently_started", "display_studio_list": false
                ],
                "showScorePassedStatus": false
            ])
            results.append(contentsOf: result.courses)
            if page >= result.pages { return results }
            page += 1
        }
    }

    func lectures(course: Course) async throws -> [Lecture] {
        struct Response: Decodable { let activities: [Lecture] }
        let id = try pathID(course.id)
        let result: Response = try await json("/api/courses/\(id)/activities?sub_course_id=0")
        return result.activities.filter(\.hasReplay)
    }

    func lecture(_ lecture: Lecture) async throws -> Lecture {
        let id = try pathID(lecture.id)
        return try await json("/api/activities/\(id)?sub_course_id=0")
    }

    func download(_ recording: Recording, to output: URL) async throws {
        let videos = try await lecture(recording.lecture).videoSuite?.videos ?? []
        guard let video = videos.first(where: { $0.path == recording.videoPath && $0.supportsDownload }),
              let url = video.fileUrl else {
            throw ClassroomError("录像视角已失效或格式不受支持，请刷新后重新选择。")
        }
        await importCookies()
        var request = URLRequest(url: url, timeoutInterval: 120)
        request.setValue(Self.origin.absoluteString + "/", forHTTPHeaderField: "Referer")
        request.setValue(Self.origin.absoluteString, forHTTPHeaderField: "Origin")
        request.setValue("bytes=0-", forHTTPHeaderField: "Range")
        let (temporary, response) = try await session.download(for: request)
        guard let response = response as? HTTPURLResponse,
              (200..<300).contains(response.statusCode),
              response.url?.scheme == "https" else {
            throw ClassroomError("录像下载失败，请检查登录状态或网络。")
        }
        let mime = response.mimeType ?? ""
        guard mime == "video/mp4" ||
            (["application/octet-stream", "binary/octet-stream", ""].contains(mime)
             && response.url?.pathExtension.lowercased() == "mp4") else {
            throw ClassroomError("当前只支持课堂 MP4 回放。")
        }
        if response.statusCode == 206 {
            let range = response.value(forHTTPHeaderField: "Content-Range") ?? ""
            let components = range.dropFirst("bytes ".count).split(whereSeparator: { $0 == "-" || $0 == "/" })
            guard range.hasPrefix("bytes "), components.count == 3, components[0] == "0",
                  let end = Int64(components[1]), let total = Int64(components[2]),
                  end == total - 1 else {
                throw ClassroomError("服务器只返回了部分录像，请重试。")
            }
        }
        try FileManager.default.moveItem(at: temporary, to: output)
    }

    private func pathID(_ id: String) throws -> String {
        guard !id.isEmpty, id.unicodeScalars.allSatisfy(CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_")).contains)
        else { throw ClassroomError("西交课堂返回了无效的资源编号。") }
        return id
    }

    private func importCookies() async {
        guard let storage = session.configuration.httpCookieStorage else { return }
        for cookie in await websiteData.httpCookieStore.allCookies() {
            storage.setCookie(cookie)
        }
    }

    private func json<T: Decodable>(_ path: String, body: [String: Any]? = nil) async throws -> T {
        await importCookies()
        let url = URL(string: path, relativeTo: Self.origin)!.absoluteURL
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(Self.origin.absoluteString + "/user/courses", forHTTPHeaderField: "Referer")
        if let body {
            request.httpMethod = "POST"
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json;charset=UTF-8", forHTTPHeaderField: "Content-Type")
            request.setValue(Self.origin.absoluteString, forHTTPHeaderField: "Origin")
        }
        let (data, rawResponse) = try await session.data(for: request)
        guard let response = rawResponse as? HTTPURLResponse else { throw ClassroomError("西交课堂响应无效。") }
        if response.statusCode == 401 || response.mimeType == "text/html" || response.url?.host != Self.origin.host {
            throw ClassroomError("请登录西交课堂后重试。")
        }
        guard (200..<300).contains(response.statusCode) else {
            throw ClassroomError("西交课堂请求失败（HTTP \(response.statusCode)）。")
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        do { return try decoder.decode(T.self, from: data) }
        catch { throw ClassroomError("西交课堂返回的数据格式发生变化。") }
    }
}
