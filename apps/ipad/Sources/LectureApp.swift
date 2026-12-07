import PDFKit
import SwiftUI
import WebKit

@main
struct LectureApp: App {
    var body: some Scene {
        WindowGroup { LectureHome() }
    }
}

private enum Screen: Hashable { case courses, tasks }

struct LectureHome: View {
    @StateObject private var model = LectureModel()
    @State private var screen = Screen.courses
    @State private var login = false

    var body: some View {
        TabView(selection: $screen) {
            NavigationStack {
                courseList
                    .navigationTitle("西交课堂")
                    .navigationDestination(for: CourseRoute.self) { route in
                        LectureList(course: route.course, model: model)
                    }
                    .toolbar {
                        Button("登录西交", systemImage: "person.crop.circle") { login = true }
                        Button("刷新", systemImage: "arrow.clockwise") {
                            Task { await model.refresh() }
                        }
                    }
            }
            .safeAreaInset(edge: .bottom) { selectionBar }
            .tabItem { Label("课程", systemImage: "books.vertical") }
            .tag(Screen.courses)

            NavigationStack {
                ScrollViewReader { proxy in
                    List {
                        Section {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("当前任务").font(.headline)
                                Text(model.status)
                                if model.running { ProgressView(value: model.progress) }
                            }
                            .id("top")
                            if model.running {
                                Button("取消任务", role: .destructive) { model.cancel() }
                            }
                        }
                        Section("已生成的 PDF") {
                            if model.files.isEmpty { Text("暂无 PDF").foregroundStyle(.secondary) }
                            ForEach(model.files, id: \.self) { file in
                                NavigationLink {
                                    PDFPreview(file: file)
                                        .navigationTitle(file.deletingPathExtension().lastPathComponent)
                                        .navigationBarTitleDisplayMode(.inline)
                                        .toolbar { ShareLink(item: file) }
                                } label: {
                                    Label(file.deletingPathExtension().lastPathComponent, systemImage: "doc.richtext")
                                }
                            }
                        }
                    }
                    .toolbar {
                        Button("回到顶部", systemImage: "arrow.up.to.line") {
                            withAnimation { proxy.scrollTo("top", anchor: .top) }
                        }
                    }
                    .onChange(of: screen) { _, next in
                        if next == .tasks { proxy.scrollTo("top", anchor: .top) }
                    }
                }
                .navigationTitle("任务")
            }
            .tabItem { Label("任务", systemImage: "list.bullet.rectangle") }
            .tag(Screen.tasks)
        }
        .sheet(isPresented: $login, onDismiss: { Task { await model.refresh() } }) {
            NavigationStack {
                LoginPage(store: model.classroom.websiteData)
                    .navigationTitle("西交统一身份认证")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { Button("完成") { login = false } }
            }
        }
        .task { await model.refresh() }
        .alert("西交课堂", isPresented: Binding(
            get: { model.error != nil }, set: { if !$0 { model.error = nil } }
        )) {
            Button("好", role: .cancel) { model.error = nil }
        } message: { Text(model.error ?? "") }
    }

    private var courseList: some View {
        List {
            if model.loading { ProgressView("载入课程") }
            if !model.semesters.isEmpty {
                Picker("学期", selection: $model.semester) {
                    ForEach(model.semesters) { semester in
                        Text(semester.realName ?? semester.name).tag(semester.id)
                    }
                }
                .disabled(model.loading)
                .onChange(of: model.semester) { _, _ in
                    Task { await model.loadCourses() }
                }
            }
            Section("课程") {
                if !model.loading && model.courses.isEmpty {
                    Text(model.semesters.isEmpty ? "登录西交后查看课程" : "该学期暂无课程")
                        .foregroundStyle(.secondary)
                }
                ForEach(model.courses) { course in
                    NavigationLink(course.title, value: CourseRoute(course: course))
                }
            }
        }
    }

    private var selectionBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(model.selection.enumerated()), id: \.element.id) { index, recording in
                HStack {
                    Text("\(index + 1). \(recording.title)").lineLimit(2)
                    Spacer()
                    Button(role: .destructive) { model.toggle(recording) } label: {
                        Image(systemName: "minus.circle")
                    }
                    .accessibilityLabel("移除\(recording.title)")
                }
            }
            HStack {
                Text("已选 \(model.selection.count)/2")
                    .foregroundStyle(.secondary)
                Spacer()
                Button(model.selection.count == 2 ? "合成 PDF" : "生成 PDF") {
                    model.start()
                    screen = .tasks
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.running || model.selection.isEmpty)
            }
        }
        .padding()
        .background(.regularMaterial)
    }
}

