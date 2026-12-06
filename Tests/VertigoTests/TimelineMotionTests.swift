import AppKit
import SwiftUI
import Testing
@testable import Vertigo

@MainActor
struct TimelineMotionTests {
    @Test func movingAndResizingKeepTheControlCenteredInEverySample() throws {
        let start = block(top: 12, height: 24)
        let end = block(top: 52, height: 56)
        var previousCenter: Double?

        for progress in [0.0, 0.25, 0.5, 0.75, 1.0] {
            var frame = start
            var delta = end.animatableData - start.animatableData
            delta.scale(by: progress)
            frame.animatableData += delta
            let canvas = Color.black.frame(width: 40, height: 120)
                .overlay(alignment: .topLeading) { frame }
            let renderer = ImageRenderer(content: canvas)
            renderer.scale = 1
            let image = try #require(renderer.cgImage)
            let bitmap = NSBitmapImageRep(cgImage: image)

            let cardRows = (0..<image.height).filter { y in
                (bitmap.colorAt(x: 20, y: y)?.usingColorSpace(.deviceRGB)?.redComponent ?? 0) > 0.8
            }
            let controlRows = (0..<image.height).filter { y in
                (bitmap.colorAt(x: 4, y: y)?.usingColorSpace(.deviceRGB)?.blueComponent ?? 0) > 0.8
            }
            #expect(cardRows.count == 24 + Int(32 * progress))
            #expect(controlRows.count == 8)
            let cardCenter = try center(of: cardRows)
            let controlCenter = try center(of: controlRows)
            #expect(controlCenter == cardCenter)
            if let previousCenter { #expect(abs(cardCenter - previousCenter) == 14) }
            previousCenter = cardCenter
        }
    }

    private func block(top: CGFloat, height: CGFloat) -> some View & Animatable {
        TimelineBlockFrame(top: top, height: height) { height, _ in
            Color.red.frame(width: 40, height: height)
                .overlay(alignment: .leading) { Color.blue.frame(width: 8, height: 8) }
        }
    }

    private func center(of rows: [Int]) throws -> Double {
        let first = try #require(rows.first)
        let last = try #require(rows.last)
        return Double(first + last) / 2
    }
}
