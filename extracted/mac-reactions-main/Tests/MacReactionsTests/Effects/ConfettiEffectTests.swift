import Testing
import CoreGraphics
@testable import MacReactions

@Suite("ConfettiSimulation")
struct ConfettiEffectTests {
    @Test("Spawn rate scales linearly with intensity")
    func spawnRateScalesWithIntensity() {
        #expect(ConfettiParams.spawnRate(intensity: 1.0) == ConfettiParams.baseSpawnRate)
        #expect(ConfettiParams.spawnRate(intensity: 2.0) == ConfettiParams.baseSpawnRate * 2)
        #expect(ConfettiParams.spawnRate(intensity: 0.25) == ConfettiParams.baseSpawnRate * 0.25)
    }

    @Test("Same seed produces identical piece parameters")
    func deterministicUnderSeed() {
        let a = RandomSource(seed: 99)
        let b = RandomSource(seed: 99)
        let piecesA = (0..<20).map { _ in ConfettiSpawner.makePiece(random: a, palette: 8) }
        let piecesB = (0..<20).map { _ in ConfettiSpawner.makePiece(random: b, palette: 8) }
        #expect(piecesA == piecesB)
    }

    @Test("Different seeds diverge")
    func differentSeedsDiverge() {
        let a = RandomSource(seed: 1)
        let b = RandomSource(seed: 2)
        let pieceA = ConfettiSpawner.makePiece(random: a, palette: 8)
        let pieceB = ConfettiSpawner.makePiece(random: b, palette: 8)
        #expect(pieceA != pieceB)
    }

    @Test("Flutter offset is zero at phase 0 and stays within amplitude")
    func flutterOffsetBounds() {
        let amplitude: CGFloat = 30
        #expect(ConfettiMotion.flutterOffset(elapsed: 0, amplitude: amplitude, frequency: 0.5, phase: 0) == 0)

        var t = 0.0
        while t <= 4.0 {
            let offset = ConfettiMotion.flutterOffset(elapsed: t, amplitude: amplitude, frequency: 0.5, phase: 0)
            #expect(abs(offset) <= amplitude + 0.0001)
            t += 0.1
        }
    }

    @Test("Tumble rotation progresses forward with a positive rate")
    func tumbleRotationProgresses() {
        let early = ConfettiMotion.tumbleRotation(elapsed: 0.1, rate: 1.0, phase: 0)
        let later = ConfettiMotion.tumbleRotation(elapsed: 0.2, rate: 1.0, phase: 0)
        #expect(later > early)
    }

    @Test("Flip scale passes through zero, matching the flat-paper flip illusion")
    func flipScalePassesThroughZero() {
        #expect(ConfettiMotion.flipScale(elapsed: 0, frequency: 1.0, phase: 0) == 0)
        let quarterPeriod = ConfettiMotion.flipScale(elapsed: 0.25, frequency: 1.0, phase: 0)
        #expect(abs(quarterPeriod - 1) < 0.0001)
    }

    @Test("Fade alpha stays fully opaque until the fade window, then eases to zero")
    func fadeAlphaCurve() {
        #expect(ConfettiMotion.fadeAlpha(progress: 0.0) == 1)
        #expect(ConfettiMotion.fadeAlpha(progress: 0.5) == 1)
        #expect(ConfettiMotion.fadeAlpha(progress: ConfettiParams.fadeStartFraction) == 1)
        #expect(ConfettiMotion.fadeAlpha(progress: 1.0) == 0)

        let mid = ConfettiMotion.fadeAlpha(progress: (ConfettiParams.fadeStartFraction + 1) / 2)
        #expect(mid > 0 && mid < 1)
    }

    @MainActor
    @Test("Reduce-motion spawns a fixed burst smaller than a one-second standard-rate run")
    func reduceMotionPieceCount() {
        #expect(ConfettiParams.reduceMotionPieceCount == 30)
        let standardPiecesPerSecond = ConfettiParams.spawnRate(intensity: 1.0)
        #expect(Double(ConfettiParams.reduceMotionPieceCount) <= standardPiecesPerSecond * ConfettiEffect.defaultDuration)
    }

