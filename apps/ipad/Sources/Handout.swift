import AVFoundation
import PDFKit
import UIKit
import Vision

struct Handout {
    private static let page = CGRect(x: 0, y: 0, width: 595, height: 842)

    static func write(
        videos: [URL], titles: [String], to output: URL,
        report: @escaping @Sendable (Double) async -> Void
    ) async throws {
        let document = PDFDocument()
        var hasText = false
        for (index, video) in videos.enumerated() {
            let asset = AVURLAsset(url: video)
            let seconds = try await asset.load(.duration).seconds
            guard seconds.isFinite, seconds > 0 else { throw ClassroomError("录像时长无效。") }
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 1600, height: 1600)
            generator.requestedTimeToleranceBefore = CMTime(seconds: 1, preferredTimescale: 600)
            generator.requestedTimeToleranceAfter = generator.requestedTimeToleranceBefore
            var previous: [UInt8]?
            var written = 0
            var second = min(1, seconds / 2)
            while second < seconds {
                try Task.checkCancellation()
                let frame = try await generator.image(at: CMTime(seconds: second, preferredTimescale: 600)).image
                try autoreleasepool {
                    let current = thumbnail(frame)
                    if let previous, !current.isEmpty, current.count == previous.count {
                        let difference = zip(current, previous).reduce(0) { sum, pair in
                            sum + abs(Int(pair.0) - Int(pair.1))
                        }
                        if Double(difference) / Double(current.count) < 9 { return }
                    }
                    let request = VNRecognizeTextRequest()
                    request.recognitionLevel = .accurate
                    let supported = try request.supportedRecognitionLanguages()
                    request.recognitionLanguages = ["zh-Hans", "en-US"].filter { supported.contains($0) }
                    try VNImageRequestHandler(cgImage: frame, options: [:]).perform([request])
                    let lines = (request.results ?? [])
                        .sorted { $0.boundingBox.midY > $1.boundingBox.midY }
                        .compactMap { $0.topCandidates(1).first?.string }
                    hasText = hasText || !lines.isEmpty
                    try append(frame, lines: lines, title: titles[index], seconds: second, to: document)
                    previous = current
                    written += 1
                }
                second += 6
                await report((Double(index) + min(second / seconds, 1)) / Double(videos.count))
            }
            guard written > 0 else { throw ClassroomError("录像没有可用画面。") }
        }
        try Task.checkCancellation()
        guard hasText else { throw ClassroomError("所选录像没有识别到可复制文字，请尝试选择课件视角。") }
        guard document.write(to: output) else { throw ClassroomError("PDF 写入失败。") }
    }

    private static func thumbnail(_ image: CGImage) -> [UInt8] {
        let size = 32
        var result = [UInt8](repeating: 0, count: size * size)
        let success = result.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: size, height: size, bitsPerComponent: 8,
                bytesPerRow: size, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0
            ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
            return true
        }
        return success ? result : []
    }

    private static func append(
        _ frame: CGImage, lines: [String], title: String, seconds: Double, to document: PDFDocument
    ) throws {
        let width: CGFloat = 523
        let scale = min(width / CGFloat(frame.width), 360 / CGFloat(frame.height))
        let imageSize = CGSize(width: CGFloat(frame.width) * scale, height: CGFloat(frame.height) * scale)
        let body: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 12), .foregroundColor: UIColor.black]
        let heading: [NSAttributedString.Key: Any] = [.font: UIFont.boldSystemFont(ofSize: 13), .foregroundColor: UIColor.black]
        let timestamp = String(format: "%02d:%02d", Int(seconds) / 60, Int(seconds) % 60)
        let data = UIGraphicsPDFRenderer(bounds: page).pdfData { context in
            func begin() {
                context.beginPage()
                ("\(title)  |  \(timestamp)" as NSString).draw(
                    with: CGRect(x: 36, y: 29, width: width, height: 42),
                    options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: heading, context: nil
                )
            }
            begin()
            UIImage(cgImage: frame).draw(in: CGRect(
                x: (page.width - imageSize.width) / 2, y: 77, width: imageSize.width, height: imageSize.height
            ))
            var y = 93 + imageSize.height
            for line in lines {
                let text = line as NSString
                let height = ceil(text.boundingRect(
                    with: CGSize(width: width, height: .greatestFiniteMagnitude),
                    options: .usesLineFragmentOrigin, attributes: body, context: nil
                ).height)
                if y + height > 805 {
                    begin()
                    y = 77
                }
                text.draw(with: CGRect(x: 36, y: y, width: width, height: height + 1),
                          options: .usesLineFragmentOrigin, attributes: body, context: nil)
                y += height + 4
            }
        }
        guard let rendered = PDFDocument(data: data), rendered.pageCount > 0 else {
            throw ClassroomError("无法生成 PDF 页面。")
        }
        for index in 0..<rendered.pageCount {
            guard let renderedPage = rendered.page(at: index) else { throw ClassroomError("无法读取 PDF 页面。") }
            document.insert(renderedPage, at: document.pageCount)
        }
    }
}
