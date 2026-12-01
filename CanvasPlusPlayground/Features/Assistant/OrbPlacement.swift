//
//  OrbPlacement.swift
//  CanvasPlusPlayground
//

import CoreGraphics

/// Where the assistant orb rests along the bottom of the screen, and how it falls there.
/// Pure geometry, so it's testable.
enum OrbPlacement {
    /// Space between the orb and the screen's side edges.
    static let margin: CGFloat = 20

    static func minX(radius: CGFloat) -> CGFloat { margin + radius }
    static func maxX(width: CGFloat, radius: CGFloat) -> CGFloat { max(minX(radius: radius), width - margin - radius) }

    static func clamp(_ x: CGFloat, width: CGFloat, radius: CGFloat) -> CGFloat {
        min(max(x, minX(radius: radius)), maxX(width: width, radius: radius))
    }

    /// The orb's centre x as a 0...1 fraction of the space it can move in (0 = left), to remember it.
    static func fraction(of x: CGFloat, width: CGFloat, radius: CGFloat) -> Double {
        let span = maxX(width: width, radius: radius) - minX(radius: radius)
        guard span > 0 else { return 0 }
        return Double((clamp(x, width: width, radius: radius) - minX(radius: radius)) / span)
    }

    static func x(forFraction fraction: Double, width: CGFloat, radius: CGFloat) -> CGFloat {
        let span = maxX(width: width, radius: radius) - minX(radius: radius)
        return minX(radius: radius) + span * CGFloat(min(max(fraction, 0), 1))
    }

    /// How long a fall from `height` points takes, with a gravity that reads well on screen.
    static func fallDuration(height: CGFloat) -> Double {
        let gravity = 2_600.0
        let seconds = (2 * Double(max(height, 0)) / gravity).squareRoot()
        return min(max(seconds, 0.18), 0.75)
    }
}
