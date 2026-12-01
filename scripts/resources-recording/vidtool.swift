// vidtool — tiny AVFoundation helper for the resources page clips.
//
//   swift vidtool.swift info   in.mov
//   swift vidtool.swift frames in.mov outDir stepSeconds [width]
//   swift vidtool.swift render spec.json
//
// spec.json:
// {
//   "input": "raw/ios-inbox.mov", "output": "out/ios-inbox.mp4", "poster": "out/ios-inbox.jpg",
//   "width": 786, "height": 1704,                // output size
//   "segments": [ {"start": 0.5, "end": 6.0, "speed": 1.0}, ... ],   // source seconds, joined in order
//   "zoom": [ {"t": 0, "x": 0, "y": 0, "w": 1}, {"t": 2.5, "x": 0, "y": 0.4, "w": 0.6}, ... ],
//            // t = OUTPUT seconds; x,y = top-left of the crop (0..1 of source), w = crop width (0..1).
//            // crop height follows the output aspect. Values ease between keyframes.
//   "posterAt": 3.0                              // output seconds for the poster frame
// }
import AVFoundation
import CoreImage
import AppKit

func fail(_ msg: String) -> Never { FileHandle.standardError.write((msg + "\n").data(using: .utf8)!); exit(1) }

let args = CommandLine.arguments
guard args.count >= 3 else { fail("usage: vidtool info|frames|render ...") }

func loadTrack(_ asset: AVAsset) -> AVAssetTrack {
    let sem = DispatchSemaphore(value: 0)
    var track: AVAssetTrack?
    Task {
        track = try? await asset.loadTracks(withMediaType: .video).first
        sem.signal()
    }
    sem.wait()
    guard let t = track else { fail("no video track") }
    return t
}

func duration(_ asset: AVAsset) -> Double {
    let sem = DispatchSemaphore(value: 0)
    var d = 0.0
    Task { d = (try? await asset.load(.duration).seconds) ?? 0; sem.signal() }
    sem.wait()
    return d
}

func naturalSize(_ track: AVAssetTrack) -> CGSize {
    let sem = DispatchSemaphore(value: 0)
    var s = CGSize.zero
    Task {
        let n = (try? await track.load(.naturalSize)) ?? .zero
        let tf = (try? await track.load(.preferredTransform)) ?? .identity
        let r = CGRect(origin: .zero, size: n).applying(tf)
        s = CGSize(width: abs(r.width), height: abs(r.height))
        sem.signal()
    }
    sem.wait()
    return s
}

func writeJPEG(_ cg: CGImage, to path: String, quality: Double = 0.82) {
    let rep = NSBitmapImageRep(cgImage: cg)
    guard let data = rep.representation(using: .jpeg, properties: [.compressionFactor: quality]) else { fail("jpeg") }
    try! data.write(to: URL(fileURLWithPath: path))
}

switch args[1] {
case "info":
    let asset = AVURLAsset(url: URL(fileURLWithPath: args[2]))
    let t = loadTrack(asset)
    print("duration", duration(asset), "size", naturalSize(t))

case "frames":
    guard args.count >= 5 else { fail("frames in outDir step [width]") }
    let asset = AVURLAsset(url: URL(fileURLWithPath: args[2]))
    let outDir = args[3]
    let step = Double(args[4]) ?? 0.5
    let w = args.count > 5 ? Double(args[5]) ?? 240 : 240
    try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)
    let gen = AVAssetImageGenerator(asset: asset)
    gen.appliesPreferredTrackTransform = true
    gen.maximumSize = CGSize(width: w, height: w * 3)
    gen.requestedTimeToleranceBefore = .zero
    gen.requestedTimeToleranceAfter = .zero
    let d = duration(asset)
    var t = 0.0
    while t < d {
        if let cg = try? gen.copyCGImage(at: CMTime(seconds: t, preferredTimescale: 600), actualTime: nil) {
            writeJPEG(cg, to: String(format: "%@/t%06.2f.jpg", outDir, t), quality: 0.6)
        }
        t += step
    }
    print("frames done, duration", d)

