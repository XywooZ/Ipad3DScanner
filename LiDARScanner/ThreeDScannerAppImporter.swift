import Foundation
import CoreGraphics
import ImageIO
import UIKit
import simd

/// Importer for historical scans exported from Laan Labs' "3D Scanner App"
/// (All Data ZIP / folder with textured_output.obj, info.json, frame_XXXXX.json/jpg, depth_XXXXX.png, conf_XXXXX.png)
/// as well as standalone Wavefront OBJ models.
enum ThreeDScannerAppImporter {
    private struct ScanInfo: Decodable {
        let title: String?
        let device: String?
        let osVersion: String?
        let appVersionString: String?
        let numImages: Int?
        let numFaces: Int?
        let numVertices: Int?
    }

    private struct FrameMetadata: Decodable {
        let frame_index: Int?
        let time: Double?
        let intrinsics: [Float]?
        let cameraPoseARFrame: [Float]?
        let motionQuality: Float?
    }

    private struct PairedFrame {
        let index: Int
        let rgbURL: URL
        let jsonURL: URL
        let depthURL: URL?
        let confURL: URL?
    }

    private struct VoxelKey: Hashable {
        let x: Int32
        let y: Int32
        let z: Int32
    }

    /// Recursively locates a 3D Scanner App export folder inside an extracted archive or user-selected directory.
    static func findScanDirectory(in directory: URL, depth: Int = 0) -> URL? {
        if is3DScannerAppDirectory(directory) {
            return directory
        }
        guard depth < 3,
              let children = try? FileManager.default.contentsOfDirectory(
                  at: directory,
                  includingPropertiesForKeys: [.isDirectoryKey],
                  options: [.skipsHiddenFiles]
              ) else {
            return nil
        }
        for child in children where child.lastPathComponent != "__MACOSX" {
            let isDir = (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if isDir, let found = findScanDirectory(in: child, depth: depth + 1) {
                return found
            }
        }
        return nil
    }

    static func is3DScannerAppDirectory(_ dirURL: URL) -> Bool {
        let fm = FileManager.default
        let texturedOBJ = dirURL.appendingPathComponent("textured_output.obj")
        if fm.fileExists(atPath: texturedOBJ.path) {
            return true
        }
        let infoJSON = dirURL.appendingPathComponent("info.json")
        let exportOBJ = dirURL.appendingPathComponent("export.obj")
        let frame0JSON = dirURL.appendingPathComponent("frame_00000.json")
        if fm.fileExists(atPath: frame0JSON.path) {
            return true
        }
        if fm.fileExists(atPath: infoJSON.path) && fm.fileExists(atPath: exportOBJ.path) {
            return true
        }
        if let files = try? fm.contentsOfDirectory(atPath: dirURL.path) {
            let hasFrameJSON = files.contains { $0.hasPrefix("frame_") && $0.hasSuffix(".json") }
            let hasDepthPNG = files.contains { $0.hasPrefix("depth_") && $0.hasSuffix(".png") }
            if hasFrameJSON && hasDepthPNG {
                return true
            }
        }
        return false
    }

    // MARK: - Import into Point Cloud / Textured Mesh Archive (SavedScan)

    static func importAsSavedScan(from dirURL: URL, fallbackTitle: String) throws -> SavedScan {
        let fm = FileManager.default
        let info = loadInfo(from: dirURL)
        let title = resolvedTitle(info: info, fallback: fallbackTitle.isEmpty ? dirURL.lastPathComponent : fallbackTitle)

        let base = try ScanStorage.root()
        let id = UUID().uuidString
        let staging = base.appendingPathComponent(".pending-" + id, isDirectory: true)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let cleanTitle = sanitizeFileName(title)
        let now = Date()
        let final = base.appendingPathComponent(
            formatter.string(from: now) + "_" + String(id.prefix(8)) + "_" + cleanTitle,
            isDirectory: true
        )

        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        do {
            // 1. Copy textured OBJ bundle (textured_output.obj + .mtl + texture images) if present
            let texturedOBJSource = dirURL.appendingPathComponent("textured_output.obj")
            let exportOBJSource = dirURL.appendingPathComponent("export.obj")
            let hasTexturedOBJ = fm.fileExists(atPath: texturedOBJSource.path)
            if hasTexturedOBJ {
                try copyTexturedOBJBundle(from: dirURL, objFileName: "textured_output.obj", to: staging)
            } else if fm.fileExists(atPath: exportOBJSource.path) {
                try copyTexturedOBJBundle(from: dirURL, objFileName: "export.obj", to: staging, targetOBJName: "textured_output.obj")
            }

            // 2. Reconstruct dense colored point cloud from RGB-D frames (or fallback to OBJ vertices)
            let pairedFrames = collectPairedFrames(in: dirURL)
            let pointsARKit: [PCPoint]
            var usedDepthWidth = 0
            var usedDepthHeight = 0
            var processedFramesCount = 0
            var depthSourceNote = "Imported from 3D Scanner App"

            let framesWithDepth = pairedFrames.filter { $0.depthURL != nil }
            if !framesWithDepth.isEmpty {
                let result = reconstructPointCloud(
                    frames: framesWithDepth,
                    maxFrames: 160,
                    voxelMeters: 0.015,
                    pixelStep: 2,
                    maxPoints: 600_000,
                    minConfidence: 1
                )
                pointsARKit = result.points
                usedDepthWidth = result.depthWidth
                usedDepthHeight = result.depthHeight
                processedFramesCount = result.processedFrames
                depthSourceNote = "Imported from 3D Scanner App (RGB-D backprojection)"
            } else {
                pointsARKit = []
            }

            let finalPointsARKit: [PCPoint]
            if !pointsARKit.isEmpty {
                finalPointsARKit = pointsARKit
            } else if hasTexturedOBJ {
                finalPointsARKit = parseOBJVerticesAsARKitPoints(from: texturedOBJSource, maxPoints: 300_000)
                depthSourceNote = "Imported from 3D Scanner App (OBJ vertices)"
            } else if fm.fileExists(atPath: exportOBJSource.path) {
                finalPointsARKit = parseOBJVerticesAsARKitPoints(from: exportOBJSource, maxPoints: 300_000)
                depthSourceNote = "Imported from 3D Scanner App (OBJ vertices)"
            } else {
                throw ScanImportError.emptyPointCloud
            }

            guard !finalPointsARKit.isEmpty else {
                throw ScanImportError.emptyPointCloud
            }

            // Write standard Z-up binary PLY (x_ply = x_ar, y_ply = -z_ar, z_ply = y_ar)
            let plyURL = staging.appendingPathComponent(ExportFormat.binaryPLY.fileName)
            try writeZUpBinaryPLY(pointsARKit: finalPointsARKit, to: plyURL)

            // 3. Copy representative RGB keyframes (up to 80) into images/ and save keyframes.json for 3DGS reuse
            var savedImageCount = 0
            var reusableKeyframes: [GaussianFrame] = []
            if !pairedFrames.isEmpty {
                let imagesDir = staging.appendingPathComponent("images", isDirectory: true)
                try fm.createDirectory(at: imagesDir, withIntermediateDirectories: true)
                let chosen = evenlySampled(pairedFrames, maxCount: 80)
                let kfDecoder = JSONDecoder()
                for frame in chosen {
                    guard let rgbData = try? Data(contentsOf: frame.rgbURL) else { continue }
                    let relative = String(format: "images/frame_%06d.jpg", savedImageCount)
                    let dst = staging.appendingPathComponent(relative)
                    try? rgbData.write(to: dst, options: .atomic)
                    if let jsonData = try? Data(contentsOf: frame.jsonURL),
                       let meta = try? kfDecoder.decode(FrameMetadata.self, from: jsonData),
                       let K = meta.intrinsics, K.count == 9,
                       let M = meta.cameraPoseARFrame, M.count == 16,
                       let dims = imageDimensions(from: frame.rgbURL) {
                        let matrix4x4: [[Float]] = [
                            [M[0], M[1], M[2], M[3]],
                            [M[4], M[5], M[6], M[7]],
                            [M[8], M[9], M[10], M[11]],
                            [M[12], M[13], M[14], M[15]]
                        ]
                        reusableKeyframes.append(GaussianFrame(
                            file_path: relative,
                            w: dims.width,
                            h: dims.height,
                            fl_x: K[0],
                            fl_y: K[4],
                            cx: K[2],
                            cy: K[5],
                            transform_matrix: matrix4x4,
                            timestamp: meta.time ?? Double(savedImageCount),
                            savedAt: now,
                            sha256: GaussianStore.hash(rgbData)
                        ))
                    }
                    savedImageCount += 1
                }
                if !reusableKeyframes.isEmpty {
                    let kfEncoder = JSONEncoder()
                    kfEncoder.dateEncodingStrategy = .iso8601
                    kfEncoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
                    try? kfEncoder.encode(reusableKeyframes).write(
                        to: staging.appendingPathComponent("keyframes.json"),
                        options: .atomic
                    )
                }
            }

            // 4. Write preview thumbnail (prefer thumb_00000.jpg or first RGB frame)
            let thumbSource = dirURL.appendingPathComponent("thumb_00000.jpg")
            let previewWritten: Bool
            if fm.fileExists(atPath: thumbSource.path) {
                previewWritten = writePreviewPNG(fromImageAt: thumbSource, to: staging.appendingPathComponent("preview.png"))
            } else if let firstRGB = pairedFrames.first?.rgbURL {
                previewWritten = writePreviewPNG(fromImageAt: firstRGB, to: staging.appendingPathComponent("preview.png"))
            } else {
                previewWritten = false
            }

            // 5. Build and save ScanMetadata
            let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.4.0"
            let appBuild = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "6"
            let descParts = [
                info?.numFaces.map { "\($0.formatted()) faces" },
                info?.numImages.map { "\($0.formatted()) frames" }
            ].compactMap { $0 }
            let projectDesc = descParts.isEmpty ? nil : "3D Scanner App · " + descParts.joined(separator: " · ")

            let metadata = ScanMetadata(
                schemaVersion: 1,
                appVersion: appVersion,
                appBuild: appBuild,
                scanID: UUID(),
                title: title,
                startedAt: now,
                savedAt: now,
                pointCount: finalPointsARKit.count,
                acceptedSamples: UInt64(finalPointsARKit.count),
                processedFrames: processedFramesCount,
                activeSeconds: 0,
                settings: ScanSettings(voxelCentimeters: 1.5, maxDepth: 5, minConfidence: 1, pixelStep: 2),
                deviceModel: info?.device ?? "3D Scanner App",
                systemVersion: info?.osVersion ?? "Imported",
                depthWidth: usedDepthWidth,
                depthHeight: usedDepthHeight,
                unit: "metre",
                coordinateSystem: "Local right-handed Cartesian; Z up (converted from 3D Scanner App ARKit Y-up)",
                arkitToExportRowMajor: [1, 0, 0, 0, 0, 0, -1, 0, 0, 1, 0, 0, 0, 0, 0, 1],
                depthSource: depthSourceNote,
                confidenceMeaning: "0=low, 1=medium, 2=high (3D Scanner App)",
                pointSelection: "Voxel grid 1.5 cm",
                colorSource: "3D Scanner App RGB keyframes",
                sessionNote: "Imported from 3D Scanner App archive",
                savedImageCount: savedImageCount > 0 ? savedImageCount : nil,
                projectDescription: projectDesc,
                tags: ["3D Scanner App"]
            )

            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            try encoder.encode(metadata).write(to: staging.appendingPathComponent("metadata.json"), options: .atomic)

            try fm.moveItem(at: staging, to: final)
            let savedScan = SavedScan(directory: final, metadata: metadata)
            if !previewWritten {
                ReportPreviewRenderer.writePointCloudThumbnail(for: savedScan)
            }
            return savedScan
        } catch {
            try? fm.removeItem(at: staging)
            throw error
        }
    }

    /// Imports a standalone `.obj` file (and adjacent `.mtl` / texture if available in the same folder).
    static func importStandaloneOBJ(_ objURL: URL) throws -> SavedScan {
        let fm = FileManager.default
        let pointsARKit = parseOBJVerticesAsARKitPoints(from: objURL, maxPoints: 300_000)
        guard !pointsARKit.isEmpty else {
            throw ScanImportError.emptyPointCloud
        }

        let title = objURL.deletingPathExtension().lastPathComponent
        let base = try ScanStorage.root()
        let id = UUID().uuidString
        let staging = base.appendingPathComponent(".pending-" + id, isDirectory: true)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let now = Date()
        let final = base.appendingPathComponent(
            formatter.string(from: now) + "_" + String(id.prefix(8)) + "_" + sanitizeFileName(title),
            isDirectory: true
        )

        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        do {
            try copyTexturedOBJBundle(
                from: objURL.deletingLastPathComponent(),
                objFileName: objURL.lastPathComponent,
                to: staging,
                targetOBJName: "textured_output.obj"
            )
            try writeZUpBinaryPLY(pointsARKit: pointsARKit, to: staging.appendingPathComponent(ExportFormat.binaryPLY.fileName))

            let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.4.0"
            let appBuild = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "6"
            let metadata = ScanMetadata(
                schemaVersion: 1,
                appVersion: appVersion,
                appBuild: appBuild,
                scanID: UUID(),
                title: title,
                startedAt: now,
                savedAt: now,
                pointCount: pointsARKit.count,
                acceptedSamples: UInt64(pointsARKit.count),
                processedFrames: 0,
                activeSeconds: 0,
                settings: ScanSettings(),
                deviceModel: "External OBJ",
                systemVersion: "Imported",
                depthWidth: 0,
                depthHeight: 0,
                unit: "metre",
                coordinateSystem: "Imported OBJ (Y-up preserved for mesh, Z-up for PLY)",
                arkitToExportRowMajor: [1, 0, 0, 0, 0, 0, -1, 0, 0, 1, 0, 0, 0, 0, 0, 1],
                depthSource: "Imported Wavefront OBJ",
                confidenceMeaning: "Imported; external source",
                pointSelection: "Mesh vertices",
                colorSource: "External OBJ",
                sessionNote: "Imported OBJ model",
                tags: ["OBJ"]
            )
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            try encoder.encode(metadata).write(to: staging.appendingPathComponent("metadata.json"), options: .atomic)

            try fm.moveItem(at: staging, to: final)
            let savedScan = SavedScan(directory: final, metadata: metadata)
            ReportPreviewRenderer.writePointCloudThumbnail(for: savedScan)
            return savedScan
        } catch {
            try? fm.removeItem(at: staging)
            throw error
        }
    }

    // MARK: - Import into On-Device 3DGS Training Archive (GaussianProject)

    static func importAsGaussianProject(from dirURL: URL, fallbackTitle: String) throws -> GaussianProject {
        let info = loadInfo(from: dirURL)
        let title = resolvedTitle(info: info, fallback: fallbackTitle.isEmpty ? dirURL.lastPathComponent : fallbackTitle)
        let pairedFrames = collectPairedFrames(in: dirURL)
        guard pairedFrames.count >= 12 else {
            throw GaussianError.message(
                LanguageManager.string("3D Scanner App package needs at least 12 paired RGB keyframes and poses for 3DGS training.")
            )
        }

        // Select up to 80 evenly spaced keyframes to keep on-device M1/M2 training fast and memory-safe.
        let selectedFrames = evenlySampled(pairedFrames, maxCount: 80)

        let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.4.0"
        let appBuild = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "6"
        let now = Date()
        var project = GaussianProject(
            id: UUID(),
            startedAt: now,
            updatedAt: now,
            appVersion: appVersion,
            appBuild: appBuild,
            device: info?.device ?? "3D Scanner App",
            operatingSystem: info?.osVersion ?? "Imported",
            phase: .captured,
            customTitle: title,
            projectDescription: "Imported from 3D Scanner App",
            tags: ["3D Scanner App"]
        )

        let store = try GaussianStore(project: project, opening: false)
        var gaussianFrames: [GaussianFrame] = []
        gaussianFrames.reserveCapacity(selectedFrames.count)

        let decoder = JSONDecoder()
        for frame in selectedFrames {
            guard let jsonData = try? Data(contentsOf: frame.jsonURL),
                  let meta = try? decoder.decode(FrameMetadata.self, from: jsonData),
                  let K = meta.intrinsics, K.count == 9,
                  let M = meta.cameraPoseARFrame, M.count == 16,
                  let rgbData = try? Data(contentsOf: frame.rgbURL),
                  let dims = imageDimensions(from: frame.rgbURL) else {
                continue
            }

            let relative = String(format: "images/frame_%06d.jpg", gaussianFrames.count)
            try rgbData.write(to: store.directory.appendingPathComponent(relative), options: .atomic)

            // 3D Scanner App cameraPoseARFrame is already row-major 4x4 ARKit Y-up camera-to-world
            let matrix4x4: [[Float]] = [
                [M[0], M[1], M[2], M[3]],
                [M[4], M[5], M[6], M[7]],
                [M[8], M[9], M[10], M[11]],
                [M[12], M[13], M[14], M[15]]
            ]

            let gFrame = GaussianFrame(
                file_path: relative,
                w: dims.width,
                h: dims.height,
                fl_x: K[0],
                fl_y: K[4],
                cx: K[2],
                cy: K[5],
                transform_matrix: matrix4x4,
                timestamp: meta.time ?? Double(gaussianFrames.count),
                savedAt: now,
                sha256: GaussianStore.hash(rgbData)
            )
            gaussianFrames.append(gFrame)
        }

        guard gaussianFrames.count >= 12 else {
            try? FileManager.default.removeItem(at: store.directory)
            throw GaussianError.message(
                LanguageManager.string("3D Scanner App package needs at least 12 paired RGB keyframes and poses for 3DGS training.")
            )
        }

        // Build ARKit Y-up seed point cloud (3cm voxel grid, up to 100k points)
        let depthFrames = selectedFrames.filter { $0.depthURL != nil }
        let seedResult = reconstructPointCloud(
            frames: depthFrames,
            maxFrames: 80,
            voxelMeters: 0.03,
            pixelStep: 4,
            maxPoints: 100_000,
            minConfidence: 1
        )
        let seedPoints: [PCPoint]
        if !seedResult.points.isEmpty {
            seedPoints = seedResult.points
        } else {
            let objURL = dirURL.appendingPathComponent("textured_output.obj")
            seedPoints = parseOBJVerticesAsARKitPoints(from: objURL, maxPoints: 100_000)
        }

        guard !seedPoints.isEmpty else {
            try? FileManager.default.removeItem(at: store.directory)
            throw GaussianError.message(
                LanguageManager.string("No usable LiDAR depth was saved. The images remain available for export.")
            )
        }

        let seedFileName = "seed-imported.ply"
        let seedData = makeARKitYUpSeedPLYData(points: seedPoints)
        try seedData.write(to: store.directory.appendingPathComponent(seedFileName), options: .atomic)

        store.project.frames = gaussianFrames
        store.project.seedFile = seedFileName
        store.project.seedCount = seedPoints.count
        store.project.seedHash = GaussianStore.hash(seedData)
        store.project.phase = .captured
        try store.event("imported_3dscannerapp", [
            "frames": "\(gaussianFrames.count)",
            "seedPoints": "\(seedPoints.count)",
            "source": title
        ])
        try store.saveDataset()
        project = store.project
        return project
    }

    // MARK: - Helpers

    private static func loadInfo(from dirURL: URL) -> ScanInfo? {
        let url = dirURL.appendingPathComponent("info.json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(ScanInfo.self, from: data)
    }

    private static func resolvedTitle(info: ScanInfo?, fallback: String) -> String {
        if let raw = info?.title?.trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty,
           raw.caseInsensitiveCompare("Untitled Scan") != .orderedSame {
            return raw
        }
        return fallback.isEmpty ? "3D Scanner App" : fallback
    }

    private static func sanitizeFileName(_ value: String) -> String {
        let invalid = CharacterSet(charactersIn: "/\\:?*\"<>|")
        let cleaned = value.components(separatedBy: invalid).joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "scan" : cleaned
    }

    private static func collectPairedFrames(in dirURL: URL) -> [PairedFrame] {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: dirURL.path) else { return [] }
        let nameSet = Set(names)

        var results: [PairedFrame] = []
        for name in names {
            guard name.hasPrefix("frame_"), name.hasSuffix(".jpg") else { continue }
            let stem = String(name.dropFirst("frame_".count).dropLast(".jpg".count))
            guard let idx = Int(stem) else { continue }
            let jsonName = "frame_\(stem).json"
            guard nameSet.contains(jsonName) else { continue }
            let depthName = "depth_\(stem).png"
            let confName = "conf_\(stem).png"
            results.append(PairedFrame(
                index: idx,
                rgbURL: dirURL.appendingPathComponent(name),
                jsonURL: dirURL.appendingPathComponent(jsonName),
                depthURL: nameSet.contains(depthName) ? dirURL.appendingPathComponent(depthName) : nil,
                confURL: nameSet.contains(confName) ? dirURL.appendingPathComponent(confName) : nil
            ))
        }
        return results.sorted { $0.index < $1.index }
    }

    private static func evenlySampled<T>(_ items: [T], maxCount: Int) -> [T] {
        guard items.count > maxCount, maxCount > 0 else { return items }
        var out: [T] = []
        out.reserveCapacity(maxCount)
        for i in 0..<maxCount {
            let idx = (i * items.count) / maxCount
            out.append(items[idx])
        }
        return out
    }

    private static func reconstructPointCloud(
        frames: [PairedFrame],
        maxFrames: Int,
        voxelMeters: Float,
        pixelStep: Int,
        maxPoints: Int,
        minConfidence: UInt8
    ) -> (points: [PCPoint], depthWidth: Int, depthHeight: Int, processedFrames: Int) {
        let sampled = evenlySampled(frames, maxCount: maxFrames)
        let decoder = JSONDecoder()

        var points: [PCPoint] = []
        points.reserveCapacity(min(maxPoints, 150_000))
        var occupied = Set<VoxelKey>()
        occupied.reserveCapacity(min(maxPoints, 150_000))

        var lastDepthW = 0
        var lastDepthH = 0
        var processed = 0
        let invVoxel = 1.0 / voxelMeters

        for frame in sampled {
            if points.count >= maxPoints { break }
            guard let depthURL = frame.depthURL else { continue }

            autoreleasepool {
                guard let jsonData = try? Data(contentsOf: frame.jsonURL),
                      let meta = try? decoder.decode(FrameMetadata.self, from: jsonData),
                      let K = meta.intrinsics, K.count == 9,
                      let M = meta.cameraPoseARFrame, M.count == 16,
                      let depthMap = decodeDepthMillimeters(from: depthURL),
                      let rgbOrigDims = imageDimensions(from: frame.rgbURL),
                      let rgbPixels = decodeRGBResized(from: frame.rgbURL, width: depthMap.width, height: depthMap.height) else {
                    return
                }

                let confPixels = frame.confURL.flatMap { decodeGrayscale8(from: $0, expectedWidth: depthMap.width, expectedHeight: depthMap.height) }

                let w = depthMap.width
                let h = depthMap.height
                lastDepthW = w
                lastDepthH = h

                let sx = Float(w) / Float(max(1, rgbOrigDims.width))
                let sy = Float(h) / Float(max(1, rgbOrigDims.height))
                let fx = K[0] * sx
                let fy = K[4] * sy
                let cx = K[2] * sx
                let cy = K[5] * sy
                guard fx > 0, fy > 0 else { return }

                processed += 1

                for y in stride(from: 0, to: h, by: pixelStep) {
                    let rowBase = y * w
                    for x in stride(from: 0, to: w, by: pixelStep) {
                        let idx = rowBase + x
                        let depthMM = depthMap.millimeters[idx]
                        guard depthMM >= 200 && depthMM <= 5000 else { continue }
                        let conf: UInt8 = confPixels?[idx] ?? 2
                        if conf < minConfidence { continue }

                        let d = Float(depthMM) * 0.001
                        let a = (Float(x) - cx) * d / fx
                        let b = -(Float(y) - cy) * d / fy
                        let z = -d

                        let wx = M[0] * a + M[1] * b + M[2] * z + M[3]
                        let wy = M[4] * a + M[5] * b + M[6] * z + M[7]
                        let wz = M[8] * a + M[9] * b + M[10] * z + M[11]
                        guard wx.isFinite, wy.isFinite, wz.isFinite,
                              abs(wx) < 500, abs(wy) < 500, abs(wz) < 500 else { continue }

                        let key = VoxelKey(
                            x: Int32(floor(wx * invVoxel)),
                            y: Int32(floor(wy * invVoxel)),
                            z: Int32(floor(wz * invVoxel))
                        )
                        if occupied.insert(key).inserted {
                            let rgbIdx = idx * 4
                            let r = rgbPixels[rgbIdx]
                            let g = rgbPixels[rgbIdx + 1]
                            let bl = rgbPixels[rgbIdx + 2]
                            points.append(PCPoint(x: wx, y: wy, z: wz, r: r, g: g, b: bl, confidence: conf))
                            if points.count >= maxPoints { return }
                        }
                    }
                }
            }
        }

        return (points, lastDepthW, lastDepthH, processed)
    }

    private static func imageDimensions(from url: URL) -> (width: Int, height: Int)? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int,
              let h = props[kCGImagePropertyPixelHeight] as? Int,
              w > 0, h > 0 else {
            return nil
        }
        return (w, h)
    }