private struct CourseRoute: Hashable {
    let course: Course
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.course.id == rhs.course.id }
    func hash(into hasher: inout Hasher) { hasher.combine(course.id) }
}

private struct LectureList: View {
    let course: Course
    @ObservedObject var model: LectureModel
    @State private var lectures: [Lecture] = []
    @State private var busy = true

    var body: some View {
        List {
            if busy { ProgressView() }
            if !busy && lectures.isEmpty { Text("暂无课堂录像").foregroundStyle(.secondary) }
            ForEach(lectures) { lecture in
                NavigationLink {
                    VideoList(course: course, lecture: lecture, model: model)
                } label: {
                    VStack(alignment: .leading) {
                        Text(lecture.name)
                        if let time = lecture.startTime { Text(time).font(.caption).foregroundStyle(.secondary) }
                    }
                }
            }
        }
        .navigationTitle(course.title)
        .task {
            defer { busy = false }
            do { lectures = try await model.classroom.lectures(course: course) }
            catch { model.show(error) }
        }
    }
}

private struct VideoList: View {
    let course: Course
    let lecture: Lecture
    @ObservedObject var model: LectureModel
    @State private var videos: [Video] = []
    @State private var busy = true

    var body: some View {
        List {
            if busy { ProgressView() }
            if !busy && videos.isEmpty { Text("暂无回放视角").foregroundStyle(.secondary) }
            ForEach(videos.indices, id: \.self) { index in
                let video = videos[index]
                let title = video.cameraType ?? video.label ?? "视角 \(index + 1)"
                if let path = video.path, video.supportsDownload {
                    let recording = Recording(course: course, lecture: lecture, videoPath: path, videoLabel: title)
                    let selected = model.selection.contains { $0.id == recording.id }
                    Button { model.toggle(recording) } label: {
                        Label(title, systemImage: selected ? "checkmark.circle.fill" : "circle")
                    }
                    .accessibilityAddTraits(selected ? .isSelected : [])
                } else {
                    Label(title + "（格式不受支持）", systemImage: "video.slash")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle(lecture.name)
        .task {
            defer { busy = false }
            do { videos = try await model.classroom.lecture(lecture).videoSuite?.videos ?? [] }
            catch { model.show(error) }
        }
    }
}

private struct PDFPreview: UIViewRepresentable {
    let file: URL

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.document = PDFDocument(url: file)
        return view
    }

    func updateUIView(_ uiView: PDFView, context: Context) {}
}

private struct LoginPage: UIViewRepresentable {
    let store: WKWebsiteDataStore

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = store
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.load(URLRequest(url: Classroom.home))
        return view
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
    func makeCoordinator() -> NavigationPolicy { NavigationPolicy() }

    final class NavigationPolicy: NSObject, WKNavigationDelegate {
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard let url = action.request.url, url.scheme == "https", let host = url.host,
                  host == "xjtu.edu.cn" || host.hasSuffix(".xjtu.edu.cn") else { return .cancel }
            if action.targetFrame == nil {
                webView.load(action.request)
                return .cancel
            }
            return .allow
        }
    }
}

@MainActor
final class LectureModel: ObservableObject {
    let classroom = Classroom()
    @Published var semester = ""
    @Published private(set) var semesters: [Semester] = []
    @Published private(set) var courses: [Course] = []
    @Published private(set) var selection: [Recording] = []
    @Published private(set) var files: [URL] = []
    @Published private(set) var loading = false
    @Published private(set) var running = false
    @Published private(set) var progress = 0.0
    @Published private(set) var status = "暂无运行中的任务"
    @Published var error: String?
    private var job: Task<Void, Never>?
    private var courseRequest = UUID()
    private let outputDirectory = URL.documentsDirectory.appending(path: "课堂 PDF", directoryHint: .isDirectory)

