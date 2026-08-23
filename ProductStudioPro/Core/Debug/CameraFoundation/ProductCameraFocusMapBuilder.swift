#if DEBUG
import CoreGraphics
import Foundation

enum ProductCameraFocusMapBuilder {
    static func build(
        planeScores: [[Double]],
        bestSingleIndex: Int,
        productMask: [Bool],
        policy: ProductCameraFusionPolicy = .current
    ) -> ProductCameraFocusMap {
        let planeCount = planeScores.count
        let grid = Int(sqrt(Double(max(planeScores.first?.count ?? 0, 1))).rounded())
        let cellCount = grid * grid
        var winners = [Int](repeating: bestSingleIndex, count: cellCount)
        guard planeCount > 0, cellCount > 0 else {
            return ProductCameraFocusMap(
                grid: grid,
                planeIndex: winners,
                productMask: productMask,
                planeCount: planeCount
            )
        }

        for cell in 0..<cellCount {
            let inProduct = productMask.indices.contains(cell) && productMask[cell]
            if !inProduct {
                winners[cell] = bestSingleIndex
                continue
            }
            var bestScore = score(planeScores, plane: bestSingleIndex, cell: cell)
            var winner = bestSingleIndex
            for plane in 0..<planeCount where plane != bestSingleIndex {
                let raw = score(planeScores, plane: plane, cell: cell)
                if raw > bestScore + policy.weakAdvantageEpsilon {
                    bestScore = raw
                    winner = plane
                }
            }
            winners[cell] = winner
        }

        winners = removeIslands(
            winners: winners,
            grid: grid,
            bestSingleIndex: bestSingleIndex,
            productMask: productMask,
            policy: policy
        )
        for cell in 0..<cellCount where !(productMask.indices.contains(cell) && productMask[cell]) {
            winners[cell] = bestSingleIndex
        }
        return ProductCameraFocusMap(
            grid: grid,
            planeIndex: winners,
            productMask: productMask,
            planeCount: planeCount
        )
    }

    /// Gate 3A geometric product region. Fusion 3B.2 must not use this for the 32×32 map.
    /// Auto capture with `productRegionInset=0.18` on grid=32 is always 39.0625% coverage.
    static func productMask(grid: Int, tapPoint: CGPoint?) -> [Bool] {
        ProductCameraBracketAnalyzer.productTileMask(
            grid: grid,
            tapPoint: tapPoint,
            policy: .v1
        )
    }

    static func contributedSubjectPercent(map: ProductCameraFocusMap) -> [Double] {
        let productCells = map.productMask.filter { $0 }.count
        guard productCells > 0, map.planeCount > 0 else {
            return [Double](repeating: 0, count: max(map.planeCount, 0))
        }
        var counts = [Int](repeating: 0, count: max(map.planeCount, 1))
        for cell in 0..<min(map.planeIndex.count, map.productMask.count) where map.productMask[cell] {
            let plane = map.planeIndex[cell]
            if counts.indices.contains(plane) {
                counts[plane] += 1
            }
        }
        return counts.map { Double($0) / Double(productCells) * 100 }
    }