    private static func decodeDepthMillimeters(from url: URL) -> (width: Int, height: Int, millimeters: [UInt16])? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(src, 0, nil),
              let provider = cgImage.dataProvider,
              let cfData = provider.data else {
            return nil
        }
        let w = cgImage.width
        let h = cgImage.height
        guard w > 0, h > 0, cgImage.bitsPerComponent == 16 else { return nil }

        let bytesPerRow = cgImage.bytesPerRow
        let bytesPerPixel = max(2, cgImage.bitsPerPixel / 8)
        let data = cfData as Data
        guard data.count >= bytesPerRow * h else { return nil }

        let byteOrder = cgImage.bitmapInfo.rawValue & CGBitmapInfo.byteOrderMask.rawValue
        let isBigEndian = (byteOrder == CGBitmapInfo.byteOrder16Big.rawValue) || (byteOrder == 0)

        var out = [UInt16](repeating: 0, count: w * h)
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            for y in 0..<h {
                let rowPtr = base.advanced(by: y * bytesPerRow)
                let dstRow = y * w
                for x in 0..<w {
                    let px = rowPtr.advanced(by: x * bytesPerPixel)
                    let b0 = px.load(as: UInt8.self)
                    let b1 = px.advanced(by: 1).load(as: UInt8.self)
                    out[dstRow + x] = isBigEndian
                        ? (UInt16(b0) << 8) | UInt16(b1)
                        : UInt16(b0) | (UInt16(b1) << 8)
                }
            }
        }
        return (w, h, out)
    }

    private static func decodeGrayscale8(from url: URL, expectedWidth: Int, expectedHeight: Int) -> [UInt8]? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            return nil
        }
        var buffer = [UInt8](repeating: 0, count: expectedWidth * expectedHeight)
        let colorSpace = CGColorSpaceCreateDeviceGray()
        let ok = buffer.withUnsafeMutableBytes { raw -> Bool in
            guard let base = raw.baseAddress,
                  let ctx = CGContext(
                      data: base,
                      width: expectedWidth,
                      height: expectedHeight,
                      bitsPerComponent: 8,
                      bytesPerRow: expectedWidth,
                      space: colorSpace,
                      bitmapInfo: CGImageAlphaInfo.none.rawValue
                  ) else {
                return false
            }
            ctx.interpolationQuality = .none
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: expectedWidth, height: expectedHeight))
            return true
        }
        return ok ? buffer : nil
    }

    private static func decodeRGBResized(from url: URL, width: Int, height: Int) -> [UInt8]? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            return nil
        }
        var buffer = [UInt8](repeating: 0, count: width * height * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        let ok = buffer.withUnsafeMutableBytes { raw -> Bool in
            guard let base = raw.baseAddress,
                  let ctx = CGContext(
                      data: base,
                      width: width,
                      height: height,
                      bitsPerComponent: 8,
                      bytesPerRow: width * 4,
                      space: colorSpace,
                      bitmapInfo: bitmapInfo
                  ) else {
                return false
            }
            ctx.interpolationQuality = .low
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return ok ? buffer : nil
    }

    private static func parseOBJVerticesAsARKitPoints(from objURL: URL, maxPoints: Int) -> [PCPoint] {
        guard let content = try? String(contentsOf: objURL, encoding: .utf8) else { return [] }
        var all: [PCPoint] = []
        content.enumerateLines { rawLine, _ in
            if !rawLine.hasPrefix("v ") { return }
            let parts = rawLine.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard parts.count >= 4,
                  let x = Float(parts[1]),
                  let y = Float(parts[2]),
                  let z = Float(parts[3]),
                  x.isFinite, y.isFinite, z.isFinite else { return }
            var r: UInt8 = 185, g: UInt8 = 195, b: UInt8 = 205
            if parts.count >= 7,
               let rf = Float(parts[4]), let gf = Float(parts[5]), let bf = Float(parts[6]) {
                r = UInt8(clamping: Int(((rf <= 1 ? rf * 255 : rf)).rounded()))
                g = UInt8(clamping: Int(((gf <= 1 ? gf * 255 : gf)).rounded()))
                b = UInt8(clamping: Int(((bf <= 1 ? bf * 255 : bf)).rounded()))
            }
            all.append(PCPoint(x: x, y: y, z: z, r: r, g: g, b: b, confidence: 2))
        }
        return evenlySampled(all, maxCount: maxPoints)
    }

    private static func copyTexturedOBJBundle(
        from sourceDir: URL,
        objFileName: String,
        to destDir: URL,
        targetOBJName: String? = nil
    ) throws {
        let fm = FileManager.default
        let srcOBJ = sourceDir.appendingPathComponent(objFileName)
        guard fm.fileExists(atPath: srcOBJ.path) else { return }

        let dstOBJ = destDir.appendingPathComponent(targetOBJName ?? objFileName)
        if fm.fileExists(atPath: dstOBJ.path) {
            try fm.removeItem(at: dstOBJ)
        }
        try fm.copyItem(at: srcOBJ, to: dstOBJ)

        // Inspect header of OBJ for `mtllib` references (usually in first 64 KB)
        var mtlNames: [String] = []
        if let fh = try? FileHandle(forReadingFrom: srcOBJ),
           let chunk = try? fh.read(upToCount: 65_536),
           let headText = String(data: chunk, encoding: .utf8) {
            try? fh.close()
            headText.enumerateLines { line, _ in
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.lowercased().hasPrefix("mtllib ") {
                    let name = trimmed.dropFirst("mtllib ".count).trimmingCharacters(in: .whitespaces)
                    if !name.isEmpty { mtlNames.append(name) }
                }
            }
        }
        let stem = (objFileName as NSString).deletingPathExtension
        let defaultMTL = stem + ".mtl"
        if !mtlNames.contains(defaultMTL) {
            mtlNames.append(defaultMTL)
        }

        for mtlName in mtlNames {
            let srcMTL = sourceDir.appendingPathComponent(mtlName)
            guard fm.fileExists(atPath: srcMTL.path) else { continue }
            let dstMTL = destDir.appendingPathComponent(srcMTL.lastPathComponent)
            if !fm.fileExists(atPath: dstMTL.path) {
                try? fm.copyItem(at: srcMTL, to: dstMTL)
            }
            if let mtlText = try? String(contentsOf: srcMTL, encoding: .utf8) {
                mtlText.enumerateLines { line, _ in
                    let trimmed = line.trimmingCharacters(in: .whitespaces)
                    let lower = trimmed.lowercased()
                    if lower.hasPrefix("map_kd ") || lower.hasPrefix("map_ka ") || lower.hasPrefix("map_bump ") {
                        if let texRel = trimmed.split(whereSeparator: \.isWhitespace).last {
                            let texName = String(texRel)
                            let srcTex = sourceDir.appendingPathComponent(texName)
                            let dstTex = destDir.appendingPathComponent(srcTex.lastPathComponent)
                            if fm.fileExists(atPath: srcTex.path), !fm.fileExists(atPath: dstTex.path) {
                                try? fm.copyItem(at: srcTex, to: dstTex)
                            }
                        }
                    }
                }
            }
        }
    }

    private static func writePreviewPNG(fromImageAt imageURL: URL, to pngURL: URL) -> Bool {
        guard let uiImage = UIImage(contentsOfFile: imageURL.path),
              let pngData = uiImage.pngData() else {
            return false
        }
        return (try? pngData.write(to: pngURL, options: .atomic)) != nil
    }

    private static func writeZUpBinaryPLY(pointsARKit: [PCPoint], to url: URL) throws {
        let header = """
        ply
        format binary_little_endian 1.0
        comment Converted from 3D Scanner App (ARKit Y-up to local Z-up meters)
        element vertex \(pointsARKit.count)
        property float x
        property float y
        property float z
        property uchar red
        property uchar green
        property uchar blue
        property uchar confidence
        end_header

        """
        var data = Data()
        data.reserveCapacity(header.utf8.count + pointsARKit.count * 16)
        data.append(contentsOf: header.utf8)

        for p in pointsARKit {
            // ARKit (x, y, z) -> Export Z-up (x, -z, y)
            let coords: [Float] = [p.x, -p.z, p.y]
            for v in coords {
                var bits = v.bitPattern.littleEndian
                withUnsafeBytes(of: &bits) { data.append(contentsOf: $0) }
            }
            data.append(contentsOf: [p.r, p.g, p.b, p.confidence])
        }
        try data.write(to: url, options: .atomic)
    }

    private static func makeARKitYUpSeedPLYData(points: [PCPoint]) -> Data {
        let header = "ply\nformat binary_little_endian 1.0\ncomment ARKit world metres Y up\nelement vertex \(points.count)\nproperty float x\nproperty float y\nproperty float z\nproperty uchar red\nproperty uchar green\nproperty uchar blue\nend_header\n"
        var data = Data()
        data.reserveCapacity(header.utf8.count + points.count * 15)
        data.append(contentsOf: header.utf8)
        for p in points {
            for v in [p.x, p.y, p.z] {
                var bits = v.bitPattern.littleEndian
                withUnsafeBytes(of: &bits) { data.append(contentsOf: $0) }
            }
            data.append(contentsOf: [p.r, p.g, p.b])
        }
        return data
    }

    // MARK: - Reuse a SavedScan (Recorded or Imported) to Create an On-Device 3DGS Training Project

    static func createGaussianProject(from scan: SavedScan) throws -> GaussianProject {
        let fm = FileManager.default
        guard fm.fileExists(atPath: scan.keyframesURL.path) else {
            throw GaussianError.message(
                LanguageManager.string("This scan does not include camera pose keyframes required for 3DGS reconstruction.")
            )
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let rawData = try Data(contentsOf: scan.keyframesURL)
        let allFrames = try decoder.decode([GaussianFrame].self, from: rawData)
        let validFrames = allFrames.filter {
            fm.fileExists(atPath: scan.directory.appendingPathComponent($0.file_path).path)
        }
        guard validFrames.count >= 12 else {
            throw GaussianError.message(
                LanguageManager.string("At least 12 saved views are needed. Capture the subject from more angles.")
            )
        }

        let selected = evenlySampled(validFrames, maxCount: 80)
        let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.4.0"
        let appBuild = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "6"
        let now = Date()

        var project = GaussianProject(
            id: UUID(),
            startedAt: now,
            updatedAt: now,
            appVersion: appVersion,
            appBuild: appBuild,
            device: scan.metadata.deviceModel,
            operatingSystem: scan.metadata.systemVersion,
            phase: .captured,
            location: scan.metadata.location,
            customTitle: scan.metadata.title + " (3DGS)",
            projectDescription: scan.metadata.projectDescription,
            tags: scan.metadata.tags,
            collectionIDs: scan.metadata.collectionIDs
        )

        let store = try GaussianStore(project: project, opening: false)
        var copiedFrames: [GaussianFrame] = []
        copiedFrames.reserveCapacity(selected.count)

        for frame in selected {
            let srcURL = scan.directory.appendingPathComponent(frame.file_path)
            guard let imgData = try? Data(contentsOf: srcURL) else { continue }
            let relative = String(format: "images/frame_%06d.jpg", copiedFrames.count)
            try imgData.write(to: store.directory.appendingPathComponent(relative), options: .atomic)
            copiedFrames.append(GaussianFrame(
                file_path: relative,
                w: frame.w,
                h: frame.h,
                fl_x: frame.fl_x,
                fl_y: frame.fl_y,
                cx: frame.cx,
                cy: frame.cy,
                transform_matrix: frame.transform_matrix,
                timestamp: frame.timestamp,
                savedAt: frame.savedAt,
                sha256: GaussianStore.hash(imgData)
            ))
        }

        guard copiedFrames.count >= 12 else {
            try? fm.removeItem(at: store.directory)
            throw GaussianError.message(
                LanguageManager.string("At least 12 saved views are needed. Capture the subject from more angles.")
            )
        }

        // ScanStorage.readPreview already converts stored Z-up PLY back to ARKit Y-up coordinates.
        let seedPoints = ScanStorage.readPreview(for: scan, maxPoints: 100_000)
        guard !seedPoints.isEmpty else {
            try? fm.removeItem(at: store.directory)
            throw GaussianError.message(
                LanguageManager.string("No usable LiDAR depth was saved. The images remain available for export.")
            )
        }

        let seedFileName = "seed-reused.ply"
        let seedData = makeARKitYUpSeedPLYData(points: seedPoints)
        try seedData.write(to: store.directory.appendingPathComponent(seedFileName), options: .atomic)

        store.project.frames = copiedFrames
        store.project.seedFile = seedFileName
        store.project.seedCount = seedPoints.count
        store.project.seedHash = GaussianStore.hash(seedData)
        store.project.phase = .captured
        try store.event("reused_from_scan", [
            "sourceScanID": scan.metadata.scanID.uuidString,
            "frames": "\(copiedFrames.count)",
            "seedPoints": "\(seedPoints.count)"
        ])
        try store.saveDataset()
        project = store.project
        return project
    }
}

/// Computes total disk footprint of a scan directory without blocking the main thread.
enum StorageSizeHelper {
    static func directorySizeBytes(at url: URL) -> Int64 {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: url,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .totalFileAllocatedSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return 0
        }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            guard let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .totalFileAllocatedSizeKey]),
                  values.isRegularFile == true else { continue }
            if let size = values.fileSize {
                total += Int64(size)
            } else if let allocated = values.totalFileAllocatedSize {
                total += Int64(allocated)
            }
        }
        return total
    }

    static func formattedBytes(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        formatter.countStyle = .file
        formatter.includesUnit = true
        return formatter.string(fromByteCount: max(0, bytes))
    }
}

