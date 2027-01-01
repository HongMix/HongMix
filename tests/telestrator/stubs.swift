import CoreVideo
func L(_ s: String) -> String { s }
func Lf(_ t: String, _ a: String...) -> String { t }
enum PixelBufferFactory {       // as in MediaBuffers.swift
    static func makePool(width: Int, height: Int, minimumCount: Int = 3, format: OSType = kCVPixelFormatType_32BGRA) -> CVPixelBufferPool? {
        let a: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: format, kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
                                kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](), kCVPixelBufferMetalCompatibilityKey as String: true]
        var p: CVPixelBufferPool?
        return CVPixelBufferPoolCreate(nil, [kCVPixelBufferPoolMinimumBufferCountKey as String: minimumCount] as CFDictionary, a as CFDictionary, &p) == kCVReturnSuccess ? p : nil
    }
    static func makeBuffer(pool: CVPixelBufferPool) -> CVPixelBuffer? { var b: CVPixelBuffer?; CVPixelBufferPoolCreatePixelBuffer(nil, pool, &b); return b }
}