    @Test("windDownAlpha stays at 1 until wind-down starts, then eases to 0 within its duration")
    func windDownAlphaCurve() {
        #expect(ConfettiMotion.windDownAlpha(windDownElapsed: 0) == 1)
        #expect(ConfettiMotion.windDownAlpha(windDownElapsed: ConfettiParams.windDownFadeDuration) == 0)
        #expect(ConfettiMotion.windDownAlpha(windDownElapsed: ConfettiParams.windDownFadeDuration * 2) == 0)

        let mid = ConfettiMotion.windDownAlpha(windDownElapsed: ConfettiParams.windDownFadeDuration / 2)
        #expect(mid > 0 && mid < 1)
    }

    @Test("A piece still mid-fall (not yet naturally fading) is still forced to 0 once wind-down completes")
    func windDownForcesOutEvenAnUnfadedPiece() {
        // This is the exact scenario the wind-down fade exists for: a slow far-layer piece
        // spawned late in the emission window, whose own screen-height-scaled fall would take
        // far longer than the effect should last. Without combining the two fades, this piece
        // would still read fully opaque long after the effect is meant to be over.
        let naturalAlpha = ConfettiMotion.fadeAlpha(progress: 0.2)
        #expect(naturalAlpha == 1)

        let windDownAlpha = ConfettiMotion.windDownAlpha(windDownElapsed: ConfettiParams.windDownFadeDuration)
        #expect(windDownAlpha == 0)

        #expect(min(naturalAlpha, windDownAlpha) == 0)
    }

    @Test("Piece size range is widened with the near layer biased toward the top half")
    func sizeRangeWidenedAndLayered() {
        #expect(ConfettiParams.pieceSizeRange == 8...30)

        let random = RandomSource(seed: 123)
        var nearSizes: [CGFloat] = []
        var farSizes: [CGFloat] = []
        for _ in 0..<200 {
            let piece = ConfettiSpawner.makePiece(random: random, palette: 8)
            switch piece.layer {
            case .near: nearSizes.append(piece.size)
            case .far: farSizes.append(piece.size)
            }
        }
        let averageNear = nearSizes.reduce(0, +) / CGFloat(nearSizes.count)
        let averageFar = farSizes.reduce(0, +) / CGFloat(farSizes.count)
        #expect(averageNear > averageFar)
        #expect(nearSizes.allSatisfy { $0 >= 19 && $0 <= 30 })
        #expect(farSizes.allSatisfy { $0 >= 8 && $0 <= 19 })
    }

    @Test("Near layer occasionally reaches close to the widened 30pt ceiling")
    func nearLayerReachesTopOfRange() {
        let random = RandomSource(seed: 456)
        var maxNearSize: CGFloat = 0
        for _ in 0..<500 {
            let piece = ConfettiSpawner.makePiece(random: random, palette: 8)
            if piece.layer == .near {
                maxNearSize = max(maxNearSize, piece.size)
            }
        }
        #expect(maxNearSize >= 28)
    }

    @Test("Every piece gets an elongated aspect ratio within the configured range")
    func aspectRatioWithinRange() {
        let random = RandomSource(seed: 7)
        for _ in 0..<100 {
            let piece = ConfettiSpawner.makePiece(random: random, palette: 8)
            #expect(piece.aspectRatio >= ConfettiParams.aspectRatioRange.lowerBound)
            #expect(piece.aspectRatio <= ConfettiParams.aspectRatioRange.upperBound)
        }
    }

    @MainActor
    @Test("ConfettiEffect satisfies the shared ReactionEffect contract")
    func confettiSatisfiesContract() {
        assertReactionEffectContract(ConfettiEffect.self)
    }
}
