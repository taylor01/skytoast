import AppKit
import SpriteKit

/// A static field of stars. The sky does not move — only the toasters do.
enum StarField {
    static let art = makeStarSprite()

    static func build(size: CGSize, count: Int) -> SKNode {
        let field = SKNode()
        field.zPosition = -900

        for _ in 0..<count {
            let star = art.makeNode()
            // The texture is a soft dot: the visible core is roughly a third of the
            // node, so a 3-9pt node reads as a 1-3pt star.
            let diameter = CGFloat.random(in: 1...3) * 3
            star.size = CGSize(width: diameter, height: diameter)
            star.position = CGPoint(x: .random(in: 0...size.width),
                                    y: .random(in: 0...size.height))
            star.alpha = .random(in: 0.3...1.0)

            // A few stars lean blue-white, the rest stay neutral.
            if Double.random(in: 0...1) < 0.25 {
                star.color = .rgb(150, 190, 255)
                star.colorBlendFactor = .random(in: 0.3...0.7)
            }

            // Twinkle only a slice of the field; animating all 200 buys nothing visually.
            if Double.random(in: 0...1) < 0.22 {
                let dim = SKAction.fadeAlpha(to: star.alpha * 0.35, duration: .random(in: 1.2...2.6))
                let lift = SKAction.fadeAlpha(to: star.alpha, duration: .random(in: 1.2...2.6))
                dim.timingMode = .easeInEaseOut
                lift.timingMode = .easeInEaseOut
                star.run(.sequence([
                    .wait(forDuration: .random(in: 0...3)),
                    .repeatForever(.sequence([dim, lift])),
                ]))
            }

            field.addChild(star)
        }

        return field
    }
}

private func makeStarSprite() -> ProceduralSprite {
    makeProceduralSprite(width: 12, height: 12) { ctx in
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let gradient = CGGradient(colorsSpace: space,
                                        colors: [NSColor.white.cgColor,
                                                 NSColor.rgb(255, 255, 255, 0.55).cgColor,
                                                 NSColor.rgb(255, 255, 255, 0).cgColor] as CFArray,
                                        locations: [0, 0.32, 1]) else { return }
        let center = CGPoint(x: 6, y: 6)
        ctx.drawRadialGradient(gradient,
                               startCenter: center, startRadius: 0,
                               endCenter: center, endRadius: 6,
                               options: [])
    }
}