case "render":
    let specURL = URL(fileURLWithPath: args[2])
    let base = specURL.deletingLastPathComponent()
    guard let spec = try? JSONSerialization.jsonObject(with: Data(contentsOf: specURL)) as? [String: Any] else { fail("bad spec") }
    func path(_ k: String) -> URL? {
        guard let p = spec[k] as? String else { return nil }
        return p.hasPrefix("/") ? URL(fileURLWithPath: p) : base.appendingPathComponent(p)
    }
    guard let input = path("input"), let output = path("output") else { fail("input/output") }
    let outW = spec["width"] as? Double ?? 786
    let outH = spec["height"] as? Double ?? 1704

    // Map output time -> (source generator, source time) at a constant 30 fps.
    final class Src {
        var gen: AVAssetImageGenerator?
        var seq: [(Double, String)] = []
        var cache: (String, CGImage)?
        init(gen: AVAssetImageGenerator) { self.gen = gen }
        init(dir: URL) {
            let data = try! Data(contentsOf: dir.appendingPathComponent("times.json"))
            let arr = try! JSONSerialization.jsonObject(with: data) as! [[Any]]
            let t0 = (arr.first?[1] as? Double) ?? 0
            seq = arr.map { (($0[1] as! Double) - t0, dir.appendingPathComponent($0[0] as! String).path) }
        }
        func image(at t: Double) -> CGImage? {
            if let g = gen { return try? g.copyCGImage(at: CMTime(seconds: t, preferredTimescale: 600), actualTime: nil) }
            var pick = seq.first?.1 ?? ""
            for (ts, p) in seq { if ts <= t { pick = p } else { break } }
            if let c = cache, c.0 == pick { return c.1 }
            guard let img = NSImage(contentsOfFile: pick)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
            cache = (pick, img)
            return img
        }
        var length: Double { seq.last?.0 ?? 0 }
    }
    struct Seg { let gen: Src; let start: Double; let end: Double; let speed: Double; let outStart: Double; var outEnd: Double { outStart + (end - start) / speed } }
    var assets: [AVURLAsset] = []
    func makeGen(_ a: AVURLAsset) -> AVAssetImageGenerator {
        let g = AVAssetImageGenerator(asset: a)
        g.appliesPreferredTrackTransform = true
        g.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 60)
        g.requestedTimeToleranceAfter = .zero
        return g
    }
    func makeSrc(_ u: URL) -> Src {
        var isDir: ObjCBool = false
        FileManager.default.fileExists(atPath: u.path, isDirectory: &isDir)
        if isDir.boolValue { return Src(dir: u) }
        let a = AVURLAsset(url: u); assets.append(a); return Src(gen: makeGen(a))
    }
    var gens: [String: Src] = ["": makeSrc(input)]
    var segList: [Seg] = []
    var cursorT = 0.0
    let defaultEnd = gens[""]!.gen == nil ? gens[""]!.length : duration(AVURLAsset(url: input))
    for s in (spec["segments"] as? [[String: Any]] ?? [["start": 0.0, "end": defaultEnd]]) {
        let key = s["input"] as? String ?? ""
        if gens[key] == nil {
            let u = key.hasPrefix("/") ? URL(fileURLWithPath: key) : base.appendingPathComponent(key)
            gens[key] = makeSrc(u)
        }
        let sg = Seg(gen: gens[key]!, start: s["start"] as? Double ?? 0, end: s["end"] as? Double ?? 0, speed: s["speed"] as? Double ?? 1, outStart: cursorT)
        segList.append(sg); cursorT = sg.outEnd
        if let hold = s["hold"] as? Double, hold > 0 {
            let h = Seg(gen: gens[key]!, start: sg.end, end: sg.end + 0.0001, speed: 0.0001 / hold, outStart: cursorT)
            segList.append(h); cursorT = h.outEnd
        }
    }
    let total = cursorT

    struct K { var t, x, y, w: Double }
    var keys: [K] = (spec["zoom"] as? [[String: Double]] ?? []).map {
        K(t: $0["t"] ?? 0, x: $0["x"] ?? -1, y: $0["y"] ?? 0, w: $0["w"] ?? 1)
    }.sorted { $0.t < $1.t }
    if keys.isEmpty { keys = [K(t: 0, x: 0, y: 0, w: 1)] }
    // x = -1 means "center horizontally".
    keys = keys.map { var k = $0; if k.x < 0 { k.x = (1 - k.w) / 2 }; return k }
    func ease(_ p: Double) -> Double { p < 0.5 ? 4 * p * p * p : 1 - pow(-2 * p + 2, 3) / 2 }
    func cropAt(_ t: Double) -> K {
        if t <= keys[0].t { return keys[0] }
        for i in 0..<(keys.count - 1) {
            let a = keys[i], b = keys[i + 1]
            if t >= a.t && t <= b.t {
                let p = b.t == a.t ? 1 : ease((t - a.t) / (b.t - a.t))
                return K(t: t, x: a.x + (b.x - a.x) * p, y: a.y + (b.y - a.y) * p, w: a.w + (b.w - a.w) * p)
            }
        }
        return keys[keys.count - 1]
    }
    let outAspect = outH / outW

    try? FileManager.default.removeItem(at: output)
    let writer = try! AVAssetWriter(outputURL: output, fileType: .mp4)
    let bitrate = spec["bitrate"] as? Double ?? 1_800_000
    let wIn = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264,
        AVVideoWidthKey: outW, AVVideoHeightKey: outH,
        AVVideoCompressionPropertiesKey: [
            AVVideoAverageBitRateKey: bitrate,
            AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
            AVVideoMaxKeyFrameIntervalKey: 60
        ]
    ])
    wIn.expectsMediaDataInRealTime = false
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: wIn, sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: Int(outW), kCVPixelBufferHeightKey as String: Int(outH)
    ])
    writer.add(wIn)
    writer.shouldOptimizeForNetworkUse = true
    writer.startWriting()
    writer.startSession(atSourceTime: .zero)
    let ci = CIContext()
    let fps = 30.0
    let frames = Int((total * fps).rounded())
    var lastCG: CGImage?
    for i in 0..<frames {
        let t = Double(i) / fps
        let sg = segList.first(where: { t < $0.outEnd }) ?? segList[segList.count - 1]
        let srcT = min(sg.end, sg.start + (t - sg.outStart) * sg.speed)
        let cg = sg.gen.image(at: srcT) ?? lastCG
        guard let frame = cg else { continue }
        lastCG = frame
        let srcImg = CIImage(cgImage: frame)
        let W = srcImg.extent.width, H = srcImg.extent.height
        let k = cropAt(t)
        let cw = k.w * W, ch = cw * outAspect
        var cx = k.x * W, cy = H - k.y * H - ch
        cx = max(0, min(cx, W - cw)); cy = max(0, min(cy, H - ch))
        let sc = outW / cw
        let img = srcImg.cropped(to: CGRect(x: cx, y: cy, width: cw, height: ch))
            .transformed(by: CGAffineTransform(translationX: -cx, y: -cy))
            .transformed(by: CGAffineTransform(scaleX: sc, y: sc))
        while !wIn.isReadyForMoreMediaData { usleep(2000) }
        var pb: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pb)
        guard let buf = pb else { fail("pixel buffer") }
        ci.render(img, to: buf, bounds: CGRect(x: 0, y: 0, width: outW, height: outH), colorSpace: CGColorSpaceCreateDeviceRGB())
        adaptor.append(buf, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: 30))
    }
    wIn.markAsFinished()
    writer.endSession(atSourceTime: CMTime(value: CMTimeValue(frames), timescale: 30))
    let done = DispatchSemaphore(value: 0)
    writer.finishWriting { done.signal() }
    done.wait()
    _ = assets
    if writer.status != .completed { fail("write failed: \(String(describing: writer.error))") }

    if let poster = path("poster") {
        let at = spec["posterAt"] as? Double ?? min(1.0, total)
        let outAsset = AVURLAsset(url: output)
        let gen = AVAssetImageGenerator(asset: outAsset)
        gen.requestedTimeToleranceBefore = .zero
        gen.requestedTimeToleranceAfter = .zero
        if let cg = try? gen.copyCGImage(at: CMTime(seconds: at, preferredTimescale: 600), actualTime: nil) {
            writeJPEG(cg, to: poster.path)
        }
    }
    let size = (try? FileManager.default.attributesOfItem(atPath: output.path)[.size] as? Int) ?? 0
    print(String(format: "rendered %@  %.1fs  %.2f MB", output.lastPathComponent, total, Double(size) / 1_048_576))

default:
    fail("unknown command")
}
