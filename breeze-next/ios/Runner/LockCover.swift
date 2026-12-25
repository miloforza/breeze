import AVFoundation
import CoreImage
import CoreImage.CIFilterBuiltins

/// The cover over the whole lock screen. iOS shows only films that large, so
/// this makes one of the still cover, in the 3:4 shape iOS asks for.
enum LockCover {
  static let size = CGSize(width: 1080, height: 1440)
  /// Runs with the screen locked, where iOS allows no work on the GPU.
  private static let context = CIContext(options: [.useSoftwareRenderer: true, .cacheIntermediates: false])

  /// The whole cover, melting into a blurred copy of itself above and below.
  /// Small ones, such as radio logos, stay small instead of getting coarse.
  static func picture(_ cover: CGImage) -> CGImage? {
    let whole = CGRect(origin: .zero, size: size)
    let side = min(cover.width, cover.height)
    let square = CGRect(x: (cover.width - side) / 2, y: (cover.height - side) / 2, width: side, height: side)
    guard side > 0, let cut = cover.cropping(to: square) else { return nil }
    let image = CIImage(cgImage: cut)

    func scaled(_ width: CGFloat) -> CIImage {
      let f = CIFilter.lanczosScaleTransform()
      f.inputImage = image.clampedToExtent()
      f.scale = Float(width / CGFloat(side))
      let result = f.outputImage ?? image
      return result.cropped(to: CGRect(x: 0, y: 0, width: width, height: width))
    }
    func centered(_ image: CIImage) -> CIImage {
      image.transformed(by: .init(
        translationX: whole.midX - image.extent.midX, y: whole.midY - image.extent.midY))
    }

    // Blurred small and then enlarged: the same look for far less work.
    let small = scaled(size.height / 8).clampedToExtent().applyingGaussianBlur(sigma: 9)
      .cropped(to: CGRect(x: 0, y: 0, width: size.height / 8, height: size.height / 8))
    let back = centered(small.clampedToExtent().transformed(by: .init(scaleX: 8, y: 8))
      .cropped(to: CGRect(x: 0, y: 0, width: size.height, height: size.height)))
      .applyingFilter("CIColorControls", parameters: [kCIInputBrightnessKey: -0.06])

    guard side >= 480 else {
      let width = min(size.width * 0.6, CGFloat(side) * 2)
      let box = CGRect(x: whole.midX - width / 2, y: whole.midY - width / 2, width: width, height: width)
      guard let behind = context.createCGImage(back, from: whole),
        let c = CGContext(
          data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
      else { return nil }
      c.interpolationQuality = .high
      c.draw(behind, in: whole)
      c.addPath(CGPath(roundedRect: box, cornerWidth: width * 0.08, cornerHeight: width * 0.08, transform: nil))
      c.clip()
      c.draw(cut, in: box)
      return c.makeImage()
    }
    let front = centered(scaled(size.width))
    func edge(_ clear: CGFloat, _ solid: CGFloat) -> CIImage? {
      let f = CIFilter.smoothLinearGradient()
      f.point0 = CGPoint(x: 0, y: clear)
      f.point1 = CGPoint(x: 0, y: solid)
      f.color0 = CIColor.black
      f.color1 = CIColor.white
      return f.outputImage
    }
    let mask = CIFilter.multiplyCompositing()
    mask.inputImage = edge(front.extent.minY, front.extent.minY + 150)
    mask.backgroundImage = edge(front.extent.maxY, front.extent.maxY - 150)
    let blend = CIFilter.blendWithMask()
    blend.inputImage = front
    blend.backgroundImage = back
    blend.maskImage = mask.outputImage
    return blend.outputImage.flatMap { context.createCGImage($0, from: whole) }
  }

  /// Writes [picture] as a film of a few seconds that never moves.
  static func film(_ picture: CGImage, to url: URL) async throws {
    // The encoder can be out of reach behind the lock screen; the second kind
    // is a row of JPEGs, which needs none.
    do {
      try await write(picture, to: url, codec: .h264)
    } catch {
      try await write(picture, to: url, codec: .jpeg)
    }
  }

  private static func write(_ picture: CGImage, to url: URL, codec: AVVideoCodecType) async throws {
    try? FileManager.default.removeItem(at: url)
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
      AVVideoCodecKey: codec, AVVideoWidthKey: picture.width, AVVideoHeightKey: picture.height,
    ])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
      kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
      kCVPixelBufferWidthKey as String: picture.width, kCVPixelBufferHeightKey as String: picture.height,
      kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
    ])
    writer.add(input)
    guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
    writer.startSession(atSourceTime: .zero)
    guard let pool = adaptor.pixelBufferPool else { throw CocoaError(.fileWriteUnknown) }
    var made: CVPixelBuffer?
    CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made)
    guard let buffer = made else { throw CocoaError(.fileWriteUnknown) }
    CVPixelBufferLockBaseAddress(buffer, [])
    CGContext(
      data: CVPixelBufferGetBaseAddress(buffer), width: picture.width, height: picture.height, bitsPerComponent: 8,
      bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpace(name: CGColorSpace.sRGB)!,
      bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
    )?.draw(picture, in: CGRect(x: 0, y: 0, width: picture.width, height: picture.height))
    CVPixelBufferUnlockBaseAddress(buffer, [])
    for second in 0..<4 {
      while !input.isReadyForMoreMediaData {
        guard writer.status == .writing else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        try await Task.sleep(nanoseconds: 5_000_000)
      }
      guard adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(second), timescale: 1)) else {
        throw writer.error ?? CocoaError(.fileWriteUnknown)
      }
    }
    input.markAsFinished()
    writer.endSession(atSourceTime: CMTime(value: 4, timescale: 1))
    await writer.finishWriting()
    guard writer.status == .completed else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
  }
}