    init() { refreshFiles() }

    func refresh() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        do {
            semesters = try await classroom.semesters()
            if !semesters.contains(where: { $0.id == semester }) {
                semester = (semesters.first(where: \.isActive) ?? semesters.first)?.id ?? ""
            }
            await loadCourses()
        } catch {
            // An initial launch without a school session is normal.
            if (error as? ClassroomError)?.message == "请登录西交课堂后重试。" {
                semesters = []
                semester = ""
                courses = []
            } else {
                show(error)
            }
        }
    }

    func loadCourses() async {
        let semester = self.semester
        let token = UUID()
        courseRequest = token
        guard !semester.isEmpty else { courses = []; return }
        do {
            let loaded = try await classroom.courses(semester: semester)
            if courseRequest == token { courses = loaded }
        } catch {
            if courseRequest == token { courses = []; show(error) }
        }
    }

    func toggle(_ recording: Recording) {
        if let index = selection.firstIndex(where: { $0.id == recording.id }) {
            selection.remove(at: index)
        } else if selection.count < 2 {
            selection.append(recording)
        } else {
            error = "最多选择两段录像，请先移除一段。"
        }
    }

    func start() {
        guard !running, !selection.isEmpty else { return }
        let recordings = selection
        running = true
        progress = 0
        status = "准备下载录像"
        job = Task { await generate(recordings) }
    }

    func cancel() { job?.cancel() }

    func show(_ issue: Error) {
        guard !Task.isCancelled, !(issue is CancellationError) else { return }
        error = (issue as? ClassroomError)?.message ?? "操作失败，请检查网络、设备空间或录像格式后重试。"
    }

    private func generate(_ recordings: [Recording]) async {
        let work = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        var pendingOutput: URL?
        defer {
            try? FileManager.default.removeItem(at: work)
            if let pendingOutput { try? FileManager.default.removeItem(at: pendingOutput) }
            job = nil
            running = false
        }
        do {
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
            var videos: [URL] = []
            for (index, recording) in recordings.enumerated() {
                try Task.checkCancellation()
                status = "下载录像 \(index + 1)/\(recordings.count)"
                let video = work.appending(path: "\(index).mp4")
                try await classroom.download(recording, to: video)
                videos.append(video)
                progress = 0.4 * Double(videos.count) / Double(recordings.count)
            }
            status = "识别课件文字并生成 PDF"
            let pending = outputDirectory.appending(path: ".\(UUID().uuidString).partial")
            pendingOutput = pending
            try await Handout.write(videos: videos, titles: recordings.map(\.title), to: pending) { [weak self] value in
                await self?.updateOCRProgress(value)
            }
            try Task.checkCancellation()
            let title = String(recordings[0].course.title.prefix(32))
                .replacingOccurrences(of: "/", with: "／")
                .replacingOccurrences(of: ":", with: "：")
                .trimmingCharacters(in: CharacterSet(charactersIn: "."))
            let name = "\(title)-\(UUID().uuidString.prefix(8)).pdf"
            try FileManager.default.moveItem(at: pending, to: outputDirectory.appending(path: name))
            pendingOutput = nil
            refreshFiles()
            progress = 1
            status = "PDF 已生成"
        } catch {
            status = Task.isCancelled ? "任务已取消" : "任务失败，可在课程页重新生成"
            show(error)
        }
    }

    private func updateOCRProgress(_ value: Double) { progress = 0.4 + 0.6 * value }

    private func refreshFiles() {
        files = ((try? FileManager.default.contentsOfDirectory(
            at: outputDirectory, includingPropertiesForKeys: [.creationDateKey], options: [.skipsHiddenFiles]
        )) ?? []).filter { $0.pathExtension == "pdf" }.sorted {
            let lhs = (try? $0.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
            let rhs = (try? $1.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
            return lhs > rhs
        }
    }
}
