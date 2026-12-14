import CoreML
import Vision
import Foundation

/// The Vision wrapper keeps normalized boxes in original image coordinates.
/// A fresh request per frame lets multiple windows share the immutable model.
final class SportsBall {
    private let model: VNCoreMLModel
    static let fileName = "YOLOv3Int8LUT"
    static let bundled: SportsBall? = {
        guard let url = Bundle.main.url(forResource: fileName, withExtension: "mlmodel", subdirectory: "Models")
            ?? Bundle.main.url(forResource: fileName, withExtension: "mlmodelc") else { return nil }
        return try? SportsBall(url: url)
    }()

    init(url: URL) throws {
        let compiled = url.pathExtension == "mlmodel" ? try MLModel.compileModel(at: url) : url
        defer { if compiled != url { try? FileManager.default.removeItem(at: compiled) } }
        let config = MLModelConfiguration()
        config.computeUnits = .all
        let network = try MLModel(contentsOf: compiled, configuration: config)
        model = try VNCoreMLModel(for: network)
        model.featureProvider = try MLDictionaryFeatureProvider(dictionary: [
            "confidenceThreshold": 0.14, "iouThreshold": 0.45
        ])
    }

    func detect(_ image: CGImage) throws -> [Ball] {
        let request = VNCoreMLRequest(model: model)
        request.imageCropAndScaleOption = .scaleFit
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        guard let results = request.results as? [VNRecognizedObjectObservation] else {
            throw ImportFailure.invalid
        }
        return results.compactMap { hit in
            guard let label = hit.labels.first, label.identifier == "sports ball" else { return nil }
            return Self.ball(box: hit.boundingBox, score: Double(label.confidence),
                             aspect: Double(image.width)/Double(image.height))
        }
    }

    static func ball(box: CGRect, score: Double, aspect: Double) -> Ball? {
        let w = box.width*aspect, h = box.height
        guard score >= 0.14, (0...1).contains(box.midX), (0...1).contains(box.midY),
              h > 0, (0.53...1.9).contains(w/h), (0.006...0.16).contains((w+h)/4) else { return nil }
        return Ball(center: CGPoint(x: box.midX, y: 1-box.midY), radius: (w+h)/4,
                    quality: 0.75+score, source: .model)
    }

    // Downweight isolated image-only distractors without throwing away evidence
    // during occlusion or when a ball is not orange.
    static func fuse(color: [Ball], learned: [Ball], aspect: Double) -> [Ball] {
        var remaining = color
        var output: [Ball] = []
        for hit in learned.sorted(by: { $0.quality > $1.quality }) {
            func gap(_ b: Ball) -> Double { hit.distance(to: b.center, aspect: aspect) / hit.radius }
            if output.contains(where: { gap($0) < 0.8 }) { continue }
            if let i = remaining.indices.min(by: { gap(remaining[$0]) < gap(remaining[$1]) }),
               gap(remaining[i]) < 0.85, (0.55...1.6).contains(remaining[i].radius/hit.radius) {
                let b = remaining.remove(at: i)
                let center = CGPoint(x: b.center.x*0.65 + hit.center.x*0.35,
                                     y: b.center.y*0.65 + hit.center.y*0.35)
                output.append(Ball(center: center, radius: (b.radius+hit.radius)/2,
                                   quality: hit.quality + b.quality*0.65, source: .both))
            } else { output.append(hit) }
        }
        return Array((output + remaining).prefix(20))
    }
}

enum BallSource: String, Sendable {
    case patch = "Basketball patch"
    case color = "Color + shape"
    case model = "Core ML"
    case both = "Core ML + color"
}