    /// Bilinear membership of a one-hot plane map is a partition of unity.
    /// Outside the verified subject mask, non-best plane weight is exactly zero.
    static func weight(
        plane: Int,
        x: Int,
        y: Int,
        width: Int,
        height: Int,
        map: ProductCameraFocusMap
    ) -> Double {
        let grid = max(map.grid, 1)
        let homeCol = min(grid - 1, max(0, x * grid / max(width, 1)))
        let homeRow = min(grid - 1, max(0, y * grid / max(height, 1)))
        let home = homeRow * grid + homeCol
        let inProductCell = map.productMask.indices.contains(home) && map.productMask[home]
        let alpha: Double
        if map.hasSubjectRaster {
            alpha = map.sampleSubjectAlpha(x: x, y: y, width: width, height: height)
        } else {
            alpha = inProductCell ? 1 : 0
        }
        if alpha <= 0 || !inProductCell {
            return plane == 0 ? 1 : 0
        }
        let fx = (Double(x) + 0.5) / Double(max(width, 1)) * Double(grid) - 0.5
        let fy = (Double(y) + 0.5) / Double(max(height, 1)) * Double(grid) - 0.5
        let x0 = Int(floor(fx))
        let y0 = Int(floor(fy))
        let tx = fx - Double(x0)
        let ty = fy - Double(y0)
        func sample(_ ix: Int, _ iy: Int) -> Double {
            let cx = min(grid - 1, max(0, ix))
            let cy = min(grid - 1, max(0, iy))
            let cell = cy * grid + cx
            let cellProduct = map.productMask.indices.contains(cell) && map.productMask[cell]
            if !cellProduct {
                return plane == 0 ? 1 : 0
            }
            let winner = map.planeIndex.indices.contains(cell) ? map.planeIndex[cell] : 0
            return winner == plane ? 1 : 0
        }
        let v00 = sample(x0, y0)
        let v10 = sample(x0 + 1, y0)
        let v01 = sample(x0, y0 + 1)
        let v11 = sample(x0 + 1, y0 + 1)
        let a = v00 * (1 - tx) + v10 * tx
        let b = v01 * (1 - tx) + v11 * tx
        let gridWeight = a * (1 - ty) + b * ty
        if plane == 0 {
            return gridWeight * alpha + (1 - alpha)
        }
        return gridWeight * alpha
    }

    static func contributionBounds(
        plane: Int,
        map: ProductCameraFocusMap,
        width: Int,
        height: Int
    ) -> (x0: Int, y0: Int, x1: Int, y1: Int)? {
        let grid = max(map.grid, 1)
        var minC = grid, minR = grid, maxC = -1, maxR = -1
        for cell in 0..<map.planeIndex.count where map.planeIndex[cell] == plane {
            if plane != 0, map.productMask.indices.contains(cell), !map.productMask[cell] { continue }
            let row = cell / grid
            let col = cell % grid
            minC = min(minC, col)
            maxC = max(maxC, col)
            minR = min(minR, row)
            maxR = max(maxR, row)
        }
        guard maxC >= minC else { return nil }
        let pad = 1
        let x0 = max(0, Int(Double(minC - pad) / Double(grid) * Double(width)))
        let y0 = max(0, Int(Double(minR - pad) / Double(grid) * Double(height)))
        let x1 = min(width, Int(Double(minC + (maxC - minC + 1) + pad) / Double(grid) * Double(width)))
        let y1 = min(height, Int(Double(minR + (maxR - minR + 1) + pad) / Double(grid) * Double(height)))
        guard x1 > x0, y1 > y0 else { return nil }
        return (x0, y0, x1, y1)
    }

    static func hasContribution(plane: Int, map: ProductCameraFocusMap) -> Bool {
        contributionBounds(plane: plane, map: map, width: 32, height: 32) != nil
    }

    private static func score(_ planes: [[Double]], plane: Int, cell: Int) -> Double {
        guard planes.indices.contains(plane), planes[plane].indices.contains(cell) else { return 0 }
        return planes[plane][cell]
    }

    private static func removeIslands(
        winners: [Int],
        grid: Int,
        bestSingleIndex: Int,
        productMask: [Bool],
        policy: ProductCameraFusionPolicy
    ) -> [Int] {
        var result = winners
        var seen = [Bool](repeating: false, count: winners.count)
        for start in 0..<winners.count where !seen[start] {
            let plane = winners[start]
            var stack = [start]
            seen[start] = true
            var cells = [start]
            var inProduct = false
            while let current = stack.popLast() {
                if productMask.indices.contains(current), productMask[current] { inProduct = true }
                let row = current / grid
                let col = current % grid
                for (nr, nc) in [(row, col - 1), (row, col + 1), (row - 1, col), (row + 1, col)] {
                    guard nr >= 0, nr < grid, nc >= 0, nc < grid else { continue }
                    let next = nr * grid + nc
                    guard !seen[next], winners[next] == plane else { continue }
                    seen[next] = true
                    stack.append(next)
                    cells.append(next)
                }
            }
            if plane == bestSingleIndex { continue }
            let minimum = inProduct ? policy.minIslandCellsProduct : policy.minIslandCellsBackground
            if cells.count < minimum {
                for cell in cells {
                    result[cell] = bestSingleIndex
                }
            }
        }
        return result
    }
}
#endif
