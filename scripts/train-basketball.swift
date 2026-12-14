import AVFoundation
import ImageIO

// Reproduce the local patch classifier with scripts/field-test.sh --prepare-only
// followed by swiftc -D TRAIN_BASKETBALL -O ARC/Basketball.swift scripts/train-basketball.swift -o .build/train
// and .build/train. Only the two development videos are used.
@main
struct Training {
    // Center and approximate radius in thousandths of frame width/height
    // (radius uses height). Reviewed against the 30 fps development footage.
    static let examples: [(String,Int,[(Int,Int,Int)])] = [
        ("jump",48,[(444,658,26),(445,666,26),(445,666,26),(448,669,26),(456,663,26),
                    (471,640,25),(480,610,25),(487,578,25),(493,545,25),(498,515,25),
                    (502,482,25),(505,451,25),(504,420,25),(507,390,25),(507,390,25),
                    (501,350,25),(492,297,25),(478,227,25),(461,167,25),(441,112,25),
                    (441,112,25),(423,55,25)]),
        ("court",30,[(478,483,21),(482,484,21),(488,487,21),(495,485,21),(499,479,21),
                     (507,474,21),(515,460,21),(515,460,21),(521,444,21),(522,425,21),
                     (522,398,21),(515,368,21),(507,354,21),(494,335,21),(489,319,21),
                     (486,302,21),(486,288,21),(489,268,21),(491,245,21),(495,221,21),
                     (499,189,21),(518,129,21),(530,93,21),(530,93,21)])
    ]

    static func main() async throws {
        var positive = [[Double]](), negative = [[Double]]()
        for (name, start, labels) in examples {
            let url = URL(fileURLWithPath: ".build/validation/"+name+".mp4")
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.maximumSize = CGSize(width: 720, height: 720)
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
            for (n, label) in labels.enumerated() {
                let t = CMTime(value: Int64(start+n), timescale: 30)
                let image = try await generator.image(at: t).image
                let data = NSMutableData()
                let out = CGImageDestinationCreateWithData(data,"public.jpeg" as CFString,1,nil)!
                CGImageDestinationAddImage(out,image,[kCGImageDestinationLossyCompressionQuality:0.82] as CFDictionary)
                precondition(CGImageDestinationFinalize(out))
                let sample = Basketball(data as Data)!
                let x = label.0 * sample.width / 1000, y = label.1 * sample.height / 1000
                let r = Int((Double(label.2 * sample.height)/1000).rounded())
                for radius in (r-1)...(r+1) {
                    let ring = Basketball.Ring(radius: radius, width: sample.width)
                    for j in stride(from: ring.pad, to: sample.height-ring.pad, by: 7) {
                        for i in stride(from: ring.pad, to: sample.width-ring.pad, by: 7) {
                            if hypot(Double(i-x),Double(j-y)) > Double(r)*1.5 {
                                negative.append(sample.features(i,j,ring))
                            }
                        }
                    }
                    for j in y-1...y+1 {
                        for i in x-1...x+1 {
                            positive.append(sample.features(i,j,ring))
                        }
                    }
                }
            }
        }
        // Balanced binary logistic loss. Include hard background negatives in
        // a second fit and attenuate color to tolerate muted or worn leather.
        let positives = positive + positive.map { row in
            var copy = row
            for i in 5...7 { copy[i] *= 0.15 }
            return copy
        }
        var weights = [Double](repeating: 0, count: 12)
        func score(_ row: [Double]) -> Double {
            var value = weights[0]
            for i in row.indices { value += weights[i+1] * row[i] }
            return value
        }
        var background = stride(from: 0, to: negative.count, by: 32).map { negative[$0] }
        background += background.map { row in
            var copy = row
            for i in 5...7 { copy[i] *= 0.15 }
            return copy
        }
        for epoch in 0..<1000 {
            if epoch == 500 { background += negative.filter { score($0) > 0.5 } }
            var delta = weights.map { -0.00012 * $0 }
            delta[0] = 0
            for (rows,target) in [(positives,1.0),(background,0.0)] {
                for row in rows {
                    let error = (target - 1/(1+exp(-score(row))))/Double(rows.count)
                    delta[0] += error
                    for i in row.indices { delta[i+1] += row[i]*error }
                }
            }
            for i in weights.indices { weights[i] += 2*delta[i] }
        }
        print(weights.map { ($0*100000).rounded()/100000 })
    }
}
